import Foundation
import Testing
@testable import SnakeKit

/// Rules in version 2.
@Suite struct HissTests {
    private let rules = ["", "@rules 2", "", "# mine", "  example.com   # home", "ads.example -> drop", ""]

    private func policy(_ lines: [String], _ edit: (inout Policy) -> Void = { _ in }) -> Policy {
        var p = Policy(id: 1, name: "P")
        p.enabled = true
        p.domains = lines
        edit(&p)
        return p
    }

    /// As config.IsHiss of the core.
    @Test func version() {
        for (text, is2) in ["": false, "\n \n": false, "@rules 2": true, "\u{FEFF}@rules 2\na": true, "\r\n  @rules 3\r\n": true, "a.example\n@rules 2": false, "# note\n@rules 2": false] {
            #expect(Hiss.isHiss(text: text) == is2, "\(text)")
            #expect(Hiss.isHiss(text.components(separatedBy: "\n")) == is2, "\(text)")
        }
    }

    @Test func textStaysAsItIs() {
        var p = policy(rules) { ($0.apps, $0.excludeApps) = (["/x"], ["/y"]) }
        let text = PolicyRules.sitesText(of: p)
        #expect(text == rules.joined(separator: "\n") && PolicyRules.text(of: p) == text)
        let saved = p
        #expect(PolicyRules.apply(PolicyRules.parse(PolicyRules.appsText(of: p), mode: .apps) + PolicyRules.parse(text, mode: .sites), to: &p))
        #expect(p == saved)
        #expect(PolicyRules.summary(PolicyRules.lines(of: p)) == "1 app · 1 app left out · 2 rules")
        var l = RuleList(name: "L")
        #expect(l.setText(text) == nil)
        #expect(l.domains == rules && l.text == text && l.count == 2)
    }

    @Test func onlyAppsInTheAppsBox() {
        #expect(PolicyRules.appLines("app:/x\n\n!app:/y\n# note\nexample.org\nasn:1").map { $0.problem != nil } == [false, false, false, false, true, true])
    }

    @Test func thereAndBack() {
        var v = RulesVersion()
        typealias Rules = RulesVersion.Rules
        #expect(v.toHiss(Rules(text: " \n", apps: "app:/x", intercepts: true)) == .take(Rules(text: "@rules 2\n", apps: "app:/x")))
        #expect(v.toHiss(Rules(text: "", apps: "app[tag=a]:/x")) == .convert)
        let old = Rules(text: "a.example", apps: "app:/x", intercepts: true)
        #expect(v.toHiss(old) == .convert)
        // Opened in version 2: only without rules.
        #expect(v.toFirst(Rules(text: "@rules 2\na.example")) == .never)
        #expect(v.toFirst(Rules(text: "@rules 2\n# note\n", apps: "app:/x")) == .ask(Rules(text: "", apps: "app:/x")))
        #expect(v.toFirst(Rules(text: "@rules 2\n \n", apps: "app:/x")) == .take(Rules(text: "", apps: "app:/x")))
        let new = Rules(text: "@rules 2\n\na.example\n", apps: "app:/x")
        v.took(new, from: old)
        #expect(v.toFirst(new) == .take(old))
        #expect(v.toFirst(Rules(text: new.text + "b.example", apps: new.apps)) == .ask(old))
        v.took(old, from: new)
        #expect(v.before == nil)
    }

    @Test func addsFromActivity() {
        #expect(Hiss.adding("b.example", to: ["@rules 2", "a.example", "", ""]) == ["@rules 2", "a.example", "b.example", "", ""])
        #expect(Hiss.quoted("/Applications/News.app") == "'/Applications/News.app'")
        #expect(Hiss.quoted(#"it's $x "y" \"#) == #""it's \$x \"y\" \\""#)
        var c = ClientConfig()
        c.policies = [policy(["@rules 2", "example.org"])]
        func added(_ subject: String, _ text: String) -> String? {
            c.uses(of: RecordRule(subject: subject, text: text), taker: nil, profile: nil).first?.policy.domains.last
        }
        #expect(added("github.com", "github.com") == "github.com")
        #expect(added("News", "app:/Applications/News.app") == "app('/Applications/News.app')")
        #expect(added("203.0.113.9", "cidr:203.0.113.9/32") == "203.0.113.9")
    }

    @Test func versionsThatDoNotFit() {
        var c = ClientConfig()
        var l = RuleList(name: "L")
        l.domains = ["@rules 2", "a.example"]
        c.ruleLists = [l]
        #expect(c.hissComplaint(about: policy(["a.example"]) { $0.lists = ["L"] }) != nil)
        #expect(c.hissComplaint(about: policy(["@rules 2"]) { $0.lists = ["L"] }) == nil)
        #expect(c.hissComplaint(about: policy(["@rules 2"]) { $0.mitmAuto = true }) != nil)
        c.ruleLists[0].domains = ["a.example"]
        c.policies = [policy(["a.example"]) { $0.lists = ["L"] }]
        #expect(c.saveList(l, replacing: "L") != nil)
        c.policies[0].domains = ["@rules 2"]
        #expect(c.saveList(l, replacing: "L") == nil)
    }

    @Test func appsOnlyHereDoNotLimitMovedOnes() {
        var h = RulesHere()
        h.apps = ["/Other.app"]
        let was = policy(["app[tag=web]:a.example"]) { ($0.apps, $0.rulesHere) = (["[tag=web]:/Web.app", "/Other.app"], h) }
        let moved = policy(["@rules 2", "app('/Web.app') and a.example"])
        #expect(moved.adding(hereOf: was).apps.isEmpty && moved.adding(hereOf: was).rulesHere == nil)
        #expect(policy(["@rules 2"]) { $0.apps = ["/Web.app"] }.adding(hereOf: was).apps == ["/Web.app", "/Other.app"])
        // Written so in the editor.
        #expect(moved.with(h, was: policy(["a.example"])).apps == ["/Other.app"])
        #expect(moved.with(h, was: was).rulesHere == h)
    }

    @Test func nextLineIsSetInAlike() {
        let t = "@rules 2\nif (é) {\n  a.example"
        #expect(Hiss.indent(of: t, at: (t as NSString).length) == "  ")
        #expect(Hiss.indent(of: t, at: (t as NSString).length - 10) == " ")
        #expect(Hiss.indent(of: t, at: 3) == "" && Hiss.indent(of: t, at: 999) == "  ")
    }

    @Test func extensionsInTheRules() {
        let lines = ["@rules 2", "extension(\"sorter\") == \"x\" -> route", "# extension('other')"]
        #expect(Hiss.asks(lines, extension: "Sorter") && !Hiss.asks(lines, extension: "other") && !Hiss.asks(lines, extension: "sort"))
    }

    @Test func convertedAnswer() throws {
        let c = try JSONDecoder().decode(RuleConversion.self, from: Data(#"{"apps":null,"text":"@rules 2\n","notes":[{"rule":"a","text":"b"}],"lost":0}"#.utf8))
        #expect(c == RuleConversion(text: "@rules 2\n", notes: [.init(rule: "a", text: "b")]))
    }
}
