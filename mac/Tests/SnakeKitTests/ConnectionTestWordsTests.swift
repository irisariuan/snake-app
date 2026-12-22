import Foundation
import Testing

@testable import SnakeKit

@Suite struct ConnectionTestWords {
    private func say(_ json: String) throws -> String {
        try JSONDecoder().decode(Verdict.self, from: Data(json.utf8)).describe { ["a": "Tokyo", "b": "Office"][$0] ?? $0 }
    }

    @Test func saysWhereAConnectionGoes() throws {
        #expect(try say(#"{"action":"direct","matched":false}"#) == "No policy matches it. It goes out directly.")
        #expect(try say(#"{"action":"block","policy_name":"Ads","rule":"ads.example.org","matched":true,"place":"away"}"#) == "Policy “Ads” (rule ads.example.org) blocks it.")
        #expect(try say(#"{"action":"direct","policy_name":"Bank","rule":"app","matched":true}"#) == "Policy “Bank” (the app itself) sends it out directly.")
        #expect(try say(#"{"action":"tunnel","policy_name":"Work","tunnels":["a","b"],"kill_switch":true,"rule":"all","matched":true}"#)
            == "Policy “Work” (all traffic) sends it through Tokyo, then Office. When no tunnel works, it is blocked.")
        #expect(try say(#"{"action":"tunnel","policy_name":"W","tunnels":["a","b"],"via":"Home","matched":true}"#)
            == "Policy “W” is for the router “Home” and tries Tokyo, then Office. When no tunnel works, it goes out directly.")
        #expect(try say(#"{"action":"tunnel","policy_name":"W","tunnels":null,"matched":true}"#) == "Policy “W” has no tunnel to send it through.")
        #expect(try say(#"{"action":"tunnel","policy_name":"W","tunnels":null,"via":"Home","matched":true}"#) == "Policy “W” is for the router “Home”, but has no tunnel to it.")
    }

    @Test func atARouter() throws {
        #expect(try say(#"{"action":"router","policy_name":"W","router_policy":"TV","matched":true,"place":"Home"}"#)
            == "Policy “W” hands it to the router’s policy “TV”.\nDecided for the network of “Home”.")
    }
}
