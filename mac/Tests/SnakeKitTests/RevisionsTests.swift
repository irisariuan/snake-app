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

    /// The sample helper refuses as the real one does.
    @Test func sampleHelperNamesRevisions() async throws {
        let d = DemoHelper()
        let c = try await d.config()
        let s = try await d.setConfig(c)
        #expect(s.revision != nil && s.revision != c.revision)
        await #expect(throws: HelperError.self) { _ = try await d.setConfig(c) }
    }
}
