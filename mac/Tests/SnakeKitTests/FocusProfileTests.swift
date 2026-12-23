import Foundation
import Testing
@testable import SnakeKit

@MainActor
private final class Settings: ActionModel {
    var config = ClientConfig()
    var broken = false
    /// The answer is lost, but the change was made.
    var lands = false
    /// What the app keeps between two runs.
    var stored: Data?
    lazy var focus = FocusProfiles(model: self, stored: stored) { [unowned self] in stored = $0 }

    init() {
        config.profiles = [Profile(id: 1, name: "Everyday"), Profile(id: 2, name: "Work"), Profile(id: 3, name: "Sleep")]
    }

    /// The helper does not answer at all.
    var down = false

    func actionState() async throws -> ActionState {
        if down { throw ActionError("down") }
        let json = #"{"version":"t","mode":"isolated","interface":"","tunnels":[],"stats":{"Direct":0,"Tunnel":0,"Blocked":0,"Failed":0,"DNS":0}}"#
        return ActionState(routing: true, status: try GoTime.decoder().decode(HelperStatus.self, from: Data(json.utf8)))
    }
    func actionSettings() async throws -> ClientConfig { config }
    func actionRestart(tunnel id: String) async throws -> HelperStatus { try await actionState().status }
    func change(_ edit: (inout ClientConfig) throws -> Void) async throws -> String? {
        var c = config
        try edit(&c)
        if !broken || lands { config = c }
        return broken ? "no answer" : nil
    }

    func reopen() { focus = FocusProfiles(model: self, stored: stored) { [unowned self] in stored = $0 } }
}

@MainActor
@Suite struct FocusProfileTests {
    @Test func goesBackWhenTheFocusEnds() async throws {
        for before in [nil, 1] {
            let m = Settings()
            m.config.profilePick = before
            try await m.focus.changed(to: "2/Work")
            #expect(m.config.profilePick == 2)
            // The next Focus starts before the first one ended.
            try await m.focus.changed(to: "3/Sleep")
            #expect(m.config.profilePick == 3)
            m.reopen()
            try await m.focus.changed(to: nil)
            #expect(m.config.profilePick == before && m.stored == nil)
        }
    }

    @Test func automaticallyIsAChoiceToo() async throws {
        let m = Settings()
        m.config.profilePick = 1
        try await m.focus.changed(to: ClientConfig.automaticPick)
        #expect(m.config.profilePick == nil)
        try await m.focus.changed(to: nil)
        #expect(m.config.profilePick == 1)
    }

    @Test func aPickDuringTheFocusStays() async throws {
        let m = Settings()
        try await m.focus.changed(to: "2/Work")
        m.config.profilePick = 1
        try await m.focus.looked("2/Work")
        #expect(m.config.profilePick == 1)
        try await m.focus.changed(to: nil)
        #expect(m.config.profilePick == 1 && m.stored == nil)
        // And is what the next Focus goes back to.
        try await m.focus.changed(to: "2/Work")
        m.config.profilePick = 3
        try await m.focus.changed(to: "1/Everyday")
        try await m.focus.changed(to: nil)
        #expect(m.config.profilePick == 3)
    }

    @Test func profilesRenamedOrDeletedMeanwhile() async throws {
        let m = Settings()
        m.config.profilePick = 1
        try await m.focus.changed(to: "2/Work")
        m.config.profiles[1].name = "Office"
        try await m.focus.changed(to: nil)
        #expect(m.config.profilePick == 1)
        // A new profile that took the number is not the one from before.
        try await m.focus.changed(to: "3/Sleep")
        m.config.profiles[0].name = "Guest"
        try await m.focus.changed(to: nil)
        #expect(m.config.profilePick == nil)
        // One that is gone when the Focus starts changes nothing.
        m.config.profilePick = 2
        await #expect(throws: ActionError.self) { try await m.focus.changed(to: "1/Everyday") }
        #expect(m.config.profilePick == 2 && m.stored == nil)
    }

