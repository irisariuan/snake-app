import Foundation
import Testing
@testable import SnakeKit

struct RevisionsTests {
    private func read(_ more: String) throws -> ClientConfig {
        try .answer(Data(#"{"version":1,"mode":"isolated","tunnels":null,"policies":[{"id":1,"name":"P","enabled":true,"apps":null\#(more)}],"rule_lists":[],"revision":"a-1"}"#.utf8))
    }

    @Test func settingsOfANewerHelperAreNoticed() throws {
        let c = try read(#","leak":{"ipv6":"block","block_quic":false},"at_routers":{"k":{"action":"direct"}},"router_policies":{"Home":""}"#)
        #expect(c.revision == "a-1" && !c.newer)
        for more in [#","shield":true"#, #","shield":false"#, #","leak":{"at":0}"#, #","groups":{"Home":""}"#] {
            #expect(try read(more).newer, "\(more)")
        }
        #expect(try !read(#","shields":[],"more":{},"none":null"#).newer)
    }

    /// What the app knows it keeps.
    @Test func knownSettingsAreKept() async throws {
        let c = try await DemoHelper().config()
        #expect(try !ClientConfig.answer(JSONEncoder().encode(c)).newer)
        for name in ["config", "config-connected", "config-empty"] {
            let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
            #expect(try !ClientConfig.answer(Data(contentsOf: url)).newer, "\(name)")
        }
    }

    /// The helper's answer once a policy has rules for sites. Its mark for them once made every save fail.
    @Test func rulesForSitesCanBeSaved() throws {
        var c = try ClientConfig.answer(Data(#"""
            {"version":1,"mode":"isolated","tunnels":null,"policies":[
              {"id":1,"name":"Others","enabled":true,"action":"direct","mitm":["example.com","drop:example.org/ads"]}],
             "rule_lists":null,"mitm":{"on":true},"quoted_sites":true,"named_stars":true,"revision":"a-1"}
            """#.utf8))
        #expect(!c.newer)
        // Switched off, the policy goes back with the mark.
        c.policies[0].enabled = false
        let sent = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(c)) as? [String: Any])
        #expect(sent["quoted_sites"] as? Bool == true)
        // The first rule: the helper adds the mark, and it is the same save.
        var first = c
        #expect(sent["named_stars"] as? Bool == true)
        (first.quotedSites, first.namedStars) = (nil, nil)
        #expect(c.holds(first))
        // The last one gone: it takes the mark away.
        c.policies[0].mitm = []
        first.policies[0].mitm = []
        #expect(first.holds(c))
    }

    @Test func ownSavesAreFollowed() {
        var r = Revisions()
        #expect(r.newest(nil) == nil && r.newest("1") == "1")
        r.saved(from: "1", made: "2")
        r.saved(from: "2", made: "3")
        r.saved(from: "3", made: nil)
        r.saved(from: nil, made: "9")
        #expect(r.newest("1") == "3" && r.newest("2") == "3" && r.newest("9") == "9")
        var a = ClientConfig(), b = ClientConfig()
        (a.revision, b.revision) = ("1", "2")
        #expect(a != b && a.same(as: b))
        b.mode = Mode.connected
        #expect(!a.same(as: b))
    }

    /// The helper tidies what it saves: that is the same save.
    @Test func aTidiedSaveIsRecognised() {
        var sent = ClientConfig()
        sent.policies = [Policy(id: 1, name: "P")]
        var profile = Profile(id: 1, name: "Work ")
        profile.policies = [2, 1]
        profile.routers = ["gone"]
        sent.profiles = [profile]
        sent.global = PolicySettings()
        sent.global?.tunnels = ["gone"]
        sent.otherDNS = "gone"
        sent.profilePick = 7
        var has = ClientConfig()
        has.revision = "a-2"
        has.policies = sent.policies
        has.profiles = [Profile(id: 1, name: "Work")]
        has.profiles[0].policies = [1]
        has.profileSwitches = true
        #expect(has.holds(sent) && !has.same(as: sent))
        // Off is not the same as not set.
        sent.policies[0].killSwitch = false
        #expect(!has.holds(sent))
    }

    /// The sample helper refuses as the real one does.
    @Test func sampleHelperNamesRevisions() async throws {
        let d = DemoHelper()
        let c = try await d.config()
        let s = try await d.setConfig(c)
        #expect(s.revision != nil && s.revision != c.revision)
        await #expect(throws: HelperError.self) { _ = try await d.setConfig(c) }
    }
}
