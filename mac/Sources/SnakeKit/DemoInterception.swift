import Foundation

extension DemoHelper {
    /// The sample's settings.
    static func sampleInterception() -> Interception {
        var m = Interception()
        m.isOn = true
        return m
    }

    /// Those of the first policy.
    static func sampleContentRules() -> [ContentRule] {
        var ads = ContentRule(direction: .download, place: .body, pattern: "\"ads\":true", action: .replace)
        ads.name = "No Ads"
        ads.replace = "\"ads\":false"
        ads.sites = ["news.example/api"]
        var track = ContentRule(direction: .upload, place: .url, pattern: "/track?", action: .block)
        track.name = "No Tracking"
        return [ads, track]
    }

    static var sampleMITMLists: [MITMList] {
        var ads = MITMList(name: "No Ads in Pages", lines: ["# Made by example.org", "drop:news.example/ads", "remove:video.example;text:promoted", "!bank.example.com"])
        ads.source = "https://lists.example.org/pages.txt"
        ads.waiting = MITMUpdate(lines: ["# Made by example.org", "drop:news.example/ads", "drop:shop.example/track", "!bank.example.com"], mark: "sample")
        return [ads, MITMList(name: "Test Servers", lines: ["test.example", "header:test.example;set:\"X-Test: 1\""])]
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
        case ("GET", "/v1/dns/lists"):
            json = ##"{"doh_domains":["# Google","dns.google","# Cloudflare","cloudflare-dns.com","one.one.one.one"],"doh_addresses":["8.8.8.8","8.8.4.4","1.1.1.1","1.0.0.1"],"canary_domains":["use-application-dns.net","mask.icloud.com","mask-h2.icloud.com","mask-api.icloud.com"]}"##
        case ("POST", "/v1/dns/lists"):
            return body ?? Data("{}".utf8)
        case ("POST", "/v1/mitm/lists/read"):
            let text = body.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }?["text"] ?? ""
            return try JSONEncoder().encode(MITMListImport(list: MITMList(name: "", lines: Lines.split(text)), mark: "\(text.hashValue)"))
        case ("POST", "/v1/mitm/needs"):
            // Only plain names.
            guard let p = body.flatMap({ try? JSONDecoder().decode([String: Policy].self, from: $0) })?["policy"] else { return Data("[]".utf8) }
            return try JSONEncoder().encode(cfg.redirects(of: p).map { rule in
                let site = String(rule.split(separator: ":", maxSplits: 1).last?.prefix { $0 != ";" } ?? "")
                let state = p.mitm.contains("!" + site) ? "left_out" : p.mitm.contains(site) ? "listed" : p.mitmAuto ? "auto" : "needed"
                return NeededSite(rule: rule, site: site, state: ["left_out", "needed"].contains(state) ? state : p.mitmHeld == true ? "held" : cfg.intercepts.isOn ? state : "off")
            })
        case ("POST", "/v1/mitm/fake"):
            // Only the site, status and body.
            var said = FakeLine()
            if let f = body.flatMap({ try? JSONDecoder().decode([String: FakeResponse].self, from: $0) })?["fake"] {
                if f.site.isEmpty { said.error = "write one site, with a path if you like, as in example.com/api" }
                else { said.line = "fake" + (f.status == 200 ? "" : "[status=\(f.status)]") + ":" + f.site + (f.body.map { ";body:" + quoted($0) } ?? "") }
            } else if let line = body.flatMap({ try? JSONDecoder().decode([String: String].self, from: $0) })?["line"],
                      let m = line.wholeMatch(of: #/fake(?:\[status=(\d+)\])?:([^;]+)(?:;body:(".*"))?/#) {
                var f = FakeResponse()
                (f.site, f.status, f.body) = (String(m.2), m.1.flatMap { Int($0) } ?? 200, m.3.flatMap { try? JSONDecoder().decode(String.self, from: Data($0.utf8)) })
                said.fake = f
            }
            return try JSONEncoder().encode(said)
        case ("POST", "/v1/mitm/rule"):
            return try JSONEncoder().encode(Self.sampleRule(JSONDecoder().decode(RuleQuestion.self, from: body ?? Data())))
        case ("POST", "/v1/mitm/try"):
            json = Self.sampleTrial(try JSONDecoder().decode(TrialQuestion.self, from: body ?? Data()))
        case (_, "/v1/mitm/ca"):
            json = "{\"info\":\(info),\"der\":\"c2FtcGxl\",\"profile\":\"\",\"probe\":\"c2FtcGxl\",\"probe_name\":\"snake-check.invalid\"}"
        case ("GET", "/v1/mitm/live"), ("PUT", "/v1/mitm/live"), ("DELETE", "/v1/mitm/live"):
            if method == "PUT", let body { sampleContent = (try? JSONDecoder().decode([String: Bool].self, from: body))?["content"] ?? false }
            if method == "DELETE" { sampleCleared = true }
            if !sampleContent { sampleHold = HoldOrder(sites: []) }
            if sampleContent { sampleSeen = true }
            json = sampleLive(path, now)
        case ("PUT", "/v1/mitm/hold"):
            sampleHold = (try? JSONDecoder().decode(HoldOrder.self, from: body ?? Data())) ?? HoldOrder(sites: [])
            func held(_ was: String?, _ on: Bool) -> String? { on ? "waiting" : was == "waiting" ? "sent" : was }
            let what = sampleHold.what ?? .requests
            sampleHeld = held(sampleHeld, !sampleHold.sites.isEmpty && what != .answers)
            sampleHeldAnswer = held(sampleHeldAnswer, !sampleHold.sites.isEmpty && what != .requests)
            sampleChanges += 1
            json = sampleLive(path, now)
        case ("POST", "/v1/mitm/live/5/go"):
            guard sampleHeld == "waiting" else { throw HelperError.refused("this request is no longer waiting") }
            let answer = try JSONDecoder().decode(HeldAnswer.self, from: body ?? Data())
            sampleHeld = answer.stop == true ? "stopped" : answer.draft == nil ? "sent" : "changed"
            sampleChanges += 1
            json = sampleLive(path, now)
        case ("GET", "/v1/mitm/live/7/answer"):
            guard sampleHeldAnswer == "waiting" else { throw HelperError.refused("this answer is no longer waiting") }
            var a = AnswerDraft()
            (a.headers, a.body) = (["content-type: application/json", "x-cache: HIT"], #"{"item":7,"price":20}"#)
            return try JSONEncoder().encode(a)
        case ("POST", "/v1/mitm/live/7/answer"):
            guard sampleHeldAnswer == "waiting" else { throw HelperError.refused("this answer is no longer waiting") }
            let reply = try JSONDecoder().decode(HeldReply.self, from: body ?? Data())
            if let s = reply.answer?.status, !(200...599).contains(s) { throw HelperError.refused("the status has to be a number from 200 to 599") }
            sampleHeldAnswer = reply.stop == true ? "stopped" : reply.answer == nil ? "sent" : "changed"
            sampleChanges += 1
            json = sampleLive(path, now)
        case ("GET", let p) where p.hasSuffix("/request"):
            let id = UInt64(p.split(separator: "/").dropLast().last ?? "") ?? 1
            return try JSONEncoder().encode(Self.sampleDraft(id))
        case ("GET", let p) where p.hasSuffix("/curl"):
            json = #"{"text":"curl --globoff --url 'https://news.example/api/front?page=1&lang=en' \\\n  -H 'accept: application/json'"}"#
        case ("GET", "/v1/mitm/har"):
            json = #"{"log":{"version":"1.2","creator":{"name":"Snake","version":"demo"},"entries":[]}}"#
        case ("POST", "/v1/mitm/send"):
            (sampleAgain, sampleChanges) = (true, sampleChanges + 1)
            json = #"{"id":6}"#
        case ("GET", let p) where p.contains("/messages/"):
            json = Self.sampleMessage(Int(p.split(separator: "/").last ?? "") ?? 1)
        case _ where path.split(separator: "?")[0].hasSuffix("/body"):
            json = #"{"data":"c2FtcGxl","size":6}"#
        default:
            json = sampleExchange(Int(path.split(separator: "?")[0].split(separator: "/").last ?? "") ?? 1, now, content: sampleContent)
        }
        return Data(json.utf8)
    }

    /// Without the switch only what a rule recorded is there.
    private func sampleLive(_ path: String, _ now: String) -> String {
        let seq = (sampleSeen ? 5 : 3) + sampleChanges
        var ids = sampleSeen ? [1, 2, 3, 4, 8] : [1, 3]
        if sampleSeen, sampleHeld != nil { ids.append(5) }
        if sampleSeen, sampleAgain { ids.append(6) }
        if sampleSeen, sampleHeldAnswer != nil { ids.append(7) }
        let events = sampleCleared || path.hasSuffix("after=\(seq)") ? "" : ids.map { sampleExchange($0, now, content: false) }.joined(separator: ",")
        let hold = sampleHold.sites.map { "\"\($0)\"" }.joined(separator: ",")
        return "{\"events\":[\(events)],\"seq\":\(seq),\"content\":\(sampleContent),\"hold\":[\(hold)],\"hold_what\":\"\(sampleHold.what?.rawValue ?? "")\"}"
    }

    struct RuleQuestion: Decodable {
        var id: UInt64
        var make: RuleForm
    }

    struct TrialQuestion: Decodable {
        var id: UInt64
        var lines: [String]
        var content: [ContentRule]
    }

    /// Not as fine as the helper, which knows what a line can say.
    static func sampleRule(_ q: RuleQuestion) -> MadeRule {
        let (f, url) = (q.make, URL(string: sampleDraft(q.id).url))
        let site = (url?.host() ?? "example.com") + (f.whole ? "" : url?.path() ?? "")
        let quoted = { (s: String) in s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } ? s : "\"" + s.replacing("\"", with: "\\\"") + "\"" }
        var made = MadeRule()
        var options = f.kind == .change && f.direction == .upload ? ["in=upload"] : f.kind == .change ? ["in=download"] : []
        if !f.method.isEmpty { options.append("method=" + f.method) }
        let head = (options.isEmpty ? "" : "[" + options.joined(separator: ";") + "]") + ":" + site
        switch f.kind {
        case .block: made.line = "drop" + head
        case .fake:
            var fake = FakeResponse()
            (fake.site, fake.methods) = (site, f.method.isEmpty ? [] : [f.method])
            (fake.type, fake.body) = ("application/json", "{\"title\":\"Hello\",\"ads\":false}")
            made.fake = fake
        case .change where !f.remove && f.to.isEmpty: made.error = "write what to put there, or choose to remove it"
        case .change where f.what == .header: made.line = "header" + head + (f.remove ? ";delete:" + quoted(f.name) : ";set:" + quoted(f.name + ": " + f.to))
        case .change: made.line = (f.remove ? "remove" : "replace") + head + ";" + f.what.rawValue + ":" + quoted(f.find) + (f.remove ? "" : ";to:" + quoted(f.to))
        }
        return made
    }

    /// Whether a line is for the address, by its site and path alone.
    private static func fits(_ line: String, _ url: URL?) -> Bool {
        let bare = line.hasPrefix("!") ? String(line.dropFirst()) : line
        let from = bare.range(of: "]:")?.upperBound ?? bare.firstIndex(of: ":").map(bare.index(after:)) ?? bare.startIndex
        let parts = bare[from...].prefix { $0 != ";" }.split(separator: "/", maxSplits: 1)
        guard let site = parts.first, let url, let host = url.host() else { return false }
        return (site == "*" || host == site || host.hasSuffix("." + site)) && (parts.count == 1 || url.path().hasPrefix("/" + parts[1]))
    }

    /// Every line with a command changes the sample answer the same way.
    static func sampleTrial(_ q: TrialQuestion) -> String {
        let commands = q.lines.map { $0.prefix { $0 != ":" && $0 != "[" } }
        let url = URL(string: sampleDraft(q.id).url)
        let first = q.lines.indices.first { ["drop", "fake", "replace", "remove", "header"].contains(commands[$0]) && fits(q.lines[$0], url) }
        let lines = q.lines.indices.map { i in
            let state = !fits(q.lines[i], url) ? "other" : q.lines[i].hasPrefix("!") ? "leaves" : q.lines[i].contains(":") ? "unreached" : "opens"
            return i == first ? "{\"state\":\"matched\",\"count\":1}" : "{\"state\":\"\(state)\"}"
        }
        let content = q.content.map { _ in "{\"state\":\"none\"}" }
        let end = first.map { commands[$0] == "drop" ? ",\"blocked\":\"upload\"" : (commands[$0] == "fake" ? ",\"faked\":true" : "") + ",\"changes\":" + sampleChanged } ?? ""
        return "{\"opened\":\(!q.lines.isEmpty),\"lines\":[\(lines.joined(separator: ","))],\"content\":[\(content.joined(separator: ","))]\(end)}"
    }

    private static let sampleChanged = ##"[{"of":"answer","part":"body","lines":[{"pieces":[{"text":"{"}]},{"pieces":[{"text":"  \"title\": \"Hello\","}]},{"kind":"old","pieces":[{"text":"  \"ads\": "},{"text":"true","changed":true},{"text":","}]},{"kind":"new","pieces":[{"text":"  \"ads\": "},{"text":"false","changed":true},{"text":","}]},{"pieces":[{"text":"  \"stories\": ["}]},{"pieces":[{"text":"    {"}]},{"kind":"skip","n":9}]}]"##

    static func sampleDraft(_ id: UInt64) -> RequestDraft {
        var d = RequestDraft()
        d.from = id
        if id == 5 {
            d.method = "POST"
            d.url = "https://example.com/cart"
            d.headers = ["content-type: application/json", "cookie: session=7f3a"]
            d.body = "{\"item\":7,\"count\":1}"
        } else {
            d.method = "GET"
            d.url = "https://news.example/api/front?page=1&lang=en"
            d.headers = ["accept: application/json", "cookie: session=7f3a; theme=dark"]
        }
        return d
    }

    /// In the marks that values of lines have: those of JSON are among them.
    private func quoted(_ s: String) -> String { (try? JSONEncoder().encode(s)).map { String(decoding: $0, as: UTF8.self) } ?? "" }

    private func sampleExchange(_ id: Int, _ now: String, content: Bool) -> String {
        // The list says that contents are kept, without them.
        let more = content ? "," + [Self.sampleNews, Self.samplePicture, Self.sampleBlocked, Self.sampleTalk(now), Self.sampleWaiting, Self.sampleNews, Self.sampleOffer, Self.sampleStream][max(1, min(id, 8)) - 1] : ""
        let what = [
            #""host":"news.example","method":"GET","path":"/api/front?page=1&lang=en","status":200,"received":95,"edited":true,"matches":[{"rule":"No Ads","action":"replace","count":2}]"#,
            #""host":"news.example","method":"GET","path":"/logo.png","status":200,"received":473"#,
            #""host":"example.com","method":"POST","path":"/track?id=7","received":0,"blocked":"upload","matches":[{"rule":"No Tracking","action":"block","count":1}]"#,
            #""host":"chat.example","method":"GET","path":"/live","status":101,"received":1108,"websocket":true,"msgs_sent":2,"msgs_received":2,"msgs_blocked":1"#,
            #""host":"example.com","method":"POST","path":"/cart","held":"\#(sampleHeld ?? "waiting")","received":\#(sampleHeld == "waiting" ? "0" : "18,\"status\":200")"#,
            #""host":"news.example","method":"GET","path":"/api/front?page=1&lang=en","status":200,"received":95,"again":true"#,
            #""host":"example.com","method":"GET","path":"/offer","status":200,"received":21,"held_answer":"\#(sampleHeldAnswer ?? "waiting")"\#(sampleHeldAnswer == "stopped" ? ",\"blocked\":\"download\"" : "")"#,
            #""host":"news.example","method":"POST","path":"/ask","status":200,"received":73,"stream":true,"resp_cut":true,"resp_more":true"#,
        ][max(1, min(id, 8)) - 1]
        return """
            {"id":\(id),"seq":\(id),"time":"\(now)","conn":\(id == 3 ? 2 : 1),"app":{"path":"/Applications/Safari.app/Contents/MacOS/Safari"},"proto":"h2",\(what),"sent":0,"ms":84,"done":\(id != 4 && id != 8 && (id != 5 || sampleHeld != "waiting") && (id != 7 || sampleHeldAnswer != "waiting")),"has_content":\(content || sampleSeen)\(more)}
            """
    }

    /// A WebSocket's messages.
    private static func sampleTalk(_ now: String) -> String {
        let said = [
            ##"{"n":1,"sent":true,"kind":"text","size":25,"text":"{\"type\":\"hello\",\"user\":7}""##,
            ##"{"n":2,"kind":"text","size":36,"text":"{\"type\":\"text\",\"text\":\"Hi Ada!\"}","edited":true"##,
            ##"{"n":3,"sent":true,"kind":"text","size":17,"text":"{\"type\":\"typing\"}","blocked":true"##,
            ##"{"n":4,"kind":"binary","size":1072"##,
        ].map { $0 + ",\"time\":\"\(now)\"}" }.joined(separator: ",")
        return ##""req_headers":["upgrade: websocket"],"resp_headers":["upgrade: websocket"],"parsed":{"req_headers":[{"name":"Upgrade","value":"websocket"}],"resp_headers":[{"name":"Upgrade","value":"websocket"}]},"messages":["## + said + "]"
    }

    private static func sampleMessage(_ n: Int) -> String {
        switch n {
        case 1: ##"{"parsed":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"type\""},{"text":": "},{"kind":"string","text":"\"hello\""},{"text":",\n  "},{"kind":"key","text":"\"user\""},{"text":": "},{"kind":"number","text":"7\n"},{"text":"}"}]],"raw":["{\"type\":\"hello\",\"user\":7}"]}}"##
        case 2: ##"{"parsed":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"type\""},{"text":": "},{"kind":"string","text":"\"text\""},{"text":",\n  "},{"kind":"key","text":"\"text\""},{"text":": "},{"kind":"string","text":"\"Hi Ada!\"\n"},{"text":"}"}]],"raw":["{\"type\":\"text\",\"text\":\"Hi Ada!\"}"]}}"##
        case 3: ##"{"parsed":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"type\""},{"text":": "},{"kind":"string","text":"\"typing\"\n"},{"text":"}"}]],"raw":["{\"type\":\"typing\"}"]}}"##
        default: ##"{"parsed":{"kind":"text","blocks":[[{"text":"00000000  0a 05 53 6e 61 6b 65 10  2a 1a 03 01 02 03 00 ff  |..Snake.*.......|\n"}]],"raw":["00000000  0a 05 53 6e 61 6b 65 10  2a 1a 03 01 02 03 00 ff  |..Snake.*.......|\n"],"cut":true}}"##
        }
    }

    /// Two answers as the helper gives them.
    private static let sampleNews = ##""req_headers":["accept: application/json","cookie: session=7f3a; theme=dark"],"resp_headers":["cache-control: private, max-age=60","content-type: application/json"],"resp_whole":{"size":2411724},"resp_body":"{\"title\":\"Hello\",\"ads\":false,\"stories\":[{\"id\":1,\"score\":4.5,\"by\":\"Ada\"},{\"id\":2,\"score\":null}]}","parsed":{"query":[{"name":"page","value":"1"},{"name":"lang","value":"en"}],"req_headers":[{"name":"Accept","value":"application/json"},{"name":"Cookie","value":"session=7f3a; theme=dark","parts":[{"name":"session","value":"7f3a"},{"name":"theme","value":"dark"}]}],"resp_headers":[{"name":"Cache-Control","value":"private, max-age=60","parts":[{"name":"private"},{"name":"max-age","value":"60"}]},{"name":"Content-Type","value":"application/json"}],"resp_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"title\""},{"text":": "},{"kind":"string","text":"\"Hello\""},{"text":",\n  "},{"kind":"key","text":"\"ads\""},{"text":": "},{"kind":"word","text":"false"},{"text":",\n  "},{"kind":"key","text":"\"stories\""},{"text":": [\n    {\n      "},{"kind":"key","text":"\"id\""},{"text":": "},{"kind":"number","text":"1"},{"text":",\n      "},{"kind":"key","text":"\"score\""},{"text":": "},{"kind":"number","text":"4.5"},{"text":",\n      "},{"kind":"key","text":"\"by\""},{"text":": "},{"kind":"string","text":"\"Ada\"\n    "},{"text":"},\n    {\n      "},{"kind":"key","text":"\"id\""},{"text":": "},{"kind":"number","text":"2"},{"text":",\n      "},{"kind":"key","text":"\"score\""},{"text":": "},{"kind":"word","text":"null\n    "},{"text":"}\n  ]\n}"}]],"raw":["{\"title\":\"Hello\",\"ads\":false,\"stories\":[{\"id\":1,\"score\":4.5,\"by\":\"Ada\"},{\"id\":2,\"score\":null}]}"]},"changes":"## + sampleChanged + ##"}"##
    private static let sampleBlocked = ##""req_headers":["content-type: application/json"],"req_body":"{\"page\":\"front\",\"seconds\":42}","parsed":{"query":[{"name":"id","value":"7"}],"req_headers":[{"name":"Content-Type","value":"application/json"}],"req_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"page\""},{"text":": "},{"kind":"string","text":"\"front\""},{"text":",\n  "},{"kind":"key","text":"\"seconds\""},{"text":": "},{"kind":"number","text":"42\n"},{"text":"}"}]],"raw":["{\"page\":\"front\",\"seconds\":42}"]}}"##
    private static let sampleWaiting = ##""req_headers":["content-type: application/json"],"req_body":"{\"item\":7,\"count\":1}","parsed":{"req_headers":[{"name":"Content-Type","value":"application/json"}],"req_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"item\""},{"text":": "},{"kind":"number","text":"7"},{"text":",\n  "},{"kind":"key","text":"\"count\""},{"text":": "},{"kind":"number","text":"1\n"},{"text":"}"}]],"raw":["{\"item\":7,\"count\":1}"]}}"##
    private static let sampleOffer = ##""req_headers":["accept: application/json"],"resp_headers":["content-type: application/json","x-cache: HIT"],"resp_body":"{\"item\":7,\"price\":20}","parsed":{"req_headers":[{"name":"Accept","value":"application/json"}],"resp_headers":[{"name":"Content-Type","value":"application/json"},{"name":"X-Cache","value":"HIT"}],"resp_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"item\""},{"text":": "},{"kind":"number","text":"7"},{"text":",\n  "},{"kind":"key","text":"\"price\""},{"text":": "},{"kind":"number","text":"20\n"},{"text":"}"}]],"raw":["{\"item\":7,\"price\":20}"]}}"##
    private static let sampleStream = ##""parsed":{"req_headers":[{"name":"Accept","value":"text/event-stream"},{"name":"Content-Type","value":"application/json"}],"resp_headers":[{"name":"Content-Type","value":"text/event-stream"}],"req_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"ask\""},{"text":": "},{"kind":"string","text":"\"Say hello\""},{"text":",\n  "},{"kind":"key","text":"\"stream\""},{"text":": "},{"kind":"word","text":"true\n"},{"text":"}"}]],"raw":["{\"ask\":\"Say hello\",\"stream\":true}"]},"resp_body":{"kind":"text","format":"SSE","blocks":[[{"kind":"key","text":"event"},{"text":": word\n"},{"kind":"key","text":"data"},{"text":": {"},{"kind":"key","text":"\"text\""},{"text":":"},{"kind":"string","text":"\"Hello\""},{"text":"}\n\n"},{"kind":"key","text":"event"},{"text":": word\n"},{"kind":"key","text":"data"},{"text":": {"},{"kind":"key","text":"\"text\""},{"text":":"},{"kind":"string","text":"\" there\""},{"text":"}\n\n"}]],"raw":["event: word\ndata: {\"text\":\"Hello\"}\n\nevent: word\ndata: {\"text\":\" there\"}\n\n"]}},"req_body":"{\"ask\":\"Say hello\",\"stream\":true}","req_headers":["accept: text/event-stream","content-type: application/json"],"resp_body":"event: word\ndata: {\"text\":\"Hello\"}\n\nevent: word\ndata: {\"text\":\" there\"}\n\n","resp_headers":["content-type: text/event-stream"]"##
    private static let samplePicture = ##""req_headers":["accept: image/*"],"resp_headers":["content-type: image/png"],"parsed":{"req_headers":[{"name":"Accept","value":"image/*"}],"resp_headers":[{"name":"Content-Type","value":"image/png"}],"resp_body":{"kind":"image","format":"PNG","data":"iVBORw0KGgoAAAANSUhEUgAAAEAAAABAAgMAAADXB5lNAAAADFBMVEUAAAAufTKBx4T///+bL6pVAAAAAXRSTlMAQObYZgAAAXtJREFUeNp0lCFy60AMhpXM5IE8HNIbNKS8oMkRAvwHBBX7PuYlnrF/gxzBOY9RsIHV2ZVsx97pgszkm9W32pVk+WPtgMvq/5IAALDa8LoFWG7xDfOWAwAAQLaKGGM2mNZ5qRglk2KUAEvJi8IkrriydImDnLUDd5IszHrwCLI0AADAjYwxE8gn4Key0Z7x3I0rWh2C9eyn3qiqXQlcRtCoal/PIL+r6sAZsJ3Auzl14F1ZIJOjKzo2wZrJsTAFybavAygB8D6Q4SeAOqbVk2yURSafjGl1BspMvlggb5S14UxOtOjCAis5ddHPeNYQQNDFa4RsAhhoKcV8u0o+lJZ0BH0l/7VjO3C84o/s1V/CbvCUfetvZdan7MPTsPSX1adsG7XnNclDtlQrAOKtHyJstasxlktEaFX1aojI0eoOALhWIvJGEuMK4J9VGQCAbxHZzQrgIiKbfFJ4567bMm3cpLWT5k/GIx2gZMSSIUzHNBnkdNSTj8HL+h0AAS9v7U8slUAAAAAASUVORK5CYII=","raw":["00000000  89 50 4e 47 0d 0a 1a 0a  00 00 00 0d 49 48 44 52  |.PNG........IHDR|\n00000010  00 00 00 40 00 00 00 40  02 03 00 00 00 d7 07 99  |...@...@........|\n00000020  4d 00 00 00 0c 50 4c 54  45 00 00 00 2e 7d 32 81  |M....PLTE....}2.|\n00000030  c7 84 ff ff ff 9b 2f aa  55 00 00 00 01 74 52 4e  |....../.U....tRN|\n00000040  53 00 40 e6 d8 66 00 00  01 7b 49 44 41 54 78 da  |S.@..f...{IDATx.|\n00000050  74 94 21 72 eb 40 0c 86  95 cc e4 81 3c 1c d2 1b  |t.!r.@......<...|\n"]}}"##
}
