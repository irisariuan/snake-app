import Foundation
import Testing

@testable import SnakeKit

@Suite struct InterceptionTests {
    @Test func settings() throws {
        let json = #"{"version":1,"mode":"isolated","tunnels":[],"policies":[],"mitm":{"on":true,"ech_only":true,"block_refused":true}}"#
        var c = try ClientConfig.answer(Data(json.utf8))
        #expect(!c.newer && c.intercepts.isOn && c.intercepts.hiddenOnly && c.intercepts.blocksRefused)
        #expect(try ClientConfig.answer(JSONEncoder().encode(c)) == c)
        c.intercepts.isOn = false
        c.intercepts.hiddenOnly = false
        // On unless it was switched off.
        #expect(c.intercepts.upgradesECH)
        c.intercepts.upgradesECH = false
        #expect(try String(decoding: JSONEncoder().encode(c.intercepts), as: UTF8.self).contains(#""ech_as_sent":true"#))
        c.intercepts.upgradesECH = true
        #expect(c.intercepts.echAsSent == nil)
        c.intercepts.opensECH = true
        #expect(try String(decoding: JSONEncoder().encode(c.intercepts), as: UTF8.self).contains(#""open_ech":true"#))
        #expect(try ClientConfig.answer(JSONEncoder().encode(c)) == c)
        c.intercepts.opensECH = false
        c.intercepts.blocksRefused = false
        #expect(c.mitm == nil)
        #expect(try !String(decoding: JSONEncoder().encode(c), as: UTF8.self).contains("\"mitm\":"))
    }

    @Test func keptBodies() throws {
        var m = Interception()
        #expect(m.keptChoices.count == 6 && m.kept == 0)
        m.kept = -1
        #expect(m.keptChoices.count == 6 && m.keptChoices.contains { $0.value == -1 })
        m.kept = 5 << 20
        #expect(m.keptChoices.last?.value == 5 << 20 && m.keptChoices.count == 7)
        // Back to the start only: the helper has to be told, and answers without it.
        m.kept = 0
        #expect(try String(decoding: JSONEncoder().encode(m), as: UTF8.self).contains(#""keep_bodies":0"#))
        var sent = ClientConfig(), has = ClientConfig()
        m.isOn = true
        sent.mitm = m
        m.keepBodies = nil
        has.mitm = m
        #expect(has.holds(sent))
    }

    @Test func acceptsIncoming() throws {
        var m = Interception()
        #expect(!m.acceptsIncoming)
        m.acceptsIncoming = true
        #expect(try String(decoding: JSONEncoder().encode(m), as: UTF8.self).contains(#""accept_incoming":true"#))
        // Off again: the helper has to be told, and answers without it.
        m.acceptsIncoming = false
        #expect(try String(decoding: JSONEncoder().encode(m), as: UTF8.self).contains(#""accept_incoming":false"#))
        var sent = ClientConfig(), has = ClientConfig()
        m.isOn = true
        sent.mitm = m
        m.acceptIncoming = nil
        has.mitm = m
        #expect(has.holds(sent))
        sent.mitm?.acceptsIncoming = true
        #expect(!has.holds(sent))
    }

    @Test func capturesUnseen() throws {
        var m = Interception()
        #expect(m.capturesUnseen)
        m.capturesUnseen = false
        #expect(m.onlyWatched == true)
        // On again: the helper has to be told, and answers without it.
        m.capturesUnseen = true
        #expect(try String(decoding: JSONEncoder().encode(m), as: UTF8.self).contains(#""only_watched":false"#))
        var sent = ClientConfig(), has = ClientConfig()
        m.isOn = true
        sent.mitm = m
        m.onlyWatched = nil
        has.mitm = m
        #expect(has.holds(sent))
    }

