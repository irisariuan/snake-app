import Foundation
import Testing
@testable import SnakeKit

/// The widgets' copy of the state, made from the helper's answers.
struct GlanceMakerTests {
    private func status(_ extra: String = "") throws -> HelperStatus {
        let json = """
            {"version":"t","mode":"connected","interface":"utun7","tunnels":[
            {"id":"a","name":"Tokyo","type":"wireguard","running":true,"last_handshake":"2026-12-23T10:00:00Z","rx":0,"tx":0},
            {"id":"b","name":"Paris","type":"wireguard","running":true,"error":"restarting","rx":0,"tx":0},
            {"id":"c","name":"Oslo","type":"wireguard","running":true,"error":"no answer","rx":0,"tx":0},
            {"id":"d","name":"Lima","type":"wireguard","running":false,"rx":0,"tx":0}]\(extra),
            "stats":{"Direct":0,"Tunnel":0,"Blocked":0,"Failed":0,"DNS":0}}
            """
        return try GoTime.decoder().decode(HelperStatus.self, from: Data(json.utf8))
    }

    private var config: ClientConfig {
        var c = ClientConfig()
        var a = Policy(id: 1, name: "Work"), b = Policy(id: 2, name: "Streaming")
        (a.enabled, b.enabled) = (true, false)
        c.policies = [a, b]
        c.profileSwitches = true
        return c
    }

    @Test func onShowsSwitchesAndTunnels() throws {
        let g = Glance(status: try status(), config: config, on: true)
        #expect(g.on && g.pause == nil)
        #expect(g.policies.map(\.policy.name) == ["Work", "Streaming"])
        #expect(g.policies.map(\.on) == [true, false])
        #expect(g.tunnels.map(\.state) == [.connected, .connecting, .problem, .off])
        #expect(config.policy(reference: g.policies[1].policy.reference)?.id == 2)
    }

    @Test func offHoldsNoPauseAndNoTunnels() throws {
        let g = Glance(status: try status(#","paused":{}"#), config: config, on: false)
        #expect(!g.on && g.pause == nil && g.tunnels.isEmpty)
        #expect(g.policies.count == 2)
    }

    @Test func stoppedInTheAppIsOff() throws {
        #expect(!Glance(status: try status(#","stopped":true"#), config: config, on: true).on)
    }

    @Test func aPauseIsCarried() throws {
        #expect(Glance(status: try status(#","paused":{}"#), config: config, on: true).pause == Glance.Pause(until: nil))
        let timed = Glance(status: try status(#","paused":{"until":"2026-12-23T12:00:00Z"}"#), config: config, on: true)
        #expect(timed.pause?.until != nil)
    }
}
