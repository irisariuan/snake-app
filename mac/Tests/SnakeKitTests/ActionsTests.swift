import Foundation
import Testing
@testable import SnakeKit

/// Stands in for an app's model: the settings and state a helper has.
@MainActor
private final class FakeModel: ActionModel {
    var config = ClientConfig()
    var state: ActionState
    var saves = 0
    var refusal: String?
    /// What each reading after a restart shows, in order; the last stays.
    var tunnelStates: [String] = []
    var restarted: [String] = []

    init(routing: Bool = true, extra: String = "") {
        state = ActionState(routing: routing, status: Self.status(extra))
        var a = Policy(id: 1, name: "Work"), b = Policy(id: 2, name: "Streaming")
        (a.enabled, b.enabled) = (true, false)
        config.policies = [a, b]
        config.profileSwitches = true
        config.tunnels = [Tunnel(id: "tokyo", name: "Tokyo", type: "wireguard", conf: "")]
    }

    static func status(_ extra: String, tunnels: String = "") -> HelperStatus {
        let json = """
            {"version":"t","mode":"connected","interface":"utun7","tunnels":[\(tunnels)]\(extra),
            "stats":{"Direct":0,"Tunnel":0,"Blocked":0,"Failed":0,"DNS":0}}
            """
        return try! GoTime.decoder().decode(HelperStatus.self, from: Data(json.utf8))
    }

    static let up = #"{"id":"tokyo","name":"Tokyo","type":"wireguard","running":true,"last_handshake":"2026-12-23T10:00:00Z","rx":0,"tx":0}"#
    static func down(_ error: String) -> String {
        #"{"id":"tokyo","name":"Tokyo","type":"wireguard","running":true,"error":"\#(error)","rx":0,"tx":0}"#
    }

    func actionState() async throws -> ActionState {
        if !tunnelStates.isEmpty {
            state.status = Self.status("", tunnels: tunnelStates.count > 1 ? tunnelStates.removeFirst() : tunnelStates[0])
        }
        return state
    }

    func actionSettings() async throws -> ClientConfig { config }

    func change(_ edit: (inout ClientConfig) throws -> Void) async throws -> String? {
        var c = config
        try edit(&c)
        saves += 1
        if let refusal { return refusal }
        config = c
        return nil
    }

    func actionRestart(tunnel id: String) async throws -> HelperStatus {
        restarted.append(id)
        return Self.status("", tunnels: Self.down("restarting"))
    }
}

@MainActor
@Suite struct ActionsTests {
    private static let atHome = #","home":{"state":"home","key":"r1","policies":[],"missing":[]}"#

    private func withProfiles(_ m: FakeModel) {
        var home = Profile(id: 1, name: "Home"), away = Profile(id: 2, name: "Away")
        (home.routers, home.policies, away.policies) = (["r1"], [1, 2], [1])
        m.config.profiles = [home, away]
        m.config.defaultProfile = 2
    }

    @Test func aReferenceNeverFindsAnotherPolicy() {
        var c = FakeModel().config
        let work = c.reference(of: c.policies[0])
        #expect(c.policy(reference: work)?.name == "Work")
        // Deleted, and a new policy took the number.
        c.policies[0] = Policy(id: 1, name: "Bank")
        #expect(c.policy(reference: work) == nil)
        // Made again under another number.
        c.policies.append(Policy(id: 7, name: "Work"))
        #expect(c.policy(reference: work)?.id == 7)
        // Two of that name and neither has the number: nobody knows which.
        c.policies.append(Policy(id: 8, name: "Work"))
        #expect(c.policy(reference: work) == nil)
        #expect(c.policy(reference: "8/Work")?.id == 8)
        // A bare number is an old profile's, never a policy's.
        #expect(c.policy(reference: "1") == nil)
    }

    @Test func aNameWithASlashIsFound() {
        var c = ClientConfig()
        c.policies = [Policy(id: 3, name: "A/B")]
        #expect(c.policy(reference: c.reference(of: c.policies[0]))?.id == 3)
    }

    @Test func anOlderShortcutsProfileNumberStillWorks() {
        let m = FakeModel()
        withProfiles(m)
        #expect(m.config.profile(reference: "2")?.name == "Away")
        #expect(m.config.profile(reference: "9") == nil)
    }

