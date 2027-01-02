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
        #expect(v.toHiss(Rules(text: " \n", apps: "app:/x")) == .take(Rules(text: "@rules 2\n", apps: "app:/x", sites: "@rules 2\n")))
        #expect(v.toHiss(Rules(text: "", apps: "app[tag=a]:/x")) == .convert)
        #expect(v.toHiss(Rules(text: "", sites: "a.example")) == .convert)
        #expect(v.toFirst(Rules(text: "@rules 2", sites: "@rules 2\na.example")) == .never)
        #expect(v.toFirst(Rules(text: "@rules 2", sites: "@rules 2\n# note")) == .ask(Rules(text: "")))
        let old = Rules(text: "a.example", apps: "app:/x", sites: "b.example")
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
        #expect(c.hissComplaint(about: policy(["@rules 2"]) { $0.mitmAuto = true }) == nil)
        #expect(c.hissComplaint(about: policy(["@rules 2"]) { $0.mitm = ["a.example"] }) != nil)
        #expect(c.hissComplaint(about: policy(["@rules 2"]) { $0.mitm = ["@rules 2", "a.example"] }) == nil)
        #expect(c.hissComplaint(about: policy(["a.example"]) { $0.mitm = ["@rules 2", "a.example"] }) != nil)
        #expect(c.hissComplaint(about: policy([]) { $0.mitm = ["@rules 2", "a.example"] }) == nil)
        #expect(c.hissComplaint(about: policy(["@rules 2"]) { $0.mitmLists = ["M"] }) != nil)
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

    /// The tab of a policy without other rules counts for what no policy takes: it
    /// stays so in version 2.
    @Test func tabOfAPolicyWithoutRules() {
        let tab = ["@rules 2", "  a.example -> record", ""]
        var p = policy([]) { $0.mitm = tab }
        #expect(p.isHiss && p.sayingVersion.domains == ["@rules 2"] && p.sayingVersion.sitesText == tab.joined(separator: "\n"))
        p = p.sayingVersion
        p.setSites(p.sitesText)
        #expect(p.mitm == tab && p.domains.isEmpty && p.takesNothing)
        p = policy(["@rules 2"]) { $0.apps = ["/x"] }
        #expect(p.sitesText == "@rules 2\n")
        p.setSites(p.sitesText)
        #expect(p.mitm.isEmpty && p.domains == ["@rules 2"])
        p.setSites("@rules 2\na.example")
        #expect(p.mitm.count == 2 && p.domains == ["@rules 2"])
    }

    @Test func newRuleInTheTab() async throws {
        var p = policy(["@rules 2"])
        p.add(rule: ["a.example -> drop"], isFake: false)
        #expect(p.mitm == ["@rules 2", "a.example -> drop"] && p.domains.isEmpty)
        p.mitm = ["", "@rules 2", "# note", "b.example", ""]
        p.add(rule: ["c.example -> fake()"], isFake: true)
        p.add(rule: ["d.example"], isFake: false)
        #expect(p.mitm == ["", "@rules 2", "c.example -> fake()", "# note", "b.example", "d.example", ""])
        var old = policy(["a.example"]) { $0.mitm = ["b.example"] }
        old.add(rule: ["fake:c.example"], isFake: true)
        old.add(rule: ["d.example"], isFake: false)
        #expect(old.mitm == ["fake:c.example", "b.example", "d.example"])
    }

    /// Rules in version 2 that lead elsewhere are the same only as a whole, and a tab
    /// in it ends as a whole when the policy takes other traffic.
    @Test func whatGoesOnMeanwhile() {
        var was = ClientConfig(), now = ClientConfig()
        let rules = ["@rules 2", "const new = 'b.example'", "a.example -> redirect($new)"]
        was.policies = [policy(rules) { ($0.mitm, $0.mitmAuto) = (["@rules 2", "!a.example", "b.example"], true) }]
        #expect(was.redirects(of: was.policies[0]) == [rules.joined(separator: "\n")] && was.shownRedirects(of: was.policies[0]) == [rules[2]])
        now.policies = [policy(rules + ["c.example"]) { ($0.mitm, $0.mitmAuto, $0.mitmHeld) = (was.policies[0].mitm, true, true) }]
        #expect(now.needsYes(now.policies[0], after: was.policies[0], in: was))
        let p = now.goingOn(now.policies[0], from: was.policies[0], in: was)
        #expect(p.mitmAgreed?.isEmpty != false && p.mitmHeld == true)
        var a = MITMAgreed()
        (a.lines, a.redirects) = (["@rules 2", "b.example"], ["redirect:a.example;to:b.example"])
        #expect(a.goesOn(isHiss: true, redirects: a.redirects) && !a.goesOn(isHiss: false, redirects: []))
        #expect(!a.goesOn(isHiss: true, redirects: ["redirect:c.example;to:b.example"]) && !a.goesOn(isHiss: true, redirects: was.redirects(of: was.policies[0])))
        let site = policy(["@rules 2", "redirect.example.com"])
        #expect(!was.redirects(of: site).isEmpty && a.goesOn(isHiss: true, redirects: was.redirects(of: site)))
        a.redirects.append("@rules 2 redirect 0123")
        #expect(a.goesOn(isHiss: true, redirects: was.redirects(of: was.policies[0])))
        var other = policy(["a.example"]) { $0.allTraffic = true }
        let before = other
        other.allTrafficRules = true
        #expect(!other.takesSame(as: before))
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
        #expect(ClientConfig.asks(extension: "clean")([], ["@rules 2", "a.example -> run('Clean')"]))
        #expect(ClientConfig.asks(extension: "clean")(["@rules 2.1", "use late from extension \"Clean\"", "late(22) -> drop"], []))
        #expect(ClientConfig.rules(["@rules 2.1", "use late from extension \"Clean\""], asking: "clean", now: "Kids") == ["@rules 2.1", "use late from extension \"Kids\""])
    }

    @Test func convertedAnswer() throws {
        let c = try JSONDecoder().decode(RuleConversion.self, from: Data(#"{"apps":null,"text":"@rules 2\n","notes":[{"rule":"a","text":"b"}],"lost":0}"#.utf8))
        #expect(c == RuleConversion(text: "@rules 2\n", notes: [.init(rule: "a", text: "b")]))
    }

    /// The list of policies says as many rules as the editor, which shows both texts as one.
    @Test func theListCountsTheMITMRules() {
        var p = Policy(id: 1, name: "P")
        p.domains = ["@rules 2", "a.example", "b.example"]
        #expect(PolicyRules.summary(PolicyRules.counted(p)) == "2 rules")
        p.mitm = ["@rules 2", "# mine", "c.example", "d.example"]
        #expect(PolicyRules.summary(PolicyRules.counted(p)) == "4 rules")
        #expect(Hiss.places(p.domains) + Hiss.mitmRules(p) == 4)
        p.mitmHeld = true
        #expect(PolicyRules.summary(PolicyRules.counted(p)) == "2 rules")
        p.mitmHeld = nil
        p.domains = ["a.example"]
        p.mitm = ["c.example"]
        #expect(Hiss.mitmRules(p) == 0)
    }

    /// Format puts blanks in and takes some out: the cursor stays at its sign.
    @Test func theCursorStaysAtItsSign() {
        let old = "a.example   ->drop\n\n\nb.example.", new = "a.example -> drop\n\n  b.example."
        func sign(_ cursor: Int) -> String { let n = Hiss.place(cursor, in: old, after: new); return (new as NSString).substring(to: n) }
        #expect(sign(0) == "")
        #expect(sign(3) == "a.e")
        #expect(sign(14) == "a.example ->")
        #expect(sign(21) == "a.example -> drop\n\n  ")
        #expect(sign(31) == new)
        #expect(sign(99) == new)
        #expect(Hiss.place(2, in: "ab  ", after: "ab") == 2)
        // On an empty line, and where there is one less of them.
        #expect(Hiss.place(2, in: "a\n\nb", after: "a\n\nb") == 2)
        #expect(Hiss.place(3, in: "a\n\n\nb", after: "a\n\n\nb") == 3)
        #expect(Hiss.place(2, in: "a\n\n\nb", after: "a\nb") == 2)
    }
}
