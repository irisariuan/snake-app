import Foundation
import Testing
@testable import SnakeKit

@MainActor
private final class Settings: ActionModel {
    var config = ClientConfig()
    var broken = false
    var memory: FocusProfile?

    init() {
        config.profiles = [Profile(id: 1, name: "Everyday"), Profile(id: 2, name: "Work"), Profile(id: 3, name: "Sleep")]
    }

    func actionState() async throws -> ActionState {
        let json = #"{"version":"t","mode":"isolated","interface":"","tunnels":[],"stats":{"Direct":0,"Tunnel":0,"Blocked":0,"Failed":0,"DNS":0}}"#
        return ActionState(routing: true, status: try GoTime.decoder().decode(HelperStatus.self, from: Data(json.utf8)))
    }
    func actionSettings() async throws -> ClientConfig { config }
    func actionRestart(tunnel id: String) async throws -> HelperStatus { try await actionState().status }
    func change(_ edit: (inout ClientConfig) throws -> Void) async throws -> String? {
        if broken { return "no answer" }
        try edit(&config)
        return nil
    }

    /// As the system tells it: a profile, or nil when the Focus ends.
    func focus(_ wish: String?) async throws {
        try await focusChanged(to: wish, memory: memory) { memory = $0 }
    }
    func look(_ now: String?) async throws {
        try await focusLooked(now, memory: memory) { memory = $0 }
    }
}

@MainActor
@Suite struct FocusProfileTests {
    @Test func goesBackWhenTheFocusEnds() async throws {
        for before in [nil, 1] {
            let m = Settings()
            m.config.profilePick = before
            try await m.focus("2/Work")
            #expect(m.config.profilePick == 2)
            // The next Focus starts before the first one ended.
            try await m.focus("3/Sleep")
            #expect(m.config.profilePick == 3)
            try await m.focus(nil)
            #expect(m.config.profilePick == before && m.memory == nil)
        }
    }

    @Test func automaticallyIsAChoiceToo() async throws {
        let m = Settings()
        m.config.profilePick = 1
        try await m.focus(ClientConfig.automaticPick)
        #expect(m.config.profilePick == nil)
        try await m.focus(nil)
        #expect(m.config.profilePick == 1)
    }

    @Test func aPickDuringTheFocusStays() async throws {
        let m = Settings()
        try await m.focus("2/Work")
        m.config.profilePick = 1
        try await m.look("2/Work")
        #expect(m.config.profilePick == 1)
        try await m.focus(nil)
        #expect(m.config.profilePick == 1 && m.memory == nil)
        // And is what the next Focus goes back to.
        try await m.focus("2/Work")
        m.config.profilePick = 3
        try await m.focus("1/Everyday")
        try await m.focus(nil)
        #expect(m.config.profilePick == 3)
    }

    @Test func profilesRenamedOrDeletedMeanwhile() async throws {
        let m = Settings()
        m.config.profilePick = 1
        try await m.focus("2/Work")
        m.config.profiles[0].name = "Every Day"
        m.config.profiles[1].name = "Office"
        try await m.focus(nil)
        #expect(m.config.profilePick == 1)
        try await m.focus("3/Sleep")
        m.config.profiles.removeFirst()
        try await m.focus(nil)
        #expect(m.config.profilePick == nil)
        // One that is gone when the Focus starts changes nothing.
        m.config.profilePick = 2
        await #expect(throws: ActionError.self) { try await m.focus("1/Everyday") }
        #expect(m.config.profilePick == 2 && m.memory == nil)
    }

    @Test func aSaveThatFailedIsTriedAgain() async throws {
        let m = Settings()
        try await m.focus("2/Work")
        m.broken = true
        await #expect(throws: (any Error).self) { try await m.focus(nil) }
        #expect(m.memory != nil)
        m.broken = false
        try await m.focus(nil)
        #expect(m.config.profilePick == nil && m.memory == nil)
    }

    @Test func looksForAChangeNobodyToldAbout() async throws {
        let m = Settings()
        m.config.profilePick = 1
        try await m.look(nil)
        #expect(m.config.profilePick == 1 && m.memory == nil)
        try await m.look("2/Work")
        #expect(m.config.profilePick == 2)
        try await m.look(nil)
        #expect(m.config.profilePick == 1 && m.memory == nil)
        // Told about, but the system does not name it: that is no end.
        try await m.focus("2/Work")
        try await m.look(nil)
        #expect(m.config.profilePick == 2)
        try await m.look("2/Work")
        try await m.look(nil)
        #expect(m.config.profilePick == 1)
    }
}
