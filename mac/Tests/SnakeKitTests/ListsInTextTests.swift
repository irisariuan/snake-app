import Foundation
import Testing
@testable import SnakeKit

/// Rule lists that the text of a policy names, from version 2.2 of the rules on.
@Suite struct ListsInTextTests {
    struct Case: Decodable {
        struct Use: Decodable, Equatable { var name: String, from: Int, at: Int, to: Int }
        var text: String, uses: [Use], renamed: String?
    }

    /// As snake-hiss reads them (ListUses) and snake-core renames them (RenameInRules).
    @Test func sameAsCore() throws {
        let url = try #require(Bundle.module.url(forResource: "list-uses", withExtension: "json", subdirectory: "Fixtures"))
        let all = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        #expect(all.count > 200)
        for c in all {
            let got = Hiss.listUses(c.text).map { Case.Use(name: $0.name, from: $0.all.lowerBound, at: $0.at.lowerBound, to: $0.at.upperBound) }
            #expect(got == c.uses, "\(c.text)")
            if let want = c.renamed {
                #expect(Hiss.renamingLists(c.text.components(separatedBy: "\n"), ["A": "it's $5 \"x\"", "B b": "a\"$\\"]).joined(separator: "\n") == want, "\(c.text)")
            }
        }
    }

    @Test func pickerWritesLines() {
        let text = "@rules 2.2\na.example\nuse list \"A\" # work\nif app(\"Slack\") { use list \"B\" }\n"
        #expect(Hiss.naming(["A", "B", "C d"], in: text) == text + "use list \"C d\"\n")
        #expect(Hiss.naming(["B"], in: text) == text.replacingOccurrences(of: "use list \"A\" # work\n", with: ""))
        #expect(Hiss.naming(["A"], in: text) == text.replacingOccurrences(of: "use list \"B\"", with: ""))
        #expect(Hiss.naming(["A"], in: "@rules 2.2\n@place app\napp(\"Slack\")\n") == "@rules 2.2\n@place app {\napp(\"Slack\")\n}\nuse list \"A\"\n")
        #expect(Hiss.naming([], in: "@rules 2.2\nuse list \"A\"") == "@rules 2.2\n")
    }

    @Test func listsFollowTheText() {
        var p = Policy(id: 1, name: "p")
        (p.domains, p.lists) = (["@rules 2.2", "use list \"A\"", "use list \"B\""], ["Z"])
        p.readLists()
        #expect(p.lists == ["A", "B"])
        p.renameLists(["A": "New"])
        #expect(p.lists == ["New", "B"])
        #expect(p.domains == ["@rules 2.2", "use list \"New\"", "use list \"B\""])
        // Before 2.2 the text says nothing of them.
        (p.domains, p.lists) = (["@rules 2.1", "a.example"], ["Z"])
        p.readLists()
        #expect(p.lists == ["Z"])
    }

    /// What the switches of the editor do.
    @Test func switchesWriteTheText() {
        var p = Policy(id: 1, name: "p"), text = "@rules 2.2\na.example"
        p.lists = ["Gone"]
        p.use(list: "A", true, in: &text)
        #expect(text == "@rules 2.2\na.example\nuse list \"A\"\n")
        #expect(p.lists == ["A"])
        p.use(list: "A", false, in: &text)
        #expect(text == "@rules 2.2\na.example\n")
        #expect(p.lists.isEmpty)
        // Saved, the policy has those that the text names.
        #expect(PolicyRules.apply(PolicyRules.parse(text + "use list \"B\"", mode: .sites), to: &p))
        #expect(p.lists == ["B"])
        text = "@rules 2.1\na.example"
        p.use(list: "A", true, in: &text)
        #expect(text == "@rules 2.1\na.example")
        #expect(p.lists == ["B", "A"])
    }

    @Test func documentSaysItsVersion() {
        var d = SyncDoc()
        d.policies = [["uid": .string("u"), "name": .string("p"), "domains": .array([.string("@rules 2.2"), .string("use list \"A\"")]), "lists": .array([.string("A")])]]
        d.lists = [["name": .string("A"), "domains": .array([.string("a.example")])]]
        #expect(d.hasNewer22)
        let renamed = d.rename(\.lists, "A", "B")
        #expect(renamed)
        #expect(d.policies[0].texts("domains") == ["@rules 2.2", "use list \"B\""])
        #expect(d.policies[0].texts("lists") == ["B"])
    }
}
