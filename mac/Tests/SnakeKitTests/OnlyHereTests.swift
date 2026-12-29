import Foundation
import Testing
@testable import SnakeKit

@Suite struct OnlyHereTests {
    /// What snake-core's match.Group makes of the same lines.
    @Test func groupsAsTheHelper() throws {
        struct Case: Decodable { var Lines: [String], Rules: [String] }
        let url = try #require(Bundle.module.url(forResource: "rule-lines", withExtension: "json", subdirectory: "Fixtures"))
        let all = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        #expect(all.count > 100)
        for c in all {
            #expect(RuleLines.grouped(c.Lines) == c.Rules, "\(c.Lines)")
            #expect(RuleLines.lines(c.Rules) == c.Lines)
        }
    }

    @Test func partsAPolicy() {
        var p = Policy(id: 1, name: "p")
        p.domains = ["a.example", "drop:(", "b.example", ")", "drop:(", "mine.example", ")", "mine.example"]
        p.mitm = ["mine.example", "a.example"]
        p.apps = ["App", "Mine"]
        var h = RulesHere()
        (h.domains, h.mitm, h.apps) = (["drop:(\nmine.example\n)", "mine.example", "gone.example"], ["mine.example"], ["Mine"])
        p.rulesHere = h
        let out = p.withoutHere
        #expect(out.domains == ["a.example", "drop:(", "b.example", ")"])
        #expect(out.mitm == ["a.example"] && out.apps == ["App"] && out.rulesHere == nil)
        #expect(p.here.count == 4)
        #expect(out.adding(hereOf: p).domains == p.domains)
        var new = out
        new.domains.insert("mine.example", at: 0)
        new.mitm.append("b.example")
        let joined = new.adding(hereOf: p)
        #expect(joined.domains == new.domains + ["drop:(", "mine.example", ")"])
        #expect(joined.mitm == ["mine.example", "a.example", "b.example"])
        #expect(joined.rulesHere?.domains == ["drop:(\nmine.example\n)"])
    }

    @Test func broaderElsewhere() {
        var p = Policy(id: 1, name: "p")
        p.rulesHere = RulesHere()
        (p.apps, p.domains, p.rulesHere!.domains) = (["App"], ["x.example"], ["x.example"])
        #expect(p.broaderElsewhere(in: ClientConfig()) == .allSites)
        p.domains.append("y.example")
        #expect(p.broaderElsewhere(in: ClientConfig()) == nil)
        p.rulesHere!.apps = ["App"]
        #expect(p.broaderElsewhere(in: ClientConfig()) == .allApps)
        p.domains = ["x.example"]
        #expect(p.broaderElsewhere(in: ClientConfig()) == nil) // it takes nothing there
    }

    /// What the others would catch more, by the reasons beside a missing line.
    @Test func broaderByHalfALine() {
        func broader(_ apps: [String], _ sites: [String], hereApps: [String] = [], here: [String], mitm: [String] = [], list: [String]? = nil) -> Policy.Broader? {
            var c = ClientConfig()
            var p = Policy(id: 1, name: "p"), h = RulesHere()
            (p.apps, p.domains, p.mitm) = (apps + hereApps, sites + here, mitm)
            (h.apps, h.domains) = (hereApps, here)
            p.rulesHere = h
            if let list {
                p.lists = ["L"]
                c.ruleLists = [{ var l = RuleList(name: "L"); l.domains = list; return l }()]
            }
            return p.broaderElsewhere(in: c)
        }
        // Exceptions, blocks and lines for one app do not limit an app.
        for rest in ["!a.example", "drop:a.example", "app[tag=t]:a.example", "# note", "if:router.example;then:drop:a.example"] {
            #expect(broader(["A", "[tag=t]:B"], [rest], here: ["x.example"]) == .allSites, "\(rest)")
        }
        #expect(broader(["A"], ["a.example"], here: ["x.example"]) == nil)
        #expect(broader(["A"], ["!a.example"], here: ["!x.example"]) == nil) // the whole app here too
        // Nor does a private rule that only blocks: the whole app here too.
        #expect(broader(["A"], [], here: ["if:a.example;then:drop:b.example"]) == nil)
        #expect(broader(["A"], ["if:(", "a.example", ")", "then:drop:a.example", "else:route:b.example"], here: ["x.example"]) == nil)
        #expect(broader(["A"], [], here: ["x.example"], list: ["drop:a.example"]) == .allSites)
        #expect(broader(["A"], [], here: ["x.example"], list: ["drop:a.example", "b.example"]) == nil)
        // An app that only has a name is not one that it covers.
        #expect(broader(["[tag=t;route=false]:B"], ["a.example"], hereApps: ["A"], here: []) == .allApps)
        #expect(broader(["A"], ["a.example"], hereApps: ["B"], here: []) == nil)
        #expect(broader(["A"], ["app[ Tag = T ]:a.example"], hereApps: ["[tag=t]:B"], here: []) == .tag("t"))
        #expect(broader([], [], here: ["a.example"], mitm: ["m.example"]) == .mitm)
        #expect(broader([], ["b.example"], here: ["a.example"], mitm: ["m.example"]) == nil)
    }

