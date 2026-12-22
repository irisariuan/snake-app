import Foundation
import SnakeKit
import Testing
@testable import SnakeMobile

@Test func plainRulesWorkOnThePhone() {
    let r = PhoneRules("example.com\n!ads.example.com\nasn:13335\ncidr:203.0.113.0/24\ndrop:bad.example\nsession:x.example\napp.example.com\n# app:/x\n")
    #expect(r.lines.isEmpty)
    #expect(r.limiting.isEmpty)
    #expect(r.idle.isEmpty)
}

@Test func appRulesDoNothingOnThePhone() {
    let r = PhoneRules("app[tag=web;route=false]:/Applications/Safari.app\n!app:name:curl\n APP[tag=web]:example.com\napp:(name:curl):example.org\nexample.net")
    #expect(r.lines == [1: .app, 2: .leftOut, 3: .appSite, 4: .appSite])
    // Only named: the plain site still works.
    #expect(r.limiting.isEmpty)
    #expect(r.idle == [1, 2, 3, 4])
    #expect(r.groups.map(\.lines) == [[1], [2], [3, 4]])
}

@Test func anAppLineStopsTheWholePolicy() {
    for app in ["app:/Applications/Safari.app", "app[tag=web]:name:curl", "app[tag=web, route = true]:/x"] {
        let r = PhoneRules("\(app)\n\nexample.com\n# note\ncidr:203.0.113.0/24")
        #expect(r.lines == [1: .app])
        #expect(r.limiting == [1])
        #expect(r.idle == [1, 3, 5])
    }
    #expect(PhoneRules("app[route = 0; tag=web]:/x\nexample.com").limiting.isEmpty)
}

@Test func conditionalRulesSpanLines() {
    let r = PhoneRules("if:(a.example\nb.example);\nthen:route:c.example\nelse:drop:d.example # note\nexample.com\nroute[ttl=5]:e.example")
    #expect(r.lines == [1: .conditional, 2: .conditional, 3: .conditional, 4: .conditional, 6: .conditional])
    // Its if: part still works.
    #expect(r.idle.isEmpty)
    // Comments, blank lines and other kinds of rule are not part of it.
    #expect(PhoneRules("if:a.example;\n# note\n\nthen:route:b.example").lines == [1: .conditional, 4: .conditional])
    #expect(PhoneRules("if:a.example;then:route:b.example;\nasn:13335").lines == [1: .conditional])
    #expect(PhoneRules("if:a.example;then:route:b.example;\napp:/x").limiting == [2])
}

@Test func lineNames() {
    #expect(PhoneRules.name([3]) == "Line 3")
    #expect(PhoneRules.name([6, 1, 4, 5]) == "Lines 1, 4–6")
}

@Test func suggestionsLeaveOutAppRules() {
    func items(_ words: [(String, String)], _ text: String) -> [String]? {
        let n = (text as NSString).length
        let c = RuleCompletion(start: n, end: n, items: words.map { RuleItem(text: $0.0, kind: $0.1) })
        return PhoneRules.completion(c, in: text)?.items.map(\.text)
    }
    #expect(items([("app:", "keyword"), ("!app:", "keyword"), ("app[tag=", "keyword"), ("app:(", "keyword"), ("asn:", "keyword"),
                   ("app.example.com", "recent")], "example.com\na") == ["asn:", "app.example.com"])
    #expect(items([("app:", "keyword")], "ap") == nil)
    #expect(items([("folder:", "keyword")], "example.com\n app:f") == nil)
    #expect(items([("tag=", "keyword")], "app[t") == nil)
    // An app line above does not count.
    #expect(items([("asn:", "keyword")], "app:/x\r\na") == ["asn:"])
    #expect(PhoneRules.completion(nil, in: "") == nil)
}
