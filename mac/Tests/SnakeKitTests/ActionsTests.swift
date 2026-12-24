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
    var restartSays = FakeModel.down("restarting")
    /// What a save waits for, and whether it is written before that.
    var held: Gate?
    var writesFirst = true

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
    static let again = up.replacingOccurrences(of: "T10:00", with: "T11:00")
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
        if let held {
            if writesFirst { config = c }
            await held.wait()
        }
        if let refusal { return refusal }
        config = c
        return nil
    }

    func actionRestart(tunnel id: String) async throws -> HelperStatus {
        restarted.append(id)
        return Self.status("", tunnels: restartSays)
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
        // Another one of the same name is not it either.
        c.policies.append(Policy(id: 8, name: "Work"))
        #expect(c.policy(reference: work) == nil)
        #expect(c.policy(reference: "8/Work")?.id == 8)
        // A bare number is an old profile's, never a policy's.
        #expect(c.policy(reference: "1") == nil)
    }

    @Test func anIdentityFindsAPolicyAfterARename() {
        var c = FakeModel().config
        let older = c.reference(of: c.policies[0])
        c.policies[0].uid = "u1"
        // Saved before it had an identity.
        #expect(c.policy(reference: older)?.id == 1)
        let work = c.reference(of: c.policies[0])
        c.policies[0].name = "Office ~/2"
        #expect(c.policy(reference: work)?.id == 1)
        #expect(c.policy(reference: c.reference(of: c.policies[0]))?.id == 1)
        #expect(ClientConfig.name(in: c.reference(of: c.policies[0])) == "Office ~/2")
        // Deleted, and a new policy took the number.
        c.policies[0] = Policy(id: 1, name: "Bank")
        c.policies[0].uid = "u2"
        #expect(c.policy(reference: work) == nil)
        // Joining devices gave it another identity.
        c.policies[0].name = "Work"
        #expect(c.policy(reference: work)?.id == 1)
    }

    @Test func anIdentityFindsAProfileAfterARename() {
        let m = FakeModel()
        withProfiles(m)
        m.config.profiles[0].uid = "p1"
        m.config.profiles[1].uid = "p2"
        let home = m.config.reference(of: m.config.profiles[0])
        // The names changed places.
        m.config.profiles[0].name = "Away"
        m.config.profiles[1].name = "Home"
        #expect(m.config.profile(reference: home)?.id == 1)
        #expect(m.config.profile(reference: "1/Home")?.id == 2)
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
        m.state.status = FakeModel.status(#","home":{"state":"away","policies":[],"missing":[]}"#)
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
        #expect(try await off.policyWorks("1/Work") == ActionAnswer(yes: false, text: "“Work” has no effect now: Snake is off."))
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

    @Test func doesNotGuessTheProfile() async {
        // Off, or on but not looked yet: at home another profile may run.
        for (routing, mode) in [(false, Mode.connected), (false, Mode.isolated), (true, Mode.connected), (true, Mode.isolated)] {
            let home = routing ? #""state":"away","checked":"0001-01-01T00:00:00Z""# : #""state":"off","checked":"0001-01-01T00:00:00Z""#
            let m = FakeModel(routing: routing, extra: #","home":{"policies":[],"missing":[],"# + home + "}")
            withProfiles(m)
            m.config.mode = mode
            #expect(!m.state.knowsPlace(for: m.config))
            if !routing { await #expect(throws: ActionError.self) { try await m.switchPolicy("1/Work", to: .off) } }
            #expect(m.saves == 0)
            m.config.profilePick = 1
            #expect(m.state.knowsPlace(for: m.config))
        }
        let looked = FakeModel(extra: #","home":{"state":"away","checked":"2026-12-23T10:00:00.123456789Z","policies":[],"missing":[]}"#)
        withProfiles(looked)
        #expect(looked.state.knowsPlace(for: looked.config))
    }

    @Test func aSlowSaveThatWasWrittenIsDone() async throws {
        let m = FakeModel()
        let held = Gate()
        defer { held.open() }
        m.held = held
        let done = try await m.switchPolicy("1/Work", to: .off, seconds: 0.05)
        #expect(!done.on && done.connecting)
        #expect(m.config.policies[0].enabled == false)
        let lost = FakeModel()
        (lost.held, lost.writesFirst) = (held, false)
        await #expect(throws: ActionError("This may not have been saved.")) {
            try await lost.switchPolicy("1/Work", to: .off, seconds: 0.05)
        }
    }

    @Test func saysWhenAPolicyThatIsOnGoesOutDirectly() async throws {
        let m = FakeModel(extra: #","policies":[{"id":1,"state":"direct","text":"Not tunnelled"}]"#)
        #expect(try await m.policyWorks("1/Work") == ActionAnswer(yes: true, text: "“Work” is on. Not tunnelled"))
    }

    @Test func waitsUntilTheTunnelIsBack() async throws {
        let m = FakeModel()
        m.tunnelStates = [FakeModel.up, FakeModel.down("restarting"), FakeModel.down("starting"), FakeModel.up]
        let end = try await m.reconnect(tunnel: "tokyo", seconds: 5, clock: WaitingClock())
        #expect(end.yes && end.text == "“Tokyo” is connected again.")
        #expect(m.restarted == ["tokyo"])
    }

    @Test func theOldSessionIsNotTakenForTheNewOne() async throws {
        let m = FakeModel()
        (m.tunnelStates, m.restartSays) = ([FakeModel.up], FakeModel.up)
        #expect(try await m.reconnect(tunnel: "tokyo", seconds: 5, clock: WaitingClock()).yes == false)
        // Its restart was so quick that no reading saw it closed.
        let quick = FakeModel()
        (quick.tunnelStates, quick.restartSays) = ([FakeModel.up, FakeModel.up, FakeModel.again], FakeModel.up)
        #expect(try await quick.reconnect(tunnel: "tokyo", seconds: 5, clock: WaitingClock()).yes)
    }

    @Test func saysHowASlowOrBrokenTunnelEnded() async throws {
        for word in ["restarting", "starting"] {
            let slow = FakeModel()
            slow.tunnelStates = [FakeModel.down(word)]
            #expect(try await slow.reconnect(tunnel: "tokyo", seconds: 5, clock: WaitingClock()).yes == false)
        }
        let broken = FakeModel()
        broken.tunnelStates = [FakeModel.down("no answer")]
        await #expect(throws: ActionError("“Tokyo” did not connect: no answer")) {
            try await broken.reconnect(tunnel: "tokyo", seconds: 5, clock: WaitingClock())
        }
        let off = FakeModel(routing: false)
        await #expect(throws: ActionError.self) { try await off.reconnect(tunnel: "tokyo") }
        #expect(off.restarted.isEmpty)
    }

    @Test func tellsWhetherATunnelIsConnected() async throws {
        let m = FakeModel()
        // The helper lists the tunnels no policy uses too.
        m.tunnelStates = [#"{"id":"tokyo","name":"Tokyo","type":"wireguard","running":false,"rx":0,"tx":0}"#]
        #expect(try await m.tunnelWorks("tokyo").text == "“Tokyo” is not connected: no policy uses it now.")
        m.tunnelStates = [FakeModel.up]
        #expect(try await m.tunnelWorks("tokyo").yes)
        m.tunnelStates = [FakeModel.down("no answer")]
        #expect(try await m.tunnelWorks("tokyo").yes == false)
        // Its server died: an old handshake proves nothing.
        m.tunnelStates = [FakeModel.up.dropLast() + #","health":{"checked":"2026-12-23T11:00:00Z","ok":false,"down":true,"error":"timeout"}}"#]
        #expect(try await m.tunnelWorks("tokyo").text == "“Tokyo” is not connected: Nothing answers through it: timeout")
        await #expect(throws: ActionError.self) { try await m.tunnelWorks("gone") }
    }
}
