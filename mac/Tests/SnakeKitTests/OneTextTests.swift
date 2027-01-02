import Foundation
import Testing

@testable import SnakeKit

// Version 2.1 of the rules, where a policy has one text.
@Suite struct OneTextTests {
    private let one = ["@rules 2.1", "a.example", "", "@place mitm {", "  bank.example", "  !www.bank.example", "}", "!b.example"]

    private func list(_ lines: [String]) -> RuleList {
        var l = RuleList(name: "L")
        l.domains = lines
        return l
    }

    private func config(_ edit: (inout Policy) -> Void) -> ClientConfig {
        var c = ClientConfig(), p = Policy(id: 1, name: "One")
        edit(&p)
        c.policies = [p]
        return c
    }

    @Test(arguments: [("@rules 2", false), ("@rules 2 # mine\n", true), ("@rules 2.1\na.example", true), ("  @rules\t2  \n", false), ("@rules 3", true),
                      ("# a\n@rules 2.1", false), ("a.example", false), ("", false), ("\u{feff}\n@rules 2.1", true)])
    func newer(_ text: String, _ isNewer: Bool) {
        #expect(Hiss.isNewer(text: text) == (isNewer && Hiss.isHiss(text: text)))
    }

    @Test func findsTheMITMRules() {
        #expect(Hiss.placesMITM(one) && Hiss.placesMITM(["@rules 2.1", "@place mitm", "a.example"]))
        #expect(!Hiss.placesMITM(["@rules 2", "@place mitm {", "}"]) && !Hiss.placesMITM(["@rules 2.1", "# @place mitm"]))
        // However they are written.
        for odd in [["@place mitm { b.example }"], ["@place mitm {", "b.example }"], ["@place mitm {# note", "b.example", "}"], ["/[/{]x/", "@place mitm {", "b.example", "}"]] {
            #expect(Hiss.placesMITM(["@rules 2.1"] + odd) && Hiss.withoutMITM(["@rules 2.1"] + odd) == nil, "\(odd)")
        }
        #expect(Hiss.withoutMITM(one) == ["@rules 2.1", "a.example", "", "!b.example"])
        #expect(Hiss.onlyMITM(one) == ["bank.example", "!www.bank.example"])
        #expect(Hiss.count(one) == 4)
        // Not certain: the whole text is then taken as it is.
        for odd in [["@place mitm {", "a.example"], ["}", "@place mitm {", "}"], ["@place mitm {", "\"}\"", "}"], ["@place mitm", "a.example"], ["@place mitm {", "@place mitm {", "}", "}"]] {
            #expect(Hiss.withoutMITM(["@rules 2.1"] + odd) == nil, "\(odd)")
        }
        // A block of something else, in it and beside it.
        #expect(Hiss.withoutMITM(["@rules 2.1", "sequence {", "a.example", "}", "@place mitm {", "sequence {", "b.example", "}", "}"]) == ["@rules 2.1", "sequence {", "a.example", "}"])
    }

    @Test func newMITMRuleGoesInTheBlock() {
        var p = config { $0.domains = one }.policies[0]
        p.add(rule: ["new.example -> drop"], isFake: false)
        #expect(p.domains == Array(one[..<6]) + ["  new.example -> drop"] + one[6...] && p.mitm.isEmpty)
        #expect(p.hasInTab("new.example -> drop"))
        p.domains = ["@rules 2.1", "a.example"]
        p.add(rule: ["x.example"], isFake: false)
        #expect(p.domains == ["@rules 2.1", "a.example", "@place mitm {", "  x.example", "}"])
        p.domains = ["@rules 2.1", "@place mitm", "a.example"]
        p.add(rule: ["x.example"], isFake: false)
        #expect(p.domains == ["@rules 2.1", "@place mitm", "a.example", "x.example"])
    }

    @Test func pastedTextBecomesABlock() {
        let text = "@rules 2.1\na.example\n", end = NSRange(location: (text as NSString).length, length: 0)
        let new = "@rules 2.1\n@place mitm\n\nbank.example\n"
        #expect(Hiss.pasted(new, into: text, at: end) == "@place mitm {\n  bank.example\n}")
        // In the middle of a line, and before another.
        #expect(Hiss.pasted(new, into: text, at: NSRange(location: 15, length: 0)) == "\n@place mitm {\n  bank.example\n}\n")
        #expect(Hiss.pasted(new, into: "@rules 2\na.example\n", at: NSRange(location: 9, length: 0)) == nil)
        #expect(Hiss.pasted(new, into: text, at: NSRange(location: 0, length: end.location)) == nil)
        #expect(Hiss.pasted("bank.example", into: text, at: end) == nil)
        #expect(Hiss.pasted("@place mitm {\na.example\n}", into: text, at: end) == nil)
        let inside = "@rules 2.1\n@place mitm {\n"
        #expect(Hiss.pasted(new, into: inside, at: NSRange(location: (inside as NSString).length, length: 0)) == nil)
    }

