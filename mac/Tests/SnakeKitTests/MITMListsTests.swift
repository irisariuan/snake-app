import Foundation
import Testing

@testable import SnakeKit

@Suite struct MITMLists {
    private func followed() -> MITMList {
        var l = MITMList(name: "Ads", lines: ["# by x", "ads.example", "!bank.example"])
        l.source = "https://lists.example/ads"
        return l
    }

    private func config() -> ClientConfig {
        var c = ClientConfig()
        c.policies = [Policy(id: 1, name: "One"), Policy(id: 2, name: "Two")]
        c.policies[0].mitm = ["own.example"]
        c.policies[0].mitmLists = ["Ads"]
        c.mitmLists = [followed(), MITMList(name: "Mine", lines: ["mine.example"])]
        return c
    }

    @Test func readsTheHelpersAnswer() throws {
        let json = #"{"list":{"name":"X","source":"https://other.example/","lines":["x.example"]},"mark":"m","left_out":[{"line":2,"text":"?","error":"not a rule"}],"left_out_count":1}"#
        let got = try JSONDecoder().decode(MITMListImport.self, from: Data(json.utf8))
        // The address is the one that was typed.
        let draft = MITMListDraft(got, name: "file", source: "https://a.example/x")
        #expect(draft.list.name == "X" && draft.list.source == "https://a.example/x" && draft.list.lines == ["x.example"])
        #expect(draft.note == "1 line is no rule and was left out.\nLine 2: not a rule")
    }

    /// Always sent, also when there are none: a helper keeps what an app
    /// leaves out.
    @Test func isAlwaysSent() throws {
        var c = ClientConfig()
        c.policies = [Policy(id: 1, name: "One")]
        let text = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        #expect(text.components(separatedBy: #""mitm_lists":[]"#).count == 3)
        let back = try JSONDecoder().decode(ClientConfig.self, from: JSONEncoder().encode(config()))
        #expect(back == config())
    }

    @Test func offers() {
        var l = followed()
        let new = MITMUpdate(lines: ["ads.example", "shop.example"], mark: "2")
        let first = l.offer(new)
        #expect(first && l.waiting == new && l.lines.count == 3)
        #expect(l.changes.added == ["shop.example"] && l.changes.removed == ["# by x", "!bank.example"] && l.changes.opened == 1 && !l.changes.reordered)
        #expect(MITMChanges(from: ["a", "b"], to: ["b", "c", "a"]).reordered && MITMChanges(from: ["a"], to: ["a", "a"]).reordered)
        // Turned down: not again, until the address has something else.
        l.answer(false)
        #expect(l.waiting == nil && l.skipped == "2" && l.lines.count == 3)
        let again = l.offer(new)
        #expect(!again && l.waiting == nil)
        let other = l.offer(MITMUpdate(lines: ["z.example"], mark: "3"))
        #expect(other)
        // The address went back to what is in use.
        let same = l.offer(MITMUpdate(lines: followed().lines, mark: "1"))
        #expect(!same && l == followed())
        l.offer(new)
        l.answer(true)
        #expect(l.lines == new.lines && l.waiting == nil && l.skipped == nil)
    }

    @Test func answersOnlyWhatWasShown() {
        var c = config()
        let read = MITMListImport(list: MITMList(name: "Other Name", lines: ["new.example"]), mark: "2")
        let r1 = c.offerMITMList("Ads", from: "https://lists.example/ads", read)
        #expect(r1 == .changed && c.updatesWaiting == ["Ads"] && c.mitmLists[0].lines == followed().lines)
        let r2 = c.offerMITMList("Ads", from: "https://lists.example/ads", read)
        #expect(r2 == .same && c.updatesWaiting == ["Ads"])
        let r3 = c.offerMITMList("Ads", from: "https://else.example/", read)
        #expect(r3 == .otherList)
        let was = c
        let old = c.answerMITMList("Ads", mark: "1", yes: true)
        #expect(!old && c == was)
        let now = c.answerMITMList("Ads", mark: "2", yes: true)
        #expect(now && c.mitmLists[0].lines == ["new.example"] && c.mitmLists[0].name == "Ads")
    }

    /// As config.LinesMark in the core.
    @Test func marks() {
        #expect(MITMUpdate.mark(of: ["a.example", "!b.example"]) == "10e1e55d085d15d40a0445ebad9d3181")
    }