    @Test func aStartThatFailedIsTriedAgain() async throws {
        for (lands, reopened) in [(false, false), (false, true), (true, false), (true, true)] {
            let m = Settings()
            m.config.profilePick = 1
            (m.broken, m.lands) = (true, lands)
            await #expect(throws: (any Error).self) { try await m.focus.changed(to: "2/Work") }
            m.broken = false
            if reopened { m.reopen() }
            try await m.focus.looked("2/Work")
            #expect(m.config.profilePick == 2)
            try await m.focus.changed(to: nil)
            #expect(m.config.profilePick == 1 && m.stored == nil)
        }
        // Not over a profile picked by hand since.
        let m = Settings()
        m.broken = true
        await #expect(throws: (any Error).self) { try await m.focus.changed(to: "2/Work") }
        m.broken = false
        m.config.profilePick = 3
        try await m.focus.looked("2/Work")
        #expect(m.config.profilePick == 3)
    }

    @Test func anEndThatFailedIsTriedAgain() async throws {
        for named in ["2/Work", nil] {
            let m = Settings()
            m.config.profilePick = 1
            try await m.focus.changed(to: "2/Work")
            m.broken = true
            await #expect(throws: (any Error).self) { try await m.focus.changed(to: nil) }
            #expect(m.config.profilePick == 2)
            m.broken = false
            m.reopen()
            try await m.focus.looked(named)
            #expect(m.config.profilePick == 1 && m.stored == nil)
        }
        let m = Settings()
        try await m.focus.changed(to: "2/Work")
        m.broken = true
        await #expect(throws: (any Error).self) { try await m.focus.changed(to: nil) }
        m.broken = false
        try await m.focus.lookFailed()
        #expect(m.config.profilePick == nil && m.stored == nil)
    }

    @Test func looksForAChangeNobodyToldAbout() async throws {
        let m = Settings()
        m.config.profilePick = 1
        try await m.focus.looked(nil)
        #expect(m.config.profilePick == 1 && m.stored == nil)
        try await m.focus.looked("2/Work")
        #expect(m.config.profilePick == 2)
        try await m.focus.looked("3/Sleep")
        #expect(m.config.profilePick == 3)
        try await m.focus.looked(nil)
        #expect(m.config.profilePick == 1 && m.stored == nil)
        // Told about, but the system does not name it: that is no end.
        try await m.focus.changed(to: "2/Work")
        try await m.focus.looked(nil)
        #expect(m.config.profilePick == 2)
        try await m.focus.looked("2/Work")
        // Still named a moment after the end: that is no new start.
        try await m.focus.changed(to: nil)
        try await m.focus.looked("2/Work")
        #expect(m.config.profilePick == 1)
        try await m.focus.looked(nil)
        try await m.focus.looked("2/Work")
        #expect(m.config.profilePick == 2)
    }

    @Test func theNextFocusAfterAnEndThatFailed() async throws {
        for told in [false, true] {
            let m = Settings()
            m.config.profilePick = 1
            try await m.focus.changed(to: "2/Work")
            m.down = true
            await #expect(throws: (any Error).self) { try await m.focus.changed(to: nil) }
            if told { await #expect(throws: (any Error).self) { try await m.focus.changed(to: "3/Sleep") } }
            m.down = false
            try await m.focus.looked("3/Sleep")
            #expect(m.config.profilePick == 3)
            try await m.focus.looked(nil)
            #expect(m.config.profilePick == 1 && m.stored == nil)
        }
    }

    @Test func aStartTheHelperNeverHeardOf() async throws {
        let m = Settings()
        m.config.profilePick = 1
        for answer in [0, 1] {
            m.down = true
            await #expect(throws: (any Error).self) { try await m.focus.changed(to: "2/Work") }
            m.down = false
            if answer == 0 { try await m.focus.lookFailed() } else { try await m.focus.looked(nil) }
            #expect(m.config.profilePick == 2)
            try await m.focus.changed(to: nil)
            #expect(m.config.profilePick == 1)
        }
        // From an earlier run of the app, it takes the system's word.
        m.broken = true
        await #expect(throws: (any Error).self) { try await m.focus.changed(to: "2/Work") }
        m.broken = false
        m.reopen()
        try await m.focus.lookFailed()
        #expect(m.config.profilePick == 1)
    }

    @Test func theFocusFromBeforeNamedALittleLonger() async throws {
        let m = Settings()
        try await m.focus.changed(to: "2/Work")
        try await m.focus.looked("2/Work")
        try await m.focus.changed(to: "3/Sleep")
        try await m.focus.looked("2/Work")
        #expect(m.config.profilePick == 3)
        // Twice: it is back.
        try await m.focus.looked("2/Work")
        #expect(m.config.profilePick == 2)
        try await m.focus.looked(nil)
        #expect(m.config.profilePick == nil && m.stored == nil)
    }
}
