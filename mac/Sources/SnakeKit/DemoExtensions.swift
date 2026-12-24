import Foundation

extension DemoHelper {
    static let sampleExtensions = [
        ExtensionCode(name: "work-hours", code: """
            // Rule: extension:work-hours
            function connection(c) {
              return c.weekday > 0 && c.weekday < 6 && c.hour >= 9 && c.hour < 17;
            }

            """),
        ExtensionCode(name: "clean-up", code: """
            // MITM rule: extension:news.example;run:clean-up
            function request(r) {
              delete r.headers["x-tracking"];
              if (r.url.includes("/ads")) return "block";
            }

            """),
    ]
    /// What was allowed of them: the second one has changed since.
    static let sampleAllowed = [
        "work-hours": sampleExtensions[0].code,
        "clean-up": sampleExtensions[1].code.replacingOccurrences(of: "  if (r.url.includes(\"/ads\")) return \"block\";\n", with: ""),
    ]

    public func extensionCall(_ method: String, _ path: String, body: Data?) async throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        let asked = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let code = asked["code"] as? String ?? ""
        let parts = path.split(separator: "/").map(String.init).dropFirst(2)
        let name = parts.first?.removingPercentEncoding?.lowercased() ?? ""
        switch (method, parts.last ?? "") {
        case ("POST", "check"):
            var t = ExtensionTrial()
            t.info = .init(functions: ["connection", "request", "answer"].filter { code.contains("function \($0)(") })
            return try e.encode(t)
        case ("POST", "try"):
            return try e.encode(sampleTrial(code, record: asked["record"] as? [String: Any]))
        case ("GET", "lines"):
            guard let x = cfg.extensions.first(where: { $0.name.lowercased() == name }) else { throw HelperError.refused("there is no such extension") }
            return try e.encode(ShownCode(code: x.code, lines: Self.lines(x.code, before: sampleAllowed[name])))
        case ("POST", "allow"):
            guard cfg.extensions.contains(where: { $0.name.lowercased() == name && $0.code == code }) else {
                throw HelperError.refused("the code of the extension changed meanwhile: look at it again")
            }
            sampleAllowed[name] = code
        case ("DELETE", "allow"): sampleAllowed[name] = nil
        case ("GET", "log"):
            return try e.encode(sampleLogCleared || name != "work-hours" ? [] : [ExtensionLogLine(time: started, text: "It is 10 o’clock.")])
        case ("DELETE", "log"): sampleLogCleared = true
        default: break
        }
        return try e.encode(cfg.extensions.map { x in
            let was = sampleAllowed[x.name.lowercased()]
            return ExtensionInfo(name: x.name, allowed: was == x.code, code: x.code, before: was == x.code ? nil : was)
        })
    }

    private func sampleTrial(_ code: String, record: [String: Any]?) -> ExtensionTrial {
        var t = ExtensionTrial()
        if let record {
            t.verdict = .init(yes: true)
            t.lines = ["{", "  \"names\": [", "    \"\(record["name"] as? String ?? "")\"", "  ],", "  \"port\": 443,", "  \"hour\": 10,", "  \"weekday\": 4", "}"]
                .enumerated().map { ShownLine(number: $0.offset + 1, text: $0.element) }
        } else {
            t.change = .init()
            t.lines = [ShownLine(number: 1, text: "GET https://news.example/api/front?page=1&lang=en"), ShownLine(number: 2, text: "accept: application/json"),
                       ShownLine(kind: "-", text: "x-tracking: 7f3a")]
        }
        return t
    }

    /// Not as good as the helper: all between the first and the last change.
    private static func lines(_ code: String, before: String?) -> [ShownLine] {
        let now = code.components(separatedBy: "\n"), was = before?.components(separatedBy: "\n") ?? now
        let start = zip(now, was).prefix { $0 == $1 }.count
        let end = min(zip(now.reversed(), was.reversed()).prefix { $0 == $1 }.count, min(now.count, was.count) - start)
        return now[..<start].enumerated().map { ShownLine(number: $0.offset + 1, text: $0.element) }
            + was[start..<(was.count - end)].map { ShownLine(kind: "-", text: $0) }
            + now[start...].enumerated().map { ShownLine(kind: start + $0.offset < now.count - end ? "+" : nil, number: start + $0.offset + 1, text: $0.element) }
    }
}
