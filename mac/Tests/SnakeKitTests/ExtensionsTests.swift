import Foundation
import Testing

@testable import SnakeKit

@Suite struct Extensions {
    private func config() -> ClientConfig {
        var c = ClientConfig()
        c.extensions = [ExtensionCode(name: "Work", code: "a"), ExtensionCode(name: "work-2", code: "b")]
        var p = Policy(id: 1, name: "P")
        p.domains = ["a.example", "extension:work"]
        var q = Policy(id: 2, name: "Q")
        q.mitm = ["extension[onfail=block]:a.example;run:work-2"]
        c.policies = [p, q]
        return c
    }

    @Test func findsThePoliciesThatUseOne() {
        var c = config()
        #expect(c.policies(usingExtension: "Work").map(\.id) == [1])
        #expect(c.policies(usingExtension: "work-2").map(\.id) == [2])
        c.policies[0].domains = ["extension[onfail=block]:WORK;is:x", "myextension:work-2", "extension:work.b"]
        #expect(c.policies(usingExtension: "work").map(\.id) == [1])
        #expect(c.policies(usingExtension: "work-2").map(\.id) == [2])
        for r in ["extension: work", "extension : work", "extension [onfail=block] : work"] {
            c.policies[0].domains = [r]
            #expect(c.policies(usingExtension: "work").map(\.id) == [1], "\(r)")
            #expect(ClientConfig.rules([r], asking: "Work", now: "x") == [r.replacingOccurrences(of: "work", with: "x")])
        }
        c.policies[1].mitm = [#"extension:a.example;run:"work""#]
        #expect(c.policies(usingExtension: "work").map(\.id) == [1, 2])
    }

    @Test func savesOne() {
        var c = config()
        let was = c
        var d = ExtensionDraft(ExtensionCode(name: "", code: "x"))
        for bad in ["", " ", "a b", "-a", ".a", "a/b", "WORK", String(repeating: "é", count: 33)] {
            d.it.name = bad
            let why = c.saveExtension(d)
            #expect(why != nil && c.extensions == was.extensions, "\(bad)")
        }
        d.it.name = " new.one_1 "
        let ok = c.saveExtension(d)
        #expect(ok == nil && c.extensions.last == ExtensionCode(name: "new.one_1", code: "x"))
        // The name stays while a policy uses it; its letters may change size.
        d = ExtensionDraft(ExtensionCode(name: "other", code: "x"), old: "Work")
        let used = c.saveExtension(d)
        #expect(used?.contains("“P”") == true && c.extensions[0].name == "Work")
        d.it.name = "work"
        let size = c.saveExtension(d)
        #expect(size == nil && c.extensions[0] == ExtensionCode(name: "work", code: "x"))
        d.it.code = String(repeating: "é", count: ExtensionCode.most / 2 + 1)
        let long = c.saveExtension(d)
        #expect(long != nil)
        #expect(c.only(extension: "WORK").extensions.count == 1)
    }

    @Test func alwaysSendsTheCode() throws {
        // Without the field the helper keeps what it has.
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ClientConfig())) as? [String: Any]
        #expect((json?["extensions"] as? [Any])?.isEmpty == true)
        let back = try JSONDecoder().decode(ClientConfig.self, from: JSONEncoder().encode(config()))
        #expect(back.extensions == config().extensions)
    }

    @Test func namesFiles() {
        #expect(ExtensionDraft.name(ofFile: "work hours.js") == "work-hours")
        #expect(ExtensionDraft.name(ofFile: ".js") == "js")
        #expect(ExtensionDraft.name(ofFile: "ключ 1.js") == "ключ-1")
        #expect(ExtensionDraft.name(ofFile: "_a.js") == "a")
        #expect(ExtensionDraft.name(ofFile: String(repeating: "名", count: 30) + ".js").utf8.count == 63)
        #expect(Array(ExtensionDraft.name(ofFile: "cafe\u{301}.js").utf8) == Array("caf\u{e9}".utf8))
    }

    @Test func drawsLongLinesInPieces() {
        let long = String(repeating: "é", count: 2500)
        let got = ShownLine.pieces([ShownLine(number: 1, text: ""), ShownLine(kind: "+", number: 2, text: long)])
        #expect(got.map(\.number) == [1, 2, nil, nil] && got.map(\.kind) == [nil, "+", "+", "+"])
        #expect(got.map(\.text).joined() == long)
    }

    @Test func findsALine() {
        let text = "a\n\n😀b\r\nlast" as NSString
        #expect(lineRange(1, of: text) == NSRange(location: 0, length: 1))
        #expect(lineRange(2, of: text) == nil)
        #expect(lineRange(3, of: text) == NSRange(location: 3, length: 4))
        #expect(lineRange(4, of: text) == NSRange(location: 8, length: 4))
        #expect(lineRange(5, of: text) == nil && lineRange(0, of: text)?.location == 0 && lineRange(1, of: "") == nil)
    }

    @Test func wordsATrial() throws {
        func trial(_ json: String) throws -> ExtensionTrial { try GoTime.decoder().decode(ExtensionTrial.self, from: Data(json.utf8)) }
        #expect(try trial(#"{"verdict":{"yes":true},"lines":null,"log":["a"]}"#).outcome?.hasPrefix("It says yes") == true)
        #expect(try trial(#"{"verdict":{"block":true}}"#).outcome?.contains("stopped") == true)
        #expect(try trial(#"{"verdict":{"word":"fast\u202e"}}"#).outcome?.contains("\u{202e}") == false)
        #expect(try trial(#"{"verdict":{}}"#).outcome?.hasPrefix("It says no") == true)
        #expect(try trial(#"{"change":{},"lines":[{"text":"a"}]}"#).outcome == "It changes nothing.")
        #expect(try trial(#"{"change":{},"lines":[{"text":"a"},{"kind":"+","text":"b"}]}"#).outcome == "It changes this message:")
        let bad = try trial(#"{"error":{"kind":"syntax","message":"x","line":3,"column":1},"body_state":"cut"}"#)
        #expect(bad.outcome == nil && bad.error?.text == "Line 3: x" && bad.bodyNote != nil)
    }

    @Test @MainActor func allowsAtOnceAndTakesItBack() async throws {
        let demo = DemoHelper(), state = ExtensionsState()
        await state.read(demo)
        #expect(state.list.map(\.allowed) == [true, false, true] && state.list[1].before != nil)
        let shown = try await demo.shownCode("clean-up")
        #expect(shown.changed && shown.lines.filter { $0.kind != nil }.count == 1)
        // Code that is not the saved one is refused.
        let why = await state.allow("clean-up", code: "other", demo)
        #expect(why != nil && state.info("clean-up")?.allowed == false)
        let ok = await state.allow("Clean-Up", code: shown.code, demo)
        #expect(ok == nil && state.info("clean-up")?.allowed == true && state.info("clean-up")?.before == nil)
        let stopped = await state.allow("work-hours", code: nil, demo)
        #expect(stopped == nil && state.info("work-hours")?.allowed == false)
    }

    @Test @MainActor func switchesWhatItAsksFor() async throws {
        let demo = DemoHelper(), state = ExtensionsState()
        await state.read(demo)
        #expect(state.info("block-list")?.hasStorage == true && state.info("work-hours")?.hasStorage == false)
        let shown = try await demo.shownCode("block-list")
        #expect(shown.hasSwitches && shown.wishes.filter { !$0.hasSwitch }.count == 1 && shown.warning.contains("named above:"))
        var grant = ExtensionGrant()
        (grant.open, grant.told) = (["storage"], shown.knows)
        let ok = await state.allow("block-list", code: shown.code, grant: grant, demo)
        #expect(ok == nil && state.info("block-list")?.wishes.filter { $0.open == true }.map(\.door) == ["storage"])

        let all = try await demo.extensionStorage("block-list")
        #expect(all.map(\.title) == ["Its own storage", "Shared storage “seen”"] && all[0].detail == "2 values · 3 KB" && all[1].detail == "1 value · 1 KB")
        let now = try await demo.emptyExtensionStorage("block-list", area: "own")
        #expect(now[0].detail == "Nothing in it" && now[1] == all[1])
    }

    @Test @MainActor func onlyWatches() async throws {
        let demo = DemoHelper(), state = ExtensionsState()
        await state.read(demo)
        let code = try await demo.shownCode("work-hours")
        var grant = ExtensionGrant()
        grant.watch = true
        let ok = await state.allow("Work-Hours", code: code.code, grant: grant, demo)
        #expect(ok == nil && state.info("work-hours")?.allowed == true && state.info("work-hours")?.watch == true)
        let again = try await demo.shownCode("work-hours")
        #expect(again.watch == true)
        _ = await state.allow("work-hours", code: code.code, demo)
        #expect(state.info("work-hours")?.watch != true)
        #expect(ExtensionDraft.starts { _ in false }.count == 2 && ExtensionDraft.starts { _ in true }.map(\.code).last == ExtensionDraft.startTimer)
    }

    @Test func readsWhatTheHelperSays() throws {
        let i = try GoTime.decoder().decode([ExtensionInfo].self, from: Data(#"""
            [{"name":"a","allowed":true,"code":"","closed":true,"wishes":[{"door":"network a.example","kind":"network","sites":"a.example","text":"Send anything it knows to a.example only"}]},
             {"name":"b","allowed":true,"code":""}]
            """#.utf8))
        #expect(i[0].closed == true && i[0].wishes[0].open == nil && i[1].wishes.isEmpty)
        let c = try GoTime.decoder().decode(ShownCode.self, from: Data(#"{"code":"","lines":[],"wishes":[{"door":"to b","kind":"to","text":"x"}],"knows":[{"what":"contents","from":"a"}],"say":["x"],"pages":true}"#.utf8))
        #expect(c.knows == [ExtensionMark(what: "contents", from: "a")] && c.warning.contains("whose pages it changes"))
    }
}
