import Testing
@testable import SnakeMobile

@MainActor
private final class Log {
    var lines: [String] = []
    var running = 0
    var most = 0
    /// Steps handed to the line so far.
    var asked = 0

    /// Lets the other tasks run until `asked` steps were handed over.
    /// (One `Task.yield()` is not promised to be enough.)
    func untilAsked(_ count: Int) async {
        while asked < count { await Task.yield() }
    }

    /// A step that takes `pauses` turns of the main actor.
    func step(_ name: String, pauses: Int) async {
        running += 1
        most = max(most, running)
        lines.append("\(name) begins")
        for _ in 0..<pauses { await Task.yield() }
        lines.append("\(name) ends")
        running -= 1
    }
}

private struct Refused: Error {}

@MainActor
@Suite struct TurnsTests {
    @Test func aStepAskedForMeanwhileWaitsForTheOneRunning() async {
        let turns = Turns()
        let log = Log()
        let write = Task {
            log.asked += 1
            await turns.run { await log.step("write", pauses: 5) }
        }
        await log.untilAsked(1)
        // The write is under way: the read must not run beside it.
        let read = Task { await turns.run { await log.step("read", pauses: 0) } }
        await write.value
        await read.value
        #expect(log.lines == ["write begins", "write ends", "read begins", "read ends"])
        #expect(log.most == 1)
    }

    @Test func stepsRunInTheOrderAsked() async {
        let turns = Turns()
        let log = Log()
        var tasks: [Task<Void, Never>] = []
        for i in 0..<20 {
            tasks.append(Task {
                // Nothing lets another task in between this line and
                // the step's place in the line.
                log.asked += 1
                await turns.run { await log.step("\(i)", pauses: (i * 7) % 4) }
            })
            // Each one has asked before the next is made.
            await log.untilAsked(i + 1)
        }
        for t in tasks { await t.value }
        #expect(log.most == 1)
        #expect(log.lines == (0..<20).flatMap { ["\($0) begins", "\($0) ends"] })
    }

    @Test func aStepThatThrowsEndsItsTurn() async {
        let turns = Turns()
        let log = Log()
        let failing = Task {
            log.asked += 1
            try await turns.run {
                await log.step("first", pauses: 3)
                throw Refused()
            }
        }
        await log.untilAsked(1)
        let next = Task { await turns.run { await log.step("second", pauses: 0) } }
        await #expect(throws: Refused.self) { try await failing.value }
        await next.value
        // And the line is free again afterwards.
        let got = await turns.run { 7 }
        #expect(got == 7)
        #expect(log.lines == ["first begins", "first ends", "second begins", "second ends"])
    }

    @Test func givesBackWhatTheStepGives() async {
        let turns = Turns()
        let a = await turns.run { "a" }
        let b: Int? = await turns.run { nil }
        #expect(a == "a")
        #expect(b == nil)
    }
}