    @Test func switchesTheProfileThatRunsHere() async throws {
        let m = FakeModel(extra: Self.atHome)
        withProfiles(m)
        let done = try await m.switchPolicy("2/Streaming", to: .off)
        #expect(done.text == "“Streaming” is off in the profile “Home”.")
        #expect(m.config.profiles[0].policies == [1])
        #expect(m.config.profiles[1].policies == [1])
        #expect(m.config.policies[1].enabled == false)
        // Away the default profile runs.
        m.state.status = FakeModel.status("")
        #expect(try await m.switchPolicy("2/Streaming", to: .opposite).profile == "Away")
        #expect(m.config.profiles[1].policies == [1, 2])
    }

    @Test func switchesItsOwnSwitchWithoutProfiles() async throws {
        let m = FakeModel()
        #expect(try await m.switchPolicy("1/Work", to: .opposite).on == false)
        #expect(m.config.policies[0].enabled == false)
        #expect(try await m.switchPolicy("1/Work", to: .opposite).on)
        #expect(m.saves == 2)
    }

    @Test func savesNothingWhenItIsSoAlready() async throws {
        let m = FakeModel()
        #expect(try await m.switchPolicy("1/Work", to: .on).text == "“Work” is on.")
        try await m.runProfile(nil)
        #expect(m.saves == 0)
    }

    @Test func saysWhyAPolicyThatIsOnDoesNothing() async throws {
        let off = FakeModel(routing: false)
        #expect(try await off.switchPolicy("1/Work", to: .on).text == "“Work” is on. It has no effect until Snake is on.")
        let paused = FakeModel(extra: #","paused":{}"#)
        let answer = try await paused.policyWorks("1/Work")
        #expect(!answer.yes && answer.text == "“Work” is on. It has no effect until the pause ends.")
        let folder = FakeModel()
        var f = Folder(name: "F")
        f.off = true
        folder.config.folders = [f]
        folder.config.policies[0].folder = "F"
        let inFolder = try await folder.policyWorks("1/Work")
        #expect(!inFolder.yes && inFolder.text == "“Work” is on. It has no effect until its folder is on.")
    }

    @Test func aRefusalAndAMissingPolicyAreErrors() async {
        let m = FakeModel()
        m.refusal = "no"
        await #expect(throws: ActionError("no")) { try await m.switchPolicy("1/Work", to: .off) }
        await #expect(throws: ActionError.self) { try await m.switchPolicy("1/Bank", to: .off) }
        await #expect(throws: ActionError.self) { try await m.policyWorks("1/Bank") }
        await #expect(throws: ActionError.self) { try await m.runProfile("1/Bank") }
        #expect(m.config.policies[0].enabled)
    }

    @Test func picksAProfile() async throws {
        let m = FakeModel()
        withProfiles(m)
        #expect(try await m.runProfile("1/Home") == "Home")
        #expect(m.config.profilePick == 1)
        #expect(try await m.runProfile(nil) == nil)
        #expect(m.config.profilePick == nil)
    }

    @Test func waitsUntilTheTunnelIsBack() async throws {
        let m = FakeModel()
        m.tunnelStates = [FakeModel.up, FakeModel.down("restarting"), FakeModel.down("restarting"), FakeModel.up]
        let end = try await m.reconnect(tunnel: "tokyo", looks: 5, pause: {})
        #expect(end.yes && end.text == "“Tokyo” is connected again.")
        #expect(m.restarted == ["tokyo"])
    }

    @Test func saysHowASlowOrBrokenTunnelEnded() async throws {
        let slow = FakeModel()
        slow.tunnelStates = [FakeModel.down("restarting")]
        #expect(try await slow.reconnect(tunnel: "tokyo", looks: 2, pause: {}).yes == false)
        let broken = FakeModel()
        broken.tunnelStates = [FakeModel.down("no answer")]
        await #expect(throws: ActionError("“Tokyo” did not connect: no answer")) {
            try await broken.reconnect(tunnel: "tokyo", looks: 2, pause: {})
        }
        let off = FakeModel(routing: false)
        await #expect(throws: ActionError.self) { try await off.reconnect(tunnel: "tokyo", looks: 2, pause: {}) }
        #expect(off.restarted.isEmpty)
    }

    @Test func tellsWhetherATunnelIsConnected() async throws {
        let m = FakeModel()
        #expect(try await m.tunnelWorks("tokyo").text == "“Tokyo” is not connected: no policy uses it now.")
        m.tunnelStates = [FakeModel.up]
        #expect(try await m.tunnelWorks("tokyo").yes)
        m.tunnelStates = [FakeModel.down("no answer")]
        #expect(try await m.tunnelWorks("tokyo").yes == false)
        await #expect(throws: ActionError.self) { try await m.tunnelWorks("gone") }
    }
}