    @Test func fileNames() throws {
        func name(_ path: String, _ type: String = "", sent: Bool = false) throws -> String {
            let headers = type.isEmpty ? "[]" : "[\"Content-Type: \(type)\"]"
            return try GoTime.decoder().decode(Exchange.self, from: Data(#"{"id":1,"time":"2026-12-24T10:00:00Z","app":{"path":"/x"},"host":"a.example","method":"GET","sent":0,"received":0,"ms":1,"done":true,"path":"\#(path)","req_headers":\#(headers),"resp_headers":\#(headers)}"#.utf8)).fileName(sent: sent)
        }
        #expect(try name("/a/movie.mp4?x=/y.exe") == "movie.mp4")
        #expect(try name("/a/list", "application/json; charset=utf-8") == "list.json")
        #expect(try name("/", "image/png") == "answer.png")
        #expect(try name("/up.php", "text/plain", sent: true) == "request.txt")
        #expect(try name("/" + String(repeating: "a", count: 300) + ".zip").count == 80)
    }

    @Test func aPolicysRules() throws {
        var p = Policy(id: 1, name: "P")
        #expect(!p.hasSites)
        // Sent also when it is empty: without the field the helper keeps the rules.
        #expect(try String(decoding: JSONEncoder().encode(p), as: UTF8.self).contains(#""mitm":[]"#))
        p.setSites(" a.example \n\n# why\ndrop:b.example/ads\ndrop:b.example/ads")
        #expect(p.mitm == ["a.example", "# why", "drop:b.example/ads", "drop:b.example/ads"] && p.hasSites)
        // From another device they wait until they are agreed to.
        p.mitmHeld = true
        #expect(try JSONDecoder().decode(Policy.self, from: JSONEncoder().encode(p)) == p)
        p.setSites(p.sitesText)
        #expect(p.mitmHeld == true)
        p.setSites("a.example")
        #expect(p.mitmHeld == true)
        p.setSites("")
        #expect(p.mitmHeld == nil)
        p.mitm = ["# why"]
        #expect(!p.hasSites)
    }

    @Test func openedByItself() throws {
        var p = ClientConfig().newPolicy()
        // Sent also when it is off: without the field the helper keeps it.
        #expect(try !p.mitmAuto && String(decoding: JSONEncoder().encode(p), as: UTF8.self).contains(#""mitm_auto":false"#))
        #expect(try !JSONDecoder().decode(Policy.self, from: Data(#"{"id":1,"name":"P","enabled":true}"#.utf8)).mitmAuto)
        p = ClientConfig().newPolicy(intercepts: true)
        #expect(try p.mitmAuto && p.hasMITM && !p.hasMITMRules && JSONDecoder().decode(Policy.self, from: JSONEncoder().encode(p)) == p)
        // It waits with the rules, and is this device's own, also of a router's policy.
        p.mitmHeld = true
        p.setSites("")
        var c = ClientConfig()
        c.policies = [p]
        #expect(p.mitmHeld == true && c.waitingForYes.isEmpty)
        var was = p
        (was.mitmAuto, was.mitmHeld) = (false, nil)
        #expect(p.sameOnRouter(as: was))
        c.policies = [was]
        c.saveOwn(p, opened: was, profiles: [], were: [])
        #expect(c.policies[0].mitmAuto && c.policies[0].mitmHeld == true)
        #expect(c.routersPart(of: p.id).policies.first?.mitmAuto == false)

        func s(_ site: String, _ state: String, rule: String = "r") -> NeededSite { NeededSite(rule: rule, site: site, state: state) }
        let shown = NeededSite.shown([s("a", "auto"), s("b", "needed"), s("a", "auto", rule: "other"), s("", "later"), s("c", "listed")])
        #expect(shown.map(\.title) == ["b", "r", "a", "c"] && shown[1].detail == "later")
    }

    @Test func ruleCheck() {
        let r = RuleCheck.local("app:x\nreplace:a.example;text:old text;to:new\na b", mode: .intercept, cursor: 0)
        #expect(r.lines.map(\.kind) == ["site", "site", "site"] && r.errors == 1)
        #expect(RuleCheck.local("dr", mode: .intercept, cursor: 2).completion?.items.map(\.text) == ["drop:"])
        #expect(RuleCheck.local("drop[in=u", mode: .intercept, cursor: 9).completion?.items.map(\.text) == ["upload"])
        #expect(RuleCheck.local("sl", mode: .intercept, cursor: 2).completion?.items.map(\.text) == ["slow:"])
        #expect(RuleCheck.local("slow[", mode: .intercept, cursor: 5).completion?.items.map(\.text) == ["delay=", "speed=", "method=", "status="])
    }

    @Test func rules() throws {
        var m = Policy(id: 1, name: "P")
        // Sent also when there are none: without the field the helper keeps them.
        #expect(try String(decoding: JSONEncoder().encode(m), as: UTF8.self).contains(#""content":[]"#))
        m.content = DemoHelper.sampleContentRules()
        let old = m.content[1]
        m.content.swapAt(0, 1)
        var new = old
        new.pattern = "/t"
        m.save(new, replacing: old)
        #expect(m.content[0] == new && m.content.count == 2)
        m.save(old, replacing: old) // gone meanwhile
        #expect(m.content.count == 3 && m.content[2] == old)
        // They wait together with the lines.
        m.mitmHeld = true
        m.setSites("")
        #expect(try m.mitmHeld == true && !m.hasSites && JSONDecoder().decode(Policy.self, from: JSONEncoder().encode(m)) == m)
        for r in m.content { m.delete(r) }
        #expect(m.mitmHeld == nil && !m.hasMITM)
        new.direction = .download
        new.name = " "
        new.regex = false
        new.replace = "x"
        let t = new.tidied
        #expect(t.place == .body && t.name == nil && t.regex == nil && t.replace == nil && !new.places.contains(.url))
    }

    @Test func liveTraffic() async throws {
        let demo = DemoHelper()
        // Without the switch too, but nothing of what is in them.
        let bare = try await demo.liveTraffic(after: 0)
        #expect(bare.events.map(\.id) == [1, 2, 3, 4, 8] && !bare.content && bare.stay == true)
        _ = try await demo.keepContent(true)
        var l = LiveTraffic()
        l.add(try await demo.liveTraffic(after: 0), after: 0)
        #expect(l.events.map(\.id) == [1, 2, 3, 4, 8] && l.seq == 5 && l.events[3].outcome == "Connected" && l.events[3].detail == "Safari · 4 messages" && l.events[2].outcome == "Blocked" && l.events[0].outcome == "200")
        var stream = l.events[4]
        #expect(stream.detail == "Safari · Streaming · 73 bytes" && stream.progress == "200 · Streaming" && stream.symbol == "dot.radiowaves.left.and.right")
        stream.done = true
        #expect(stream.detail == "Safari · Streamed · 73 bytes" && stream.progress == "200" && stream.symbol == "arrow.down")
        stream.heldAnswer = "stopped"
        #expect(!stream.detail.contains("Stream"))
        #expect(try await demo.exchange(8).parsed?.answerBody?.format == "SSE")
        // One that changed, and an answer that came too late.
        var more = LiveTraffic()
        more.events = [l.events[0]]
        more.events[0].status = 500
        more.seq = 6
        more.content = true
        l.add(more, after: 5)
        #expect(l.events.count == 5 && l.events[0].status == 500)
        l.add(more, after: 5)
        #expect(l.seq == 6)
        // The helper started again.
        more.seq = 1
        l.add(more, after: 6)
        #expect(l.events.count == 1 && l.seq == 1)
        more.events = (0..<250).map { var e = more.events[0]; e.id = UInt64($0); return e }
        l.add(more, after: 1)
        #expect(l.events.count == LiveTraffic.most && l.events.last?.id == 249)
        // A WebSocket that goes on stays, but the list is not only for those.
        more.events[0].webSocket = true
        more.events[0].done = false
        var sockets = LiveTraffic()
        sockets.add(more, after: 0)
        #expect(sockets.events.count == LiveTraffic.most && sockets.events.first?.id == 0 && sockets.events[1].id == 51)
        for i in 0..<120 { (more.events[i].webSocket, more.events[i].stream, more.events[i].done) = (i % 2 == 0, i % 2 == 1, false) }
        sockets = LiveTraffic()
        sockets.add(more, after: 0)
        #expect(sockets.events.count == LiveTraffic.most && sockets.events.filter(\.staysOpen).count == 100 && sockets.events.last?.id == 249)
        var talk = try await demo.exchange(4)
        #expect(talk.messages.map(\.sent) == [true, nil, true, nil] && talk.messages[2].detail == "17 bytes · Blocked" && talk.messages[3].line == "Binary data")
        #expect(try await demo.message(1, of: 4).parsed?.format == "JSON")
        #expect(talk.hasRaw() && talk.hasRaw(request: false, answer: false))
        talk.dropContents()
        #expect(talk.messages.isEmpty && !talk.hasRaw())
        // Parsed or raw is a choice only for what was kept.
        func raw(_ rest: String) throws -> Exchange {
            try GoTime.decoder().decode(Exchange.self, from: Data(#"{"id":1,"time":"2026-12-24T10:00:00Z","app":{},"scheme":"https","host":"a.example","method":"GET","path":"/?q=1","sent":0,"received":9,"ms":1,"done":true,"matches":[],\#(rest)}"#.utf8))
        }
        #expect(try !raw(#""parsed":{"query":[{"name":"q","value":"1"}]}"#).hasRaw())
        #expect(try !raw(#""parsed":{"resp_body":{"kind":"left_out"}}"#).hasRaw())
        #expect(try !raw(#""resp_headers":["a: b"]"#).hasRaw())
        let answered = try raw(#""resp_headers":["a: b"],"parsed":{"resp_headers":[{"name":"A","value":"b"}],"resp_body":{"kind":"left_out"}}"#)
        #expect(answered.hasRaw() && !answered.hasRaw(answer: false))
        let news = try await demo.exchange(1), logo = try await demo.exchange(2)
        #expect(news.answerHeaders.count == 2 && news.parsed?.query.map(\.name) == ["page", "lang"])
        #expect(news.parsed?.requestHeaders[1].parts.map(\.value) == ["7f3a", "dark"])
        #expect(news.parsed?.answerBody?.format == "JSON" && news.parsed?.answerBody?.blocks[0][1].kind == "key")
        #expect(news.parsed?.answerBody?.raw == [news.answerBody ?? ""] && news.parsed?.requestBody == nil)
        #expect(logo.parsed?.answerBody?.kind == "image" && logo.parsed?.answerBody?.raw.count == 1)
        #if canImport(ImageIO)
        let data = try #require(logo.parsed?.answerBody?.data)
        let picture = try #require(SitePicture.open(data))
        #expect(picture.width == 64 && picture.image.width == 64 && SitePicture.open(data.prefix(30)) == nil && SitePicture.open(Data()) == nil)
        // It says that it is 65535 x 65535.
        var huge = data
        huge.replaceSubrange(16..<24, with: [0, 0, 255, 255, 0, 0, 255, 255])
        #expect(SitePicture.open(huge) == nil)
        #endif
        #expect("a\n\n".withoutLastBreak == "a\n" && "a".withoutLastBreak == "a")
        // Switched off they stay, but not what the browser told. An older
        // helper keeps only what a rule was for.
        var told = logo
        told.id = 9
        told.browser = try JSONDecoder().decode(Exchange.Told.self, from: Data("{}".utf8))
        l.events = [news, logo, told]
        l.switched(to: false, stay: true)
        #expect(l.events.map(\.id) == [1, 2])
        l.switched(to: false, stay: false)
        #expect(l.events.map(\.id) == [1])
        #expect(try await demo.clearLive().events.isEmpty)
    }

    @Test @MainActor func pausedAnswers() async throws {
        let demo = DemoHelper(), s = LiveTrafficState()
        _ = await s.keepContent(true, demo)
        #expect(await s.hold(["example.com"], .answers, demo) == nil && s.holdingWhat == .answers)
        #expect(s.waitingText("a") == "Answers of a are paused.")
        await s.read(demo)
        let e = try #require(s.live.events.last)
        #expect(e.id == 7 && e.isWaiting && e.answerWaits && e.outcome == "Paused" && s.waitingText("a") == "1 answer waits for you.")
        var a = try await demo.answerDraft(7)
        #expect(a.status == 200 && !a.isBodyFixed && a.body.contains("price"))
        a.status = 99
        await #expect(throws: (any Error).self) { try await demo.passOn(7, HeldReply(answer: a)) }
        a.status = 404
        _ = try await demo.passOn(7, HeldReply(answer: a))
        await s.read(demo)
        #expect(s.waiting == 0 && s.live.events.last?.detail.contains("changed by you") == true)
        // Both: a request and an answer.
        _ = await s.hold(["example.com"], .both, demo)
        await s.read(demo)
        #expect(s.waitingText("a") == "2 requests and answers wait for you.")
        _ = try await demo.passOn(7, HeldReply(stop: true))
        await s.read(demo)
        let stopped = try #require(s.live.events.first { $0.id == 7 })
        #expect(stopped.outcome == "Stopped" && stopped.missing.contains("You stopped this answer, so the app did not get it.") && s.waiting == 1)
        await #expect(throws: (any Error).self) { try await demo.answerDraft(7) }
        // Of an older helper, and what is sent.
        #expect(try JSONDecoder().decode(LiveTraffic.self, from: Data(#"{"events":[],"seq":1,"content":true,"hold":["a"]}"#.utf8)).holdWhat == nil)
        #expect(String(decoding: try JSONEncoder().encode(HeldReply()), as: UTF8.self) == "{}")
    }

    @Test func protobufDrafts() throws {
        let note = "This is Protobuf, written with the numbers of its fields. Snake turns it back into bytes."
        func read<T: Decodable>(_ text: String) throws -> T { try JSONDecoder().decode(T.self, from: Data(text.utf8)) }
        func written(_ draft: some Encodable) throws -> String { String(decoding: try JSONEncoder().encode(draft), as: UTF8.self) }
        let d: RequestDraft = try read(#"{"method":"POST","url":"u","headers":[],"body":"1: 5\n","body_format":"protobuf","from":7}"#)
        #expect(d.bodyNote == note && !d.isBodyFixed)
        #expect(try written(d).contains(#""body_format":"protobuf""#))
        let a: AnswerDraft = try read(#"{"status":200,"headers":[],"body":"1: 5\n","body_format":"protobuf"}"#)
        #expect(a.bodyNote == note && !a.isBodyFixed)
        #expect(try written(a).contains(#""body_format":"protobuf""#))
        // Of an older helper, and of a newer one.
        let plain: RequestDraft = try read(#"{"method":"GET","url":"u","headers":[],"body":"","from":7}"#)
        #expect(plain.bodyFormat == nil && plain.bodyNote == nil)
        #expect(try !written(plain).contains("body_format"))
        let plainAnswer: AnswerDraft = try read(#"{"status":200,"headers":[],"body":""}"#)
        #expect(try plainAnswer.bodyNote == nil && !written(plainAnswer).contains("body_format"))
        let new: AnswerDraft = try read(#"{"status":200,"headers":[],"body":"","body_format":"new"}"#)
        #expect(try new.bodyNote == nil && written(new).contains(#""body_format":"new""#))
        let fixed: AnswerDraft = try read(#"{"status":200,"headers":[],"body":"","body_state":"fixed"}"#)
        #expect(fixed.bodyNote != nil && fixed.bodyNote != note)
    }

    @Test @MainActor func pausedRequests() async throws {
        let demo = DemoHelper(), s = LiveTrafficState()
        #expect(LiveTrafficState.sites(" a.example, *.b.example;\n c.example ") == ["a.example", "*.b.example", "c.example"])
        _ = await s.keepContent(true, demo)
        #expect(await s.hold(["example.com"], .requests, demo) == nil && s.holding == ["example.com"])
        await s.read(demo)
        let e = try #require(s.live.events.last)
        #expect(e.isWaiting && e.outcome == "Paused" && s.waiting == 1)
        var d = try await demo.requestDraft(e.id)
        #expect(d.from == e.id && d.headers.count == 2 && d.bodyNote == nil)
        d.headerText = "a: 1\n\nb: 2\n"
        #expect(d.headers == ["a: 1", "b: 2"])
        d.bodyState = "fixed"
        #expect(d.isBodyFixed && d.bodyNote != nil)
        _ = try await demo.letGo(e.id, HeldAnswer(draft: d))
        await s.read(demo)
        #expect(s.waiting == 0 && s.live.events.last?.detail.contains("changed by you") == true)
        await #expect(throws: (any Error).self) { try await demo.letGo(e.id, .stop) }
        // What is sent: nothing that was not chosen.
        #expect(String(decoding: try JSONEncoder().encode(HeldAnswer.go), as: UTF8.self) == "{}")
        try await demo.sendAgain(try await demo.requestDraft(1))
        await s.read(demo)
        #expect(s.live.events.last?.again == true && s.live.events.last?.detail.contains("sent by you") == true)
        #expect(try await demo.curl(1).text.hasPrefix("curl "))
        #expect(try await !demo.har([], logins: false).isEmpty)
        // Asked for in parts, it is one file.
        let whole = try joinedHAR([Data(#"{"log":{"version":"1.2","entries":[{"a":1},{"a":2}]}}"#.utf8), Data(#"{"log":{"version":"1.2","entries":[{"a":3}]}}"#.utf8)])
        #expect(String(decoding: whole, as: UTF8.self) == #"{"log":{"entries":[{"a":1},{"a":2},{"a":3}],"version":"1.2"}}"#)
        // Only the pause changed, elsewhere: it shows.
        let other = LiveTrafficState()
        _ = await other.hold([], .requests, demo)
        await s.read(demo)
        #expect(s.holding.isEmpty)
        _ = await s.hold(["example.com"], .requests, demo)
        // Refused: the choice is undone.
        #expect(await s.hold([], .requests, Older()) != nil && s.holding == ["example.com"])
        #expect(await s.hold([], .requests, demo) == nil && s.holding.isEmpty)
        _ = await s.hold(["*"], .requests, demo)
        _ = await s.keepContent(false, demo)
        #expect(s.holding.isEmpty)
    }

    @Test @MainActor func state() async {
        let demo = DemoHelper(), s = InterceptionState()
        await s.read(demo, here: false)
        #expect(s.status?.list.count == 1 && s.authority != nil && s.trusted == nil && s.problem == nil)
        let was = s.authority?.info.fingerprint
        #expect(await s.askAgain(demo) == nil && s.status?.list.isEmpty == true)
        #expect(await s.renew(demo) == nil && s.authority?.info.fingerprint != was && s.status?.ca == s.authority?.info)
        await s.read(demo, here: true)
        #expect(s.trusted == false)
        await s.read(Older(), here: false)
        #expect(s.problem?.contains("older") == true && s.status != nil)
        #expect(await s.askAgain(Older()) != nil)
    }

    /// A helper from before interception.
    private struct Older: HelperAPI {
        func status() async throws -> HelperStatus { throw HelperError.refused("") }
        func config() async throws -> ClientConfig { ClientConfig() }
        func setConfig(_ config: ClientConfig) async throws -> HelperStatus { try await status() }
        func records() async throws -> [FlowRecord] { [] }
        func test(appPath: String, name: String, address: String) async throws -> Verdict { throw HelperError.refused("") }
        func checkHome() async throws -> HelperStatus { try await status() }
        func importSnakey(invite: String, deviceName: String) async throws -> SnakeyImport { throw HelperError.refused("") }
        func interceptionCall(_ method: String, _ path: String, body: Data?) async throws -> Data {
            throw HelperError.refused(tr("The helper answered \(404)."))
        }
    }

    @Test @MainActor func liveState() async throws {
        let demo = DemoHelper()
        let s = LiveTrafficState()
        await s.read(demo)
        #expect(s.live.events.count == 5 && s.problem == nil && !s.isOn)
        #expect(await s.keepContent(true, demo) == nil)
        #expect(s.isOn && s.live.content)
        #expect(await s.clear(demo) == nil)
        await s.read(demo)
        #expect(s.live.events.isEmpty && s.live.seq == 5 && s.isOn)
        // One without interception.
        let old = LiveTrafficState()
        await old.read(Older())
        #expect(old.problem?.contains("older") == true)
        #expect(await old.keepContent(true, Older()) != nil)
        #expect(!old.isOn)
    }

    /// Requests are rows of the Activity list, tied to their connection.
    @Test func requestsInActivity() async throws {
        let demo = DemoHelper()
        _ = try await demo.keepContent(true)
        let rows = ActivityRow.rows(for: try await demo.records())
        var all = try await demo.liveTraffic(after: 0).events
        let on = try #require(rows.first { $0.record.conn == 1 })
        #expect(ActivityItem.requests(on: on.record, in: all).map(\.id) == [1, 2, 4, 8] && ActivityItem.requests(on: rows[0].record, in: all).isEmpty)
        #expect(ActivityItem.row(of: all[0], in: rows) == on && ActivityItem.row(of: all[2], in: rows) == nil)
        // Newest first; one from before every connection comes last.
        for i in all.indices { all[i].time = rows[0].record.time.addingTimeInterval(i == 0 ? -5 : 5) }
        let ids = ActivityItem.list(rows, all).map(\.id)
        #expect(ids == ["request|8", "request|4", "request|3", "request|2"] + rows.map(\.id) + ["request|1"])
        #expect(ActivityItem.found(all[1], "logo") && ActivityItem.found(all[2], "blocked") && !ActivityItem.found(all[0], "logo"))
    }

    @Test func ruleApps() {
        var r = ContentRule(pattern: "x")
        #expect(r.setApps("app:name:curl\n# note\n\napp:/Applications/Safari.app") == nil)
        #expect(r.apps == ["name:curl", "/Applications/Safari.app"])
        #expect(r.appsText == "app:name:curl\napp:/Applications/Safari.app")
        #expect(r.setApps("!app:name:curl") != nil && r.apps.count == 2)
        #expect(r.setApps("") == nil && r.apps.isEmpty)
    }

    /// An enum would refuse the whole configuration.
    @Test func wordsOfANewerHelperStay() throws {
        let text = #"{"id":1,"name":"P","enabled":true,"action":"direct","content":[{"direction":"both","where":"trailers","pattern":"x","action":"delay"}]}"#
        let p = try JSONDecoder().decode(Policy.self, from: Data(text.utf8))
        let r = try #require(p.content.first)
        #expect(r.tidied.place.rawValue == "trailers" && r.places.last == r.place && r.detail == "delay · both · trailers")
        let back = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(r)) as? [String: Any])
        #expect(back["direction"] as? String == "both" && back["where"] as? String == "trailers" && back["action"] as? String == "delay")
        #expect(ContentRule(direction: .download, place: .url).places == [.headers, .body])
    }

    @Test func whatComesFromOutsideIsEscaped() throws {
        let text = #"{"id":1,"time":"2026-12-24T10:00:00Z","app":{},"host":"a.example","method":"GET","path":"/\u202ea","sent":0,"received":0,"ms":0,"done":true}"#
        let e = try GoTime.decoder().decode(Exchange.self, from: Data(text.utf8))
        #expect(e.place == "a.example/\\u{202e}a" && e.address == "https://a.example/\\u{202e}a")
        let plain = text.replacingOccurrences(of: #""host""#, with: #""scheme":"http","host""#)
        #expect(try GoTime.decoder().decode(Exchange.self, from: Data(plain.utf8)).address.hasPrefix("http://a.example/"))
        let said = try GoTime.decoder().decode(SocketMessage.self, from: Data(#"{"n":9,"time":"2026-12-24T10:00:00Z","kind":"close","size":4,"text":"\u202eb","code":1000}"#.utf8))
        #expect(said.line == "Closed the connection · 1000 · \\u{202e}b" && !said.opens)
    }

    @Test func fakeLines() {
        let text = "a.example\n fake:b.example;body:x \nFAKE[status=404]:c.example\n!fake.example\nfake.example\n\n"
        let all = FakeLines.all(in: text)
        #expect(all.map(\.id) == [1, 2] && all[0].line == "fake:b.example;body:x")
        #expect(FakeLines.putting("new", for: all[1], in: text).components(separatedBy: "\n")[2] == "new")
        // The lines moved while the form was open, or the line is gone.
        #expect(FakeLines.putting("new", for: all[1], in: "FAKE[status=404]:c.example\nz.example") == "new\nz.example")
        #expect(FakeLines.putting("new", for: all[0], in: "z.example\n\n") == "z.example\nnew")
        #expect(FakeLines.putting("new", for: nil, in: "") == "new")
    }

    @Test func fakeForm() throws {
        let json = #"{"fake":{"site":"a.example/x","methods":["GET"],"params":["id=1","x"],"req_headers":["X-A: 1"],"text":"t","part":"url","status":302,"headers":[{"name":"Location","value":"https://b.example/"}],"body":"a\nb","vars":true,"delay_ms":1500,"apps":["name:curl"],"comment":"why"}}"#
        let fake = try #require(JSONDecoder().decode(FakeLine.self, from: Data(json.utf8)).fake)
        var form = FakeDraft(fake)
        #expect(form.delay == "1.5" && form.headers == "Location: https://b.example/" && form.apps == "app:name:curl")
        #expect(form.read() == (fake, nil))
        #expect(form.params == "id=1\nx" && form.reqHeaders == "X-A: 1")
        form.params = " q=a b \n\n"
        form.methods = "get,  post"
        form.fake.text = ""
        form.delay = "0,25"
        let read = form.read().fake
        #expect(read.methods == ["GET", "POST"] && read.part == nil && read.params == ["q=a b"] && read.delayMS == 250)
        for bad in ["", "0", "x"] {
            form.status = bad
            #expect(form.read().problem != nil)
        }
        form.status = "200"
        for bad in ["61", "-1", "x", "nan"] {
            form.delay = bad
            #expect(form.read().problem != nil)
        }
        form.delay = ""
        form.headers = "no colon"
        #expect(form.read().problem != nil)
        #expect(try JSONDecoder().decode(FakeResponse.self, from: Data(#"{"site":"a","status":200,"headers":null}"#.utf8)).headers.isEmpty)
    }

    /// The Policies page names the policies whose rules wait for a yes.
    @Test func waitingForYes() {
        var c = ClientConfig()
        var p = Policy(id: 1, name: "Sites")
        p.mitm = ["a.example"]
        p.mitmHeld = true
        var q = Policy(id: 2, name: "Rules")
        q.content = [ContentRule(pattern: "x")]
        q.mitmHeld = true
        var only = p, used = p
        (only.name, only.mitm) = ("Only a note", ["# why"])
        (used.name, used.mitmHeld) = ("Used", nil)
        c.policies = [p, q, only, used]
        #expect(c.waitingForYes == ["Sites", "Rules"])
    }
}

@Suite struct RuleMakingTests {
    @Test func aRuleIsMadeAndTried() async throws {
        let demo = DemoHelper()
        var form = RuleForm()
        #expect(try await demo.makeRule(1, form).line == "drop:news.example/api/front")
        form.kind = .change
        #expect(try await demo.makeRule(1, form).error != nil)
        (form.whole, form.method, form.find, form.to) = (true, "GET", "ads", "no ads")
        let line = try #require(try await demo.makeRule(1, form).line)
        #expect(line == #"replace[in=download;method=GET]:news.example;text:ads;to:"no ads""#)
        var p = Policy(id: 1, name: "A")
        p.mitm = ["news.example"]
        p.add(rule: [line], isFake: false)
        let t = try await demo.tryRules(on: 1, lines: p.mitm, content: [ContentRule(pattern: "x")])
        #expect(t.lines.map(\.state) == ["opens", "matched"] && t.content.count == 1 && t.changes.first?.title == "Answer Body")
        #expect(t.outcome == "This would change:" && t.notes.isEmpty)
        #expect(try await demo.tryRules(on: 1, lines: ["drop:news.example"], content: []).outcome == "The request would be blocked.")
        _ = try await demo.keepContent(true)
        #expect(try await demo.exchange(1).parsed?.changes.first?.lines.contains { $0.kind == "new" } == true)
    }

    /// The names of the helper (sitelist.Make).
    @Test func theFormAsTheHelperReadsIt() throws {
        var f = RuleForm()
        (f.kind, f.what, f.direction) = (.change, .field, .upload)
        let said = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(f)) as? [String: Any])
        #expect(said["do"] as? String == "change" && said["what"] as? String == "field" && said["in"] as? String == "upload" && said["whole"] as? Bool == false)
    }

    /// The first fake: line that fits answers; and waiting rules go on waiting.
    @Test func whereALineGoes() {
        var p = Policy(id: 1, name: "A")
        (p.mitm, p.mitmHeld) = (["example.com", "fake:example.com/a;body:1"], true)
        p.add(rule: ["fake[status=404]:example.com/a/b"], isFake: true)
        p.add(rule: ["drop:example.com"], isFake: false)
        #expect(p.mitm == ["fake[status=404]:example.com/a/b", "example.com", "fake:example.com/a;body:1", "drop:example.com"] && p.mitmHeld == true)
    }

    @Test func whatATrialSays() throws {
        let t = try JSONDecoder().decode(RuleTrial.self, from: Data(#"{"lines":[{"state":"untried"},{"state":"wrong","error":"x"},{"state":"new word"}],"opened":true,"no_answer":true,"request":"cut","long":true}"#.utf8))
        #expect(t.outcome == "Nothing would change." && t.notes.count == 4 && t.lines[1].words == "x" && t.lines[2].counts)
        #expect(try JSONDecoder().decode(RuleTrial.self, from: Data(#"{"lines":[],"opened":false}"#.utf8)).outcome.hasPrefix("Snake would not open"))
    }
}
