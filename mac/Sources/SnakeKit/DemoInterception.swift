import Foundation

extension DemoHelper {
    /// The sample's settings.
    static func sampleInterception() -> Interception {
        var m = Interception()
        m.isOn = true
        m.domains = ["example.com", "news.example", "!bank.example.com"]
        var ads = ContentRule(direction: .download, place: .body, pattern: "\"ads\":true", action: .replace)
        ads.name = "No Ads"
        ads.replace = "\"ads\":false"
        ads.sites = ["news.example/api"]
        var track = ContentRule(direction: .upload, place: .url, pattern: "/track?", action: .block)
        track.name = "No Tracking"
        m.rules = [ads, track]
        return m
    }

    public func interceptionCall(_ method: String, _ path: String, body: Data?) async throws -> Data {
        if method == "POST", path == "/v1/mitm/ca" { sampleAuthority += 1 }
        let info = """
            {"subject":"Snake CA 3F2A","fingerprint":"\(sampleAuthority % 2 == 0 ? "3F:2A" : "9C:41"):7B:10:55:E8:0D:C4","not_before":"2026-12-01T10:00:00Z","not_after":"2036-11-28T10:00:00Z"}
            """
        let now = ISO8601DateFormatter().string(from: Date())
        let json: String
        switch (method, path.split(separator: "?")[0]) {
        case (_, "/v1/mitm"), (_, "/v1/mitm/passed"):
            if method == "DELETE" { samplePassed = false }
            let until = ISO8601DateFormatter().string(from: Date().addingTimeInterval(72_000))
            let passed = samplePassed ? """
                {"app":{"path":"/Applications/Bank.app/Contents/MacOS/Bank"},"name":"api.example.com","until":"\(until)","reason":"the app does not accept Snake's certificate"\(cfg.intercepts.blocksRefused ? ",\"blocked\":true" : "")}
                """ : ""
            json = "{\"on\":\(cfg.intercepts.isOn),\"ca\":\(info),\"intercepted\":128,\"hidden\":41,\"list\":[\(passed)]}"
        case (_, "/v1/mitm/ca"):
            json = "{\"info\":\(info),\"der\":\"c2FtcGxl\",\"profile\":\"\",\"probe\":\"c2FtcGxl\",\"probe_name\":\"snake-check.invalid\"}"
        case ("GET", "/v1/mitm/live"), ("PUT", "/v1/mitm/live"), ("DELETE", "/v1/mitm/live"):
            if method == "PUT", let body { sampleContent = (try? JSONDecoder().decode([String: Bool].self, from: body))?["content"] ?? false }
            if method == "DELETE" { sampleCleared = true }
            let events = sampleCleared || path.hasSuffix("after=3") ? "" : (1...3).map { sampleExchange($0, now, content: false) }.joined(separator: ",")
            json = "{\"events\":[\(events)],\"seq\":3,\"content\":\(sampleContent)}"
        default:
            json = sampleExchange(Int(path.split(separator: "/").last ?? "") ?? 1, now, content: sampleContent)
        }
        return Data(json.utf8)
    }

    private func sampleExchange(_ id: Int, _ now: String, content: Bool) -> String {
        let more = content ? #","req_headers":["accept: application/json","host: news.example"],"resp_headers":["content-type: application/json"],"resp_body":"{\"title\":\"Hello\",\"ads\":false}""# : ""
        let what = [
            #""host":"news.example","method":"GET","path":"/api/front?page=1","status":200,"received":18240,"edited":true,"matches":[{"rule":"No Ads","action":"replace","count":2}]"#,
            #""host":"example.com","method":"GET","path":"/","status":200,"received":1256"#,
            #""host":"example.com","method":"POST","path":"/track?id=7","received":0,"blocked":"upload","matches":[{"rule":"No Tracking","action":"block","count":1}]"#,
        ][max(1, min(id, 3)) - 1]
        return """
            {"id":\(id),"seq":\(id),"time":"\(now)","app":{"path":"/Applications/Safari.app/Contents/MacOS/Safari"},"proto":"h2",\(what),"sent":0,"ms":84,"done":true,"has_content":\(content)\(more)}
            """
    }
}