    @Test func shownAsOneIsSavedOnlyWhenChanged() throws {
        let up = RuleUpgrade(text: one.joined(separator: "\n"))
        let shown = try #require(ShownAsOne(rules: "@rules 2\na.example", sites: "@rules 2\nbank.example", up))
        #expect(shown.saved(up.text, "") == ("@rules 2\na.example", "@rules 2\nbank.example"))
        #expect(shown.saved(up.text + "\n", "") == (up.text + "\n", ""))
        #expect(ShownAsOne(rules: "", sites: "", RuleUpgrade(text: up.text, lost: 1)) == nil && ShownAsOne(rules: "", sites: "", RuleUpgrade(text: "@rules 2")) == nil)
        let got = try JSONDecoder().decode(RuleUpgrade.self, from: Data(#"{"text":"@rules 2.1","notes":null,"lost":0}"#.utf8))
        #expect(got == RuleUpgrade(text: "@rules 2.1"))
    }

    @Test func hasNoMITMTab() {
        var p = config { ($0.domains, $0.mitm) = (one, []) }.policies[0]
        #expect(p.sitesText.isEmpty && p.placesMITM)
        #expect(ClientConfig().hissComplaint(about: p) == nil)
        p.mitm = ["@rules 2", "x.example"]
        #expect(ClientConfig().hissComplaint(about: p) != nil)
    }

    @Test func waitsWithItsRulesInTheText() {
        var c = config { ($0.domains, $0.mitmHeld) = (one, true) }
        #expect(c.waitingForYes == ["One"])
        // The end of an edit is no yes.
        c.policies[0].setSites("", here: "")
        #expect(c.policies[0].mitmHeld == true)
        c.policies[0].domains = ["@rules 2.1", "a.example"]
        c.policies[0].setSites("", here: "")
        #expect(c.policies[0].mitmHeld == nil)
    }

    @Test func listWithMITMRulesAsksEachPolicy() {
        var c = config { ($0.domains, $0.lists) = (["@rules 2.1", "a.example"], ["L"]) }
        c.ruleLists = [list(one)]
        let p = c.policies[0]
        #expect(c.placesMITM(p) && c.newMITM(of: p, since: nil) == ["L"] && c.newMITM(of: p, since: p).isEmpty)
        var held = p
        held.mitmHeld = true
        #expect(c.newMITM(of: held, since: nil).isEmpty)
        // A list that gets its first ones.
        c.ruleLists[0].domains = ["@rules 2.1", "a.example"]
        #expect(!c.placesMITM(p))
        #expect(c.saveList(list(one), replacing: "L") == nil && c.policies[0].mitmHeld == true && c.asksAboutHolds)
        // The same with a new name.
        var d = c
        d.policies[0].useMITM()
        d.ruleLists[0].domains = ["@rules 2.1", "a.example"]
        var new = list(one)
        new.name = "M"
        #expect(d.saveList(new, replacing: "L") == nil && d.policies[0].lists == ["M"] && d.policies[0].mitmHeld == true)
        // The person's own change of them later.
        c.policies[0].useMITM()
        #expect(c.saveList(list(one + ["c.example"]), replacing: "L") == nil && c.policies[0].mitmHeld == nil)
    }

    @Test func syncAsksAgainWhenTheyChange() {
        let was = config { ($0.domains, $0.mitmHeld) = (one, nil) }, old = was.policies[0]
        #expect(!was.needsYes(old, after: old, in: was))
        let now = config { $0.domains = one + ["c.example"] }
        #expect(now.needsYes(now.policies[0], after: old, in: was) && now.needsYes(now.policies[0], after: nil, in: was))
    }

    @Test func keepsWhatTheHelperSaysOfThem() throws {
        let json = #"{"id":1,"name":"One","enabled":true,"action":"tunnel","mitm_held":true,"mitm_agreed":{"lines":[],"content":[],"auto":false,"texts":["@rules 2.1\n@place mitm\na.example"],"mark":"m","unused":true}}"#
        let p = try JSONDecoder().decode(Policy.self, from: Data(json.utf8)), a = try #require(p.mitmAgreed)
        #expect(a.texts.count == 1 && a.mark == "m" && a.unused && !a.isEmpty && a.shown(5).0 == ["a.example"])
        let again = try JSONDecoder().decode(Policy.self, from: JSONEncoder().encode(p))
        #expect(again == p)
    }

    @Test func syncFormat() throws {
        func needed(_ part: String) throws -> Int {
            try SyncDoc.read(Data(#"{"format":9,"id":"d","count":1,"profiles":[],"folders":[],"exits":[],"global":{},"tunnels":{},"routers":{},"mitm_lists":[],\#(part)}"#.utf8)).formatNeeded
        }
        #expect(SyncDoc.format == 12)
        #expect(try needed(#""lists":[],"policies":[{"uid":"u","name":"P","domains":["@rules 2","a.example"]}]"#) == 9)
        #expect(try needed(#""lists":[],"policies":[{"uid":"u","name":"P","domains":["@rules 2.1","a.example"]}]"#) == 11)
        #expect(try needed(#""policies":[],"lists":[{"name":"L","domains":["","@rules 2.1","a.example"]}]"#) == 11)
        // From 2.2 on the text names rule lists and apps.
        #expect(try needed(#""lists":[],"policies":[{"uid":"u","name":"P","domains":["@rules 2.2","a.example"]}]"#) == 12)
        #expect(try needed(#""policies":[{"uid":"u","name":"P","domains":["@rules 2.1","a.example"]}],"lists":[{"name":"L","domains":["@rules 2.2","a.example"]}]"#) == 12)
    }

    @Test func syncSaysThatNobodyIsThere() {
        var c = ClientConfig()
        #expect(c.saveTarget == "/v1/config")
        c.synced = true
        #expect(c.saveTarget == "/v1/config?synced=1" && c.same(as: ClientConfig()))
        c.revision = "a b"
        #expect(c.saveTarget == "/v1/config?revision=a%20b&synced=1")
    }

    @Test func useOfASiteReadsOnlyItsOwnPart() {
        let c = config { $0.domains = one }
        #expect(c.policies[0].mitm.isEmpty && Hiss.withoutMITM(c.policies[0].domains)?.contains("  bank.example") == false)
    }

    /// A list's new rules came while the policy was open in its editor.
    @Test func editorKeepsWhatWaitsSince() {
        var opened = config { ($0.domains, $0.lists) = (["@rules 2.1", "a.example"], ["L"]) }
        opened.ruleLists = [list(["@rules 2.1", "b.example"])]
        var now = opened, p = opened.policies[0]
        #expect(now.refreshList(list(["@rules 2.1", "b.example"]), with: RuleListImport(list: list(one))) == .changed)
        #expect(now.policies[0].mitmHeld == true)
        now.keepHold(&p, since: opened)
        #expect(p.mitmHeld == true)
        // The person's yes to what they saw, and to something older.
        p.useMITM()
        now.keepHold(&p, since: now)
        #expect(p.mitmHeld == nil)
        var before = now
        before.ruleLists[0].domains.append("old.example")
        now.keepHold(&p, since: before)
        #expect(p.mitmHeld == true)
    }

    /// "*" in the policy's own rules stands for the list's sites too.
    @Test func newSitesOfAListWait() {
        var c = config { ($0.domains, $0.lists) = (["@rules 2.1", "a.example", "@place mitm {", "  *", "}"], ["L"]) }
        c.ruleLists = [list(["b.example"])]
        var d = c
        d.policies[0].domains = ["@rules 2.1", "a.example"]
        for (i, c) in [c, d].enumerated() {
            var c = c
            #expect(c.refreshList(list(["b.example"]), with: RuleListImport(list: list(["b.example", "bank.example"]))) == .changed)
            #expect(c.policies[0].mitmHeld == (i == 0 ? true : nil))
        }
    }

    @Test func copiesFromARouterWait() {
        var c = ClientConfig()
        c.addCopies(config { $0.domains = one }.policies + config { $0.domains = ["@rules 2.1", "a.example"] }.policies)
        #expect(c.policies.map(\.mitmHeld) == [true, nil])
    }
}
