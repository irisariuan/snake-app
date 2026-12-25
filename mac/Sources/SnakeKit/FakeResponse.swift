import Foundation

/// A fake: line in parts (sitelist.Fake): Snake answers a request itself.
public struct FakeResponse: Codable, Equatable, Sendable {
    public struct Header: Codable, Equatable, Sendable {
        public var name: String
        public var value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    /// With a path, as in the line.
    public var site = ""
    @NullAsEmpty public var methods: [String] = []
    /// What a request must have in its address, as id=1 or only id, and its headers, as X-Test: 1.
    @NullAsEmpty public var params: [String] = []
    @NullAsEmpty public var reqHeaders: [String] = []
    /// What a request must contain, in `part` of it (nil: anywhere).
    public var text: String?
    public var part: String?
    public var regex: Bool?
    @NullAsEmpty public var apps: [String] = []
    public var status = 200
    /// The Content-Type (nil: the helper finds it out).
    public var type: String?
    @NullAsEmpty public var headers: [Header] = []
    /// Base64 with `binary`.
    public var body: String?
    public var binary: Bool?
    public var vars: Bool?
    public var delayMS: Int64?
    /// What stands behind # in the line.
    public var comment: String?

    enum CodingKeys: String, CodingKey {
        case site, methods, params, text, part, regex, apps, status, type, headers, body, binary, vars, comment
        case delayMS = "delay_ms"
        case reqHeaders = "req_headers"
    }

    public init() {}
}

/// What the helper says about a fake: line (daemon.FakeLine).
public struct FakeLine: Codable, Equatable, Sendable {
    public var fake: FakeResponse?
    public var line: String?
    public var error: String?

    public init() {}
}

/// The fake: lines in the text of a policy's MITM tab.
public enum FakeLines {
    public struct Entry: Identifiable, Equatable, Sendable {
        /// Its place among the lines of the text.
        public let id: Int
        public let line: String
    }

    public static func all(in text: String) -> [Entry] {
        text.components(separatedBy: "\n").enumerated().compactMap { i, l in
            let line = l.trimmingCharacters(in: .whitespaces)
            return line.range(of: #"^fake\s*[\[:]"#, options: [.regularExpression, .caseInsensitive]) == nil ? nil : Entry(id: i, line: line)
        }
    }

    /// The text with `line` in the place of `old`, or at its end when that is
    /// gone or nil.
    public static func putting(_ line: String, for old: Entry?, in text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        if let old, let i = all(in: text).first(where: { $0 == old })?.id ?? all(in: text).first(where: { $0.line == old.line })?.id {
            lines[i] = line
        } else {
            while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}

/// A fake response as the form has it.
public struct FakeDraft: Identifiable, Equatable, Sendable {
    public let id = UUID()
    /// The line it is made from (nil: a new one).
    public let old: FakeLines.Entry?
    public var fake: FakeResponse
    public var status: String
    public var methods: String
    /// Conditions, one a line.
    public var params: String
    public var reqHeaders: String
    /// "Name: value", one a line.
    public var headers: String
    /// In seconds.
    public var delay: String
    public var apps: String

    public init(_ fake: FakeResponse = FakeResponse(), old: FakeLines.Entry? = nil) {
        self.fake = fake
        self.old = old
        status = String(fake.status)
        methods = fake.methods.joined(separator: ", ")
        params = fake.params.joined(separator: "\n")
        reqHeaders = fake.reqHeaders.joined(separator: "\n")
        headers = fake.headers.map { "\($0.name): \($0.value)" }.joined(separator: "\n")
        delay = fake.delayMS.map { ms in ms % 1000 == 0 ? String(ms / 1000) : String(Double(ms) / 1000) } ?? ""
        apps = fake.apps.map(PolicyRules.appLine).joined(separator: "\n")
    }

    private static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Takes the texts of the form. Returns what is wrong with them.
    public func read() -> (fake: FakeResponse, problem: String?) {
        var f = fake
        f.site = f.site.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let number = Int(status.trimmingCharacters(in: .whitespaces)), number != 0 else { return (f, tr("Enter the status as a number, such as 404.")) }
        f.status = number
        f.methods = methods.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map { $0.uppercased() }
        f.params = Self.lines(params)
        f.reqHeaders = Self.lines(reqHeaders)
        if f.text?.isEmpty != false { (f.text, f.part, f.regex) = (nil, nil, nil) }
        if f.part?.isEmpty == true { f.part = nil }
        if f.type?.isEmpty == true { f.type = nil }
        if f.body?.isEmpty == true { f.body = nil }
        if f.binary == true { f.body = f.body.map { String($0.filter { !$0.isWhitespace }) } }
        f.headers = []
        for line in headers.split(whereSeparator: \.isNewline) where !line.allSatisfy(\.isWhitespace) {
            guard let colon = line.firstIndex(of: ":") else { return (f, tr("Write each header as Name: value, one per line.")) }
            f.headers.append(.init(name: line[..<colon].trimmingCharacters(in: .whitespaces), value: line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)))
        }
        let seconds = delay.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        f.delayMS = nil
        if !seconds.isEmpty {
            guard let s = Double(seconds), s >= 0, s <= 60 else { return (f, tr("Enter the delay in seconds, 60 at most.")) }
            f.delayMS = s == 0 ? nil : Int64((s * 1000).rounded())
        }
        var rule = ContentRule()
        if let problem = rule.setApps(apps) { return (f, problem) }
        f.apps = rule.apps
        return (f, nil)
    }
}

extension HelperAPI {
    /// The parts of a fake: line (nil: it cannot be read).
    public func fake(of line: String) async throws -> FakeResponse? {
        try await fakeCall(JSONEncoder().encode(["line": line])).fake
    }

    /// The line of a fake response; the helper says what is wrong with it.
    public func line(of fake: FakeResponse) async throws -> String {
        let said = try await fakeCall(JSONEncoder().encode(["fake": fake]))
        guard let line = said.line else { throw HelperError.refused(said.error ?? "") }
        return line
    }
}
