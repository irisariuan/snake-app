import Foundation
import Testing
@testable import SnakeKit

@Suite struct PathTests {
    @Test func answer() throws {
        let json = #"{"text":"Connected to tunnel “Home”","hops":[{"kind":"router","name":"Home","state":"skipped"},{"kind":"server","name":"Tokyo\u001b","state":"straight","ms":23.4,"protocol":"Mamba"},{"kind":"server","name":"Osaka","state":"passed","can_skip":true,"notes":["a","b"]}]}"#
        let p = try JSONDecoder().decode(NetworkPath.self, from: Data(json.utf8))
        #expect(p.hops.map(\.stateText) == ["Skipped", "Connected straight to it · 23 ms · Mamba", "Traffic goes through it · can be skipped"])
        #expect(p.hops[0].symbol == "wifi.router" && p.hops[0].notes.isEmpty && p.hops[2].saidNotes == ["a", "b"])
        #expect(try JSONDecoder().decode(NetworkPath.self, from: Data(#"{"text":"Off","hops":[]}"#.utf8)).hops.isEmpty)
    }

    @Test func calls() {
        #expect(PathOf.policy(4).target == "/v1/path?policy=4")
        #expect(PathOf.exit("a&b").target == "/v1/path?exit=a%26b")
        // A helper from before the paths of exits.
        #expect(PathOf.exit("a").isOlder("no such policy") && !PathOf.policy(4).isOlder("no such policy"))
        #expect(PathOf.tunnel("a").isOlder("this can only be done on the computer itself") && !PathOf.exit("a").isOlder("there is no such exit"))
        #expect(PathOf.tunnel("a&b/c").target == "/v1/path?tunnel=a%26b%2Fc")
    }

    @Test func fastHopIsKept() throws {
        var t = Tunnel(id: "a", name: "A", type: TunnelType.snakey, conf: "{}")
        #expect(!String(decoding: try JSONEncoder().encode(t), as: UTF8.self).contains("fast_hop"))
        t.fastHop = true
        let json = try JSONEncoder().encode(t)
        #expect(String(decoding: json, as: UTF8.self).contains(#""fast_hop":true"#))
        #expect(try JSONDecoder().decode(Tunnel.self, from: json) == t)
    }

    @Test func demo() async throws {
        let demo = DemoHelper()
        let chain = try await demo.path(of: .tunnel("my-server"))
        #expect(chain.hops.map(\.state) == ["passed", "passed", "passed"] && chain.hops[0].canSkip == true)
        #expect(try await demo.path(of: .policy(3)).hops.isEmpty) // it is off
    }
}