    @Test func acceptsNewVersions() {
        var c = config()
        c.intercepts.acceptsIncoming = true
        let read = MITMListImport(list: MITMList(name: "Ads", lines: ["new.example"]), mark: "2")
        let r1 = c.offerMITMList("Ads", from: "https://lists.example/ads", read)
        #expect(r1 == .changed && c.updatesWaiting.isEmpty && c.mitmLists[0].lines == ["new.example"])
        let r2 = c.offerMITMList("Ads", from: "https://lists.example/ads", read)
        #expect(r2 == .same)
        // Not one that was turned down, nor while one waits from before.
        c.mitmLists[0].skipped = "3"
        let r3 = c.offerMITMList("Ads", from: "https://lists.example/ads", MITMListImport(list: MITMList(name: "Ads", lines: ["no.example"]), mark: "3"))
        #expect(r3 == .same && c.mitmLists[0].lines == ["new.example"])
        c.mitmLists[0].offer(MITMUpdate(lines: ["waits.example"], mark: "4"))
        let r4 = c.offerMITMList("Ads", from: "https://lists.example/ads", MITMListImport(list: MITMList(name: "Ads", lines: ["later.example"]), mark: "5"))
        #expect(r4 == .changed && c.mitmLists[0].waiting?.mark == "5" && c.mitmLists[0].lines == ["new.example"])
        // Nor what was turned down once it comes back.
        (c.mitmLists[0].waiting, c.mitmLists[0].skipped) = (nil, "6")
        _ = c.offerMITMList("Ads", from: "https://lists.example/ads", read)
        let r5 = c.offerMITMList("Ads", from: "https://lists.example/ads", MITMListImport(list: MITMList(name: "Ads", lines: ["no.example"]), mark: "6"))
        #expect(r5 == .same && c.mitmLists[0].lines == ["new.example"])
    }

    @Test func savesAndRemoves() {
        var c = config()
        let used = c.removeMITMList("Ads")
        #expect(!used && c == config())
        c.mitmLists[0].offer(MITMUpdate(lines: ["new.example"], mark: "2"))
        // A new name, the policies follow, and what waits goes on waiting.
        var l = c.mitmLists[0]
        l.name = " Pages "
        let e1 = c.saveMITMList(l, replacing: "Ads")
        #expect(e1 == nil && c.policies[0].mitmLists == ["Pages"] && c.mitmLists[0].waiting?.mark == "2")
        // The person typed just what waits.
        l = c.mitmLists[0]
        l.lines = ["new.example"]
        var typed = c
        let e2 = typed.saveMITMList(l, replacing: "Pages")
        #expect(e2 == nil && typed.mitmLists[0].waiting == nil)
        // Another address: what the earlier one had is no word about it.
        l = c.mitmLists[0]
        l.source = "https://b.example/"
        let e3 = c.saveMITMList(l, replacing: "Pages")
        #expect(e3 == nil && c.mitmLists[0].waiting == nil)
        l.source = "http://b.example/"
        let e4 = c.saveMITMList(l, replacing: "Pages")
        let e5 = c.saveMITMList(MITMList(name: "Mine"), replacing: "Pages")
        let e6 = c.saveMITMList(MITMList(name: " "), replacing: nil)
        #expect(e4 != nil && e5 != nil && e6 != nil)
        let gone = c.removeMITMList("Mine")
        #expect(gone && c.mitmLists.map(\.name) == ["Pages"])
    }

    @Test func policiesWait() {
        var c = config()
        #expect(c.withListLines(c.policies[0]).mitm == ["own.example"] + followed().lines)
        c.policies[1].mitmHeld = true
        c.policies[1].use(true, mitmList: "Mine")
        #expect(c.policies[1].mitmHeld == true && c.waitingForYes == ["Two"])
        c.policies[1].use(false, mitmList: "Mine")
        #expect(c.policies[1].mitmHeld == nil && !c.policies[1].hasMITM)
        // The person's own, also of a policy a router gives.
        #expect(c.routersPart(of: 1).policies[0].mitmLists.isEmpty)
        #expect({ var p = c.policies[0]; p.mitmLists = []; return p.sameOnRouter(as: c.policies[0]) }())
    }

    @Test func looksOnceADay() {
        var t = MITMListTimes()
        let now = Date(timeIntervalSince1970: 1_800_000_000), lists = config().mitmLists
        #expect(t.due(lists, now: now) == [lists[0]])
        t.looked(lists[0], answered: true, now: now)
        #expect(t.due(lists, now: now.addingTimeInterval(23 * 3600)).isEmpty && t.due(lists, now: now.addingTimeInterval(25 * 3600)).count == 1)
        // The clock was wrong.
        #expect(t.due(lists, now: now.addingTimeInterval(-3600)).count == 1)
        // Not reached: sooner, but each time later, and never after a day.
        t.looked(lists[0], answered: false, now: now)
        #expect(t.due(lists, now: now.addingTimeInterval(1800)).isEmpty && t.due(lists, now: now.addingTimeInterval(3700)).count == 1)
        t.looked(lists[0], answered: false, now: now)
        #expect(t.due(lists, now: now.addingTimeInterval(3700)).isEmpty && t.due(lists, now: now.addingTimeInterval(7300)).count == 1)
        for _ in 0..<70 { t.looked(lists[0], answered: false, now: now) }
        #expect(t.due(lists, now: now.addingTimeInterval(23 * 3600)).isEmpty && t.due(lists, now: now.addingTimeInterval(24 * 3600)).count == 1)
        var renamed = lists
        renamed[0].name = "Other"
        #expect(t.due(renamed, now: now.addingTimeInterval(3600)).isEmpty)
        var other = lists
        other[0].source = "https://b.example/"
        #expect(t.due(other, now: now).count == 1)
    }
}
