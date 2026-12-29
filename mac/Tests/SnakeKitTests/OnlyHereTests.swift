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
        #expect(p.broaderElsewhere == .allSites)
        p.domains.append("y.example")
        #expect(p.broaderElsewhere == nil)
        p.rulesHere!.apps = ["App"]
        #expect(p.broaderElsewhere == .allApps)
        p.domains = ["x.example"]
        #expect(p.broaderElsewhere == nil) // it takes nothing there
    }
}
