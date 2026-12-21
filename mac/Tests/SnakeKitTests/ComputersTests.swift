import Foundation
import Testing

@testable import SnakeKit

@Suite struct ComputersTests {
    @Test func readsTheHelpersAnswers() throws {
        let list = try GoTime.decoder().decode([Computer].self, from: Data(#"[{"id":"a1","name":"Studio","addr":"192.168.1.5:7446","added":"2026-12-21T10:00:00Z"}]"#.utf8))
        #expect(list == [Computer(id: "a1", name: "Studio", addr: "192.168.1.5:7446")])
        let paired = try GoTime.decoder().decode(ComputerPaired.self, from: Data(#"{"id":"a1","name":"Studio","addr":"x:1","added":"2026-12-21T10:00:00Z"}"#.utf8))
        #expect(paired.computer?.name == "Studio" && paired.error == nil)
        let no = try GoTime.decoder().decode(ComputerPaired.self, from: Data(#"{"error":"the icons differed"}"#.utf8))
        #expect(no.computer == nil && no.error == "the icons differed")
        #expect(throws: (any Error).self) { try JSONDecoder().decode(ComputerPaired.self, from: Data("{}".utf8)) }
        let c = try GoTime.decoder().decode(ControlView.self, from: Data(#"{"on":true,"port":7446,"controllers":[{"name":"Phone","pin":"p","added":"2026-12-21T10:00:00Z"}],"status":{"on":true,"running":false,"error":"in use","port":7446,"seen":[]}}"#.utf8))
        #expect(c.on && c.controllers.map(\.name) == ["Phone"] && c.status.error == "in use" && c.fileError == nil)
        let empty = try GoTime.decoder().decode(ControlView.self, from: Data(#"{"on":false,"port":7446,"controllers":null,"status":{"on":false,"running":false}}"#.utf8))
        #expect(empty.controllers.isEmpty)
        let p = try JSONDecoder().decode([PolicySwitch].self, from: Data(#"[{"id":1,"name":"Work","on":true,"text":"Not tunnelled"},{"id":2,"name":"B","on":true,"folder_off":true,"text":"Off"}]"#.utf8))
        #expect(p[0].detail == "Not tunnelled" && p[1].detail == "Its folder is off")
    }

    /// Just switched, the words are still about the other position.
    @Test func aSwitchedPolicySaysSo() {
        #expect(PolicySwitch(id: 1, name: "A", on: true, text: "Off").detail == "Turning on…")
        #expect(PolicySwitch(id: 1, name: "A", on: false, text: "Blocked").detail == "Off")
        #expect(PolicySwitch(id: 1, name: "A", on: false, text: "Off").detail == "Off")
    }

    /// Every call for a computer goes to that computer, never here.
    @Test func callsForAComputer() {
        let here = HelperClient.route("/v1/server", timeout: 15, computer: nil)
        #expect(here.target == "/v1/server" && here.timeout == 15)
        let there = HelperClient.route("/v1/server/pair/x/answer", timeout: 15, computer: "a/1")
        #expect(there.target == "/v1/remote/a%2F1/server/pair/x/answer" && there.timeout == 25)
    }

    @Test func addresses() {
        #expect(Snakey.controlTarget(in: " snake-control:192.168.1.5:7445 ") == "snake-control:192.168.1.5:7445")
        #expect(Snakey.controlTarget(in: "192.168.1.5") == "192.168.1.5")
        #expect(Snakey.controlTarget(in: "a b") == nil)
        #expect(Snakey.pairTarget(in: "x snakey-pair:h:1 y") == "snakey-pair:h:1")
    }

    @Test func demoAnswersForItsComputers() async throws {
        let h = DemoHelper()
        let was = try await h.policies()
        let now = try await h.setPolicy(was[0].id, on: !was[0].on)
        #expect(now[0].on != was[0].on && now.count == was.count)
        #expect(try await h.removeComputer("studio").map(\.id) == ["nas"])
        #expect(try await h.removeController("iPhone").controllers.isEmpty)
    }
}

@MainActor @Suite struct EditLineTests {
    actor Far {
        var value = [1, 2, 3]
        var refuses = false
        func refuse(_ on: Bool = true) { refuses = on }
        func read() throws -> [Int] {
            if refuses { throw HelperError.refused("no") }
            return value
        }
        func remove(_ n: Int) throws -> [Int] {
            if refuses { throw HelperError.refused("no") }
            value.removeAll { $0 == n }
            return value
        }
        func set(_ v: [Int]) { value = v }
    }

    final class Screen { var value: [Int]? }

    private func line(_ far: Far, _ screen: Screen) -> EditLine<[Int]> {
        EditLine(show: { screen.value = $0 }, read: { await far.value })
    }

    @Test func showsAtOnceAndSends() async throws {
        let far = Far(), screen = Screen(), l = line(far, screen)
        try await l.refresh()
        #expect(screen.value == [1, 2, 3])
        l.add({ $0.removeAll { $0 == 1 } }, send: { try await far.remove(1) }, refused: { _, _ in Issue.record("refused") })
        l.add({ $0.removeAll { $0 == 3 } }, send: { try await far.remove(3) }, refused: { _, _ in Issue.record("refused") })
        #expect(screen.value == [2] && l.waiting == 2)
        await l.last?.value
        #expect(screen.value == [2] && l.waiting == 0)
        #expect(await far.value == [2])
    }

    @Test func aRefusedChangeGoesBack() async throws {
        let far = Far(), screen = Screen(), l = line(far, screen)
        try await l.refresh()
        await far.refuse()
        var why: String?
        l.add({ $0.removeAll { $0 == 1 } }, send: { try await far.remove(1) }, refused: { why = $1 ? $0.localizedDescription : nil })
        #expect(screen.value == [2, 3])
        await l.last?.value
        #expect(screen.value == [1, 2, 3] && why == "no")
    }

    /// A reading asked for before a change does not undo it on screen.
    @Test func anOlderReadingDoesNotShow() async throws {
        let far = Far(), screen = Screen()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let slow = EditLine<[Int]>(show: { screen.value = $0 }, read: {
            let v = await far.value
            for await _ in gate { break }
            return v
        })
        let reading = Task { try await slow.refresh() }
        await Task.yield()
        slow.took([9])
        open.yield()
        open.finish()
        try await reading.value
        #expect(screen.value == [9])
    }

    @Test func aFailedReadingClearsTheScreen() async {
        let screen = Screen()
        let l = EditLine<[Int]>(show: { screen.value = $0 }, read: { throw HelperError.refused("gone") })
        l.took([1])
        await #expect(throws: HelperError.refused("gone")) { try await l.refresh() }
        #expect(screen.value == nil)
    }

    /// Its answer was lost, but the change is there.
    @Test func aChangeThatWasMadeIsNotRefused() async throws {
        let far = Far(), screen = Screen(), l = line(far, screen)
        try await l.refresh()
        l.add({ $0.removeAll { $0 == 1 } }, send: {
            _ = try await far.remove(1)
            throw HelperError.refused("lost")
        }, refused: { _, _ in Issue.record("refused") })
        await l.last?.value
        #expect(screen.value == [2, 3])
    }

    /// A few lost readings do not clear the screen of a computer.
    @Test func patience() async throws {
        let far = Far(), screen = Screen()
        let l = EditLine<[Int]>(show: { screen.value = $0 }, read: { try await far.read() }, patience: 2)
        await far.refuse()
        await #expect(throws: (any Error).self) { try await l.refresh() }
        await far.refuse(false)
        try await l.refresh()
        await far.refuse()
        try await l.refresh()
        try await l.refresh()
        #expect(screen.value == [1, 2, 3])
        await #expect(throws: (any Error).self) { try await l.refresh() }
        #expect(screen.value == nil)
    }

    @Test func callsSentAgainAtAQuit() {
        #expect(QuitSave.sending([], until: .now() + 5) == .done)
        #expect(QuitSave.sending([{}, { throw HelperError.refused("a") }, { throw HelperError.refused("b") }], until: .now() + 5) == .refused("a"))
        #expect(QuitSave.sending([{ try await Task.sleep(for: .seconds(2)) }], until: .now() + 0.05) == .unanswered)
        #expect(QuitSave.done.at("“Studio”") == .done)
        #expect(QuitSave.refused("no").at("“Studio”") == .told("On “Studio”: the last change was not made. no"))
    }

    @Test func quittingSendsWhatWaits() async throws {
        let far = Far(), screen = Screen(), l = line(far, screen)
        try await l.refresh()
        l.add({ $0.removeAll { $0 == 2 } }, send: { try await far.remove(2) }, refused: { _, _ in })
        #expect(l.sendHeld(until: .now() + 5) == .done)
        #expect(await far.value == [1, 3])
        await l.last?.value
        await far.refuse()
        // Refused, but it is as wanted already; then one that is not.
        l.add({ $0.removeAll { $0 == 2 } }, send: { try await far.remove(2) }, refused: { _, _ in })
        #expect(l.sendHeld(until: .now() + 5) == .done)
        l.add({ $0.removeAll { $0 == 3 } }, send: { try await far.remove(3) }, refused: { _, _ in })
        #expect(l.sendHeld(until: .now() + 5) == .refused("no"))
        await l.last?.value
    }
}