    /// The boxes of an editor: opened and saved, the policy is the same.
    @Test func editorBoxes() {
        var p = Policy(id: 1, name: "p"), h = RulesHere()
        (p.apps, p.excludeApps) = (["/A", "[tag=t]:/B"], ["/C"])
        p.domains = ["mine.example", "a.example", "if:(", "b.example", ");then:route", "if:c.example;then:route"]
        (p.asns, p.cidrs, p.mitm) = ([1, 2], ["192.0.2.0/24"], ["a.example", "mine.example"])
        (h.apps, h.excludeApps, h.domains, h.asns) = (["[tag=t]:/B"], ["/C"], ["mine.example", "if:(\nb.example\n);then:route"], [2])
        (h.cidrs, h.mitm) = (["192.0.2.0/24"], ["mine.example"])
        p.rulesHere = h
        for together in [false, true] {
            let box = RulesHereText(p, together: together)
            #expect(box.added(to: p.withoutHere, was: p) == p, "\(together)")
            #expect(RulesHereText.count(box.apps) + RulesHereText.count(box.rules) + RulesHereText.count(box.sites) == p.here.count)
        }
        // A new line goes last, and one that is above too is everyone's.
        var box = RulesHereText(p, together: false)
        box.rules = "a.example\n# a note\nnew.example"
        (box.apps, box.sites) = ("", " new.example ")
        let q = box.added(to: p.withoutHere, was: p)
        #expect(q.domains == ["a.example", "if:c.example;then:route", "new.example"] && q.apps == ["/A"] && q.excludeApps.isEmpty)
        #expect(q.mitm == ["new.example", "a.example"] && q.here.domains == ["new.example"] && q.here.mitm == ["new.example"] && q.here.count == 2)
        #expect(q.withoutHere == p.withoutHere.withoutHere && q.asns == [1] && q.cidrs.isEmpty)
        #expect(RulesHereText(Policy(id: 1, name: ""), together: false).added(to: p.withoutHere, was: p) == p.withoutHere)
        // It would be part of the rule above.
        #expect(!box.goesOn(from: p.withoutHere))
        for first in ["then:drop", "; else:drop"] {
            box.rules = first
            #expect(box.goesOn(from: p.withoutHere), "\(first)")
        }
    }

    /// A box stays while a line is half typed, and a policy that waits goes on
    /// waiting when only this device has a MITM line.
    @Test func editorHalfTyped() {
        var p = Policy(id: 1, name: "p"), h = RulesHere()
        #expect(RulesHereText(p, together: true).isUnused)
        (p.cidrs, p.mitm, h.cidrs, h.mitm) = (["192.0.2.0/24"], ["mine.example"], ["192.0.2.0/24"], ["mine.example"])
        (p.rulesHere, p.mitmHeld, p.domains) = (h, true, ["redirect:a.example;to:b.example"])
        var box = RulesHereText(p, together: true)
        box.rules = ""
        #expect(!box.isUnused)
        var q = p.withoutHere
        q.setSites(q.sitesText, here: box.sites)
        #expect(box.added(to: q, was: p).mitmHeld == true)
        q.setSites("", here: " ")
        #expect(q.mitmHeld == nil)
        #expect(PolicyRules.taggedApps(in: "app[tag=t]:/A\napp:/B\nx.example", for: "app[tag=t]:a.example") == ["app[tag=t]:/A"])
        #expect(PolicyRules.taggedApps(in: "app[tag=t]:/A", for: "a.example").isEmpty)
    }

    /// While rules from elsewhere wait, those typed here are used, and one
    /// taken out is not.
    @Test func editorWhileOthersWait() {
        var p = Policy(id: 1, name: "p"), h = RulesHere()
        (p.mitm, h.mitm, p.mitmHeld) = (["mine.example", "theirs.example"], ["mine.example"], true)
        p.rulesHere = h
        p.mitmAgreed = MITMAgreed()
        p.mitmAgreed?.lines = ["mine.example", "old.example"]
        var box = RulesHereText(p, together: true)
        box.sites = "new.example"
        let q = box.added(to: p.withoutHere, was: p)
        #expect(q.mitmHeld == true && q.mitmAgreed?.lines == ["new.example", "old.example"])
    }
}
