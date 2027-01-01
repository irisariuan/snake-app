import Foundation
import Testing
@testable import SnakeKit

struct SyncStarsTests {
    /// The same as TestUpgradeStars in snake-hiss sitelist.
    @Test func upgraded() {
        for (line, want) in [
            "*": "**", " * ": " ** ", "* # all": "** # all", "**": "**", "!*": "!*", "*.com": "*.com", "": "", "# *": "# *",
            "drop:**": "drop:*", "drop:**/x": "drop:*/x", "drop: ** ;text:x": "drop: * ;text:x", "Record:**": "Record:*", "drop:https://**/x": "drop:https://*/x",
            #"replace[in=upload;part=body]:**/a;text:"**";to:b"#: #"replace[in=upload;part=body]:*/a;text:"**";to:b"#, #"drop[param="a]:**"]:**/x"#: #"drop[param="a]:**"]:*/x"#,
            #"drop[param="a]:**/"]:a.test"#: #"drop[param="a]:**/"]:a.test"#, "drop:** # x": "drop:* # x", "drop:*": "drop:*", "drop:*/a/**/b": "drop:*/a/**/b", "drop:**.com": "drop:**.com", "drop:!**": "drop:!**",
            "drop[param=a'b]:**/x": "drop[param=a'b]:*/x", "drop:https:// **/x": "drop:https:// */x", "drop:\u{a0}**\u{a0};text:x": "drop:\u{a0}*\u{a0};text:x", "\u{a0}*": "\u{a0}**", "drop:/**/": "drop:/**/",
            "drop[param=a[b]]:**/x": "drop[param=a[b]]:*/x", "route:**": "route:**",
        ] {
            #expect(Stars.upgraded(line) == want)
            #expect(Stars.isNew(line) == (line != want))
        }
    }

    /// An app from before reads "*" as every site: it must leave the document alone.
    @Test func documents() throws {
        func text(_ format: Int) -> Data {
            Data(#"{"format":\#(format),"id":"d","count":1,"profiles":[],"folders":[],"lists":[],"exits":[],"global":{},"tunnels":{},"routers":{},"policies":[{"uid":"u","name":"P","mitm":["*","drop:**/x","a.test"]}],"mitm_lists":[{"name":"L","lines":["*"]}]}"#.utf8)
        }
        let old = try SyncDoc.read(text(9))
        #expect(old.policies[0].texts("mitm") == ["**", "drop:*/x", "a.test"] && old.mitmLists[0].texts("lines") == ["**"] && old.formatNeeded == 9)
        #expect(try SyncDoc.read(text(7)).policies[0].texts("mitm") == ["**", "drop:*/x", "a.test"])
        let now = try SyncDoc.read(text(10))
        #expect(now.policies[0].texts("mitm") == ["*", "drop:**/x", "a.test"] && now.formatNeeded == 10)
        var state = SyncState()
        (state.base, state.local.policies) = (now, now.policies)
        state.base?.format = 9
        state.held = ["u": HeldPolicy(doc: now.policies[0], local: now.policies[0], stars: nil), "new": HeldPolicy(doc: now.policies[0], local: now.policies[0])]
        state.upgradeStars()
        #expect(state.base?.policies == old.policies && state.local.policies == old.policies)
        #expect(state.held?["u"] == HeldPolicy(doc: old.policies[0], local: old.policies[0]) && state.held?["new"]?.doc == now.policies[0])
    }

    /// A helper from before rules in version 2 says "invalid domain" to them.
    @Test func olderHelper() throws {
        func helper(_ features: String) throws -> HelperStatus { try JSONDecoder().decode(HelperStatus.self, from: Data(#"{"version":"1","mode":"isolated","interface":"","tunnels":[],"policies":[],"stats":{"Direct":0,"Tunnel":0,"Blocked":0,"Failed":0,"DNS":0},"features":[\#(features)]}"#.utf8)) }
        let old = try helper(#""exits""#), tab = try helper(#""exits","hiss""#), new = try helper(#""exits","hiss","hiss_mitm""#)
        func config(_ edit: (inout ClientConfig) -> Void) -> ClientConfig { var c = ClientConfig(); edit(&c); return c }
        let first = config { $0.policies = [Policy(id: 1, name: "P")]; $0.policies[0].domains = ["a.test"] }
        let rules = config { $0.policies = [Policy(id: 1, name: "P")]; $0.policies[0].domains = ["@rules 2", "a.test"] }
        let list = config { $0.ruleLists = [RuleList(name: "L")]; $0.ruleLists[0].domains = ["@rules 2", "a.test"] }
        let mitm = config { $0.policies = [Policy(id: 1, name: "P")]; $0.policies[0].mitm = ["@rules 2", "a.test"] }
        for s in [old, tab, new] { #expect(s.refusesHiss(of: first) == nil) }
        for c in [rules, list, mitm] { #expect(old.refusesHiss(of: c) == Hiss.olderHelper && new.refusesHiss(of: c) == nil) }
        #expect(tab.refusesHiss(of: rules) == nil && tab.refusesHiss(of: mitm) == Hiss.olderForTab)
    }
}
