import Testing

@testable import SnakeKit

@Suite struct SaveLines {
    /// An older save's answer must not replace a newer change on screen.
    @Test func onlyTheNewestChangeTakesTheHelpersAnswer() {
        var line = SaveLine()
        let first = line.show()
        #expect(line.isNewest(first))
        let second = line.show()
        #expect(!line.isNewest(first))
        #expect(line.isNewest(second))
        #expect(!line.isUndone(first) && !line.isUndone(second))
    }

    /// A refusal undoes the changes made on top of the refused one:
    /// they are not sent, and the refusal says how many they were.
    @Test func aRefusalUndoesTheChangesMadeAfterIt() {
        var line = SaveLine()
        let first = line.show()
        let second = line.show()
        let third = line.show()
        #expect(line.refuse(first) == 2)
        #expect(line.isUndone(second))
        #expect(line.isUndone(third))
        // A change made after the screen went back is sent as usual.
        let fourth = line.show()
        #expect(!line.isUndone(fourth))
        #expect(line.isNewest(fourth))
    }

    /// Changes the helper took before the refused one stay taken.
    @Test func aRefusalCountsOnlyLaterChanges() {
        var line = SaveLine()
        let first = line.show()
        let second = line.show()
        #expect(!line.isUndone(first))
        #expect(line.refuse(second) == 0)
        // Two refusals in a row: the second one's later changes only.
        let third = line.show()
        let fourth = line.show()
        #expect(line.refuse(third) == 1)
        #expect(line.isUndone(fourth))
    }

    @Test func refusalWords() {
        #expect(SaveLine.alsoUndone(0) == "")
        #expect(SaveLine.alsoUndone(1) == " The change made after it was undone too.")
        #expect(SaveLine.alsoUndone(3) == " The 3 changes made after it were undone too.")
    }
}

/// A screen and a helper for SaveQueue: configurations are lists of
/// words, and the helper refuses every list that holds a refused word.
@MainActor
final class FarEnd {
    struct Refusal: Error { let word: String }
    struct Down: Error {}

    var screen: [String] = []
    var has: [String] = []
    var refused: Set<String> = []
    /// The app has just started: its screen shows nothing read from the
    /// helper yet (set before the queue is first used).
    var unread = false
    /// Every configuration that reached the helper, in order.
    var sent: [[String]] = []
    /// The helper's answers the screen was given (the saved word counts).
    var answers: [Int] = []
    /// The helper cannot be asked what it has.
    var down = false
    /// The helper takes a save, and its answer does not arrive.
    var loseAnswers = false
    /// How often the queue said the screen may not show what the helper has.
    var unsure = 0
    /// Whether what the helper has is what was sent.
    var held: ([String], [String]) -> Bool = { $0 == $1 }
    /// Saves, and readings of what the helper has, wait for `go()`.
    var holdSaves = false
    var holdReads = false
    private var calls: [CheckedContinuation<Void, Never>] = []

    /// Lets the oldest waiting call through.
    func go() {
        if !calls.isEmpty { calls.removeFirst().resume() }
    }

    var waitingCalls: Int { calls.count }

    private func wait(_ hold: Bool) async {
        if hold { await withCheckedContinuation { calls.append($0) } }
    }

    lazy var queue = SaveQueue<[String], Int>(
        shown: { self.screen },
        show: { self.screen = $0 },
        send: { new in
            self.sent.append(new)
            await self.wait(self.holdSaves)
            if let word = new.first(where: self.refused.contains) { throw Refusal(word: word) }
            self.has = new
            if self.loseAnswers { throw Down() }
            return new.count
        },
        took: { self.answers.append($0) },
        saved: {
            await self.wait(self.holdReads)
            if self.down { throw Down() }
            return self.has
        },
        unsure: { self.unsure += 1 },
        explain: { ($0 as? Refusal).map { "no \($0.word)" } ?? "down" },
        holds: { self.held($0, $1) },
        read: !unread)

    /// Lets the queue run until `ready` holds.
    func until(_ ready: () -> Bool) async {
        for _ in 0..<10_000 where !ready() { await Task.yield() }
    }
}

@MainActor
@Suite struct SaveQueues {
    typealias Outcome = SaveQueue<[String], Int>.Outcome

    /// The helper took the change and only the answer was lost: it is
    /// not told as undone, and the change made after it goes on.
    @Test func aLostAnswerIsNoRefusal() async {
        let far = FarEnd()
        far.loseAnswers = true
        #expect(await far.queue.save(["a"]) == nil)
        #expect(far.screen == ["a"])
        far.holdSaves = true
        far.queue.add(["b"])
        far.queue.add(["b", "c"])
        await far.until { far.waitingCalls == 1 }
        far.holdSaves = false
        far.go()
        await far.queue.last?.value
        #expect(far.sent == [["a"], ["b"], ["b", "c"]])
        #expect(far.screen == ["b", "c"])
    }

    /// What the helper changes by itself waits for the saves before it,
    /// and the saves after it wait for it: a save sent late would bring
    /// back what it took away.
    @Test func aChangeOfTheHelpersTakesItsTurn() async {
        let far = FarEnd()
        far.has = ["a", "followed"]
        far.screen = far.has
        far.holdSaves = true
        far.held = { $0 == $1 }
        far.queue.add(["a", "followed", "b"])
        async let end = far.queue.run({ $0.removeAll { $0 == "followed" } }) { @MainActor _ in
            #expect(far.sent.count == 1 && far.has.contains("b"))
            far.has.removeAll { $0 == "followed" }
        }
        await far.until { far.waitingCalls == 1 && !far.screen.contains("followed") }
        #expect(far.screen == ["a", "b"] && far.queue.waiting == 2)
        far.queue.add(["a", "b", "c"])
        far.go()
        await far.until { far.sent.count == 2 }
        #expect(await end == .made(note: nil))
        // The newer change stays on screen.
        #expect(far.screen == ["a", "b", "c"])
        far.go()
        await far.queue.last?.value
        #expect(far.has == ["a", "b", "c"] && far.queue.waiting == 0)
    }

    /// The saves behind it go on as made on it only when the helper has just
    /// what the screen showed: not when it put in something of its own.
    @Test func whatTheHelperPutsInIsNotSavedOver() async {
        let far = FarEnd()
        far.has = ["a"]
        far.screen = ["a"]
        var asked: [[String]] = []
        far.held = { asked.append($0); return $0 == $1 }
        #expect(await far.queue.run(nil) { _ in far.has.append("profile") } == .made(note: nil))
        #expect(asked == [["a", "profile"]] && far.screen == ["a", "profile"])
        // One made while the helper did it knew nothing of that: undone, and said.
        let end = await far.queue.run({ $0.removeAll { $0 == "a" } }) { @MainActor _ in
            far.queue.add(far.screen + ["switch"])
            far.has = ["moved"]
        }
        #expect(end == .made(note: SaveLine.alsoUndone(1).trimmingCharacters(in: .whitespaces)))
        await far.queue.last?.value
        #expect(far.screen == ["moved"] && far.has == ["moved"] && far.queue.waiting == 0)
    }

    /// Refused: the screen goes back, with what was changed since. One that
    /// showed nothing takes nothing with it. A word about a change that was
    /// made all the same is no refusal.
    @Test func aRefusedChangeOfTheHelpersIsUndone() async {
        let far = FarEnd()
        far.has = ["a"]
        far.screen = ["a"]
        #expect(await far.queue.run({ $0.append("x") }) { _ in throw FarEnd.Refusal(word: "x") } == .refused("no x", later: 0))
        #expect(far.screen == ["a"])
        #expect(await far.queue.run(nil) { _ in throw FarEnd.Refusal(word: "y") } == .refused("no y", later: 0))
        let end = await far.queue.run({ $0.append("z") }) { _ in
            far.has.append("z")
            throw FarEnd.Refusal(word: "but")
        }
        #expect(end == .made(note: "no but") && far.screen == ["a", "z"])
    }

    /// The bug this guards: the answer to an older save put its
    /// configuration back on screen, so a change made meanwhile vanished
    /// until its own save was through.
    @Test func aNewerChangeStaysOnScreenWhileAnOlderSaveEnds() async {
        let far = FarEnd()
        far.holdSaves = true
        far.queue.add(["a"])
        far.queue.add(["a", "b"])
        #expect(far.screen == ["a", "b"])
        await far.until { far.waitingCalls == 1 }
        far.go()
        // The first save is through and the second is at the helper.
        await far.until { far.sent.count == 2 }
        #expect(far.has == ["a"])
        #expect(far.screen == ["a", "b"])
        far.go()
        await far.queue.last?.value
        #expect(far.screen == ["a", "b"])
        #expect(far.has == ["a", "b"])
        #expect(far.sent == [["a"], ["a", "b"]])
        #expect(far.answers == [1, 2])
        #expect(far.queue.waiting == 0)
    }

    /// The bug this guards: after a refusal the next save in line still
    /// went out, and it carried the refused change with it.
    @Test func aRefusedChangeIsNotSentAgainWithTheNextOne() async {
        let far = FarEnd()
        far.has = ["start"]
        far.screen = ["start"]
        far.refused = ["a"]
        far.holdSaves = true
        var outcomes: [Outcome] = []
        far.queue.add(["start", "a"]) { outcomes.append($0) }
        far.queue.add(["start", "a", "b"]) { outcomes.append($0) }
        far.queue.add(["start", "a", "b", "c"]) { outcomes.append($0) }
        await far.until { far.waitingCalls == 1 }
        far.go()
        await far.queue.last?.value
        #expect(outcomes == [.refused("no a", later: 2), .undone, .undone])
        #expect(far.unsure == 0)
        #expect(far.sent == [["start", "a"]])
        #expect(far.screen == ["start"])
        #expect(far.has == ["start"])
        // A change made after the screen went back is saved as usual.
        far.holdSaves = false
        far.queue.add(["start", "d"]) { outcomes.append($0) }
        await far.queue.last?.value
        #expect(outcomes.last == .saved)
        #expect(far.has == ["start", "d"])
        #expect(far.screen == ["start", "d"])
    }

    /// A change made while the helper is asked what it has is made on
    /// top of the refused one too.
    @Test func aChangeMadeDuringTheReadBackIsUndoneToo() async {
        let far = FarEnd()
        far.refused = ["a"]
        far.holdReads = true
        var outcomes: [Outcome] = []
        far.queue.add(["a"]) { outcomes.append($0) }
        await far.until { far.waitingCalls == 1 }
        far.queue.add(["a", "x"]) { outcomes.append($0) }
        #expect(far.screen == ["a", "x"])
        far.go()
        await far.queue.last?.value
        #expect(outcomes == [.refused("no a", later: 1), .undone])
        #expect(far.sent == [["a"]])
        #expect(far.screen == [])
    }

    /// The helper cannot say what it has: the screen shows what it
    /// showed before the refused change.
    @Test func anUnreachableHelperPutsBackWhatWasShownBefore() async {
        let far = FarEnd()
        far.has = ["start"]
        far.screen = ["start"]
        far.queue.add(["start", "a"])
        await far.queue.last?.value
        far.refused = ["b"]
        far.down = true
        var outcomes: [Outcome] = []
        far.queue.add(["start", "a", "b"]) { outcomes.append($0) }
        await far.queue.last?.value
        #expect(outcomes == [.unknown("no b", later: 0)])
        #expect(far.screen == ["start", "a"])
        // The app is told to read the helper's configuration again:
        // the screen may not show what the helper has.
        #expect(far.unsure == 1)
    }

    /// A sheet's save takes its turn in the same line and hears the reason.
    @Test func aWaitingSaveKeepsItsTurnAndHearsTheReason() async {
        let far = FarEnd()
        far.refused = ["bad"]
        far.queue.add(["a"])
        let first = await far.queue.save(["a", "b"])
        #expect(first == nil)
        #expect(far.sent == [["a"], ["a", "b"]])
        let second = await far.queue.save(["a", "b", "bad"])
        #expect(second == "no bad")
        #expect(far.screen == ["a", "b"])
        // Behind a refused change: not sent, and it says why.
        far.holdSaves = true
        far.queue.add(["a", "b", "bad"])
        async let third = far.queue.save(["a", "b", "bad", "c"])
        // Both are in line before the first one is let through.
        await far.until { far.queue.waiting == 2 && far.waitingCalls == 1 }
        far.go()
        #expect(await third == SaveQueue<[String], Int>.undoneWithEarlier)
        #expect(far.screen == ["a", "b"])
    }

    /// The regular reading must not take a change off the screen: not
    /// one whose save still waits, and not one made while the helper
    /// was asked (its save may have ended before the reading arrived).
    @Test func aReadingOlderThanTheScreenIsNotShown() async throws {
        let far = FarEnd()
        far.has = ["start"]
        // Nothing waits: the helper's configuration is shown.
        #expect(try await far.queue.reread())
        #expect(far.screen == ["start"])
        // A save waits: no reading.
        far.holdSaves = true
        far.queue.add(["start", "a"])
        await far.until { far.waitingCalls == 1 }
        #expect(try await far.queue.reread() == false)
        #expect(far.screen == ["start", "a"])
        far.go()
        await far.queue.last?.value
        // A change is made, and saved, while the helper is asked: the
        // reading, taken before it, is dropped.
        far.holdSaves = false
        far.holdReads = true
        async let reading = far.queue.reread()
        await far.until { far.waitingCalls == 1 }
        let old = far.has
        far.holdReads = false
        far.queue.add(["start", "a", "b"])
        await far.queue.last?.value
        far.has = old
        far.go()
        #expect(try await reading == false)
        #expect(far.screen == ["start", "a", "b"])
    }

    /// The bug this guards: a change made before the app had read the
    /// helper's configuration was saved on top of the app's empty one,
    /// which replaced everything the helper had. It is refused with
    /// words instead: not shown, not sent.
    @Test func aChangeBeforeTheFirstReadIsNotSaved() async throws {
        let far = FarEnd()
        far.unread = true
        far.has = ["tunnel", "policy"]
        var heard: [Outcome] = []
        far.queue.add(["a"]) { heard.append($0) }
        #expect(far.screen == [])
        #expect(await far.queue.save(["b"]) == SaveQueue<[String], Int>.notReadYet)
        // Told in the order made.
        #expect(heard == [.refused(SaveQueue<[String], Int>.notReadYet, later: 0)])
        #expect(far.sent.isEmpty)
        #expect(far.screen == [])
        #expect(far.has == ["tunnel", "policy"])
        // It does not hold up the first reading; after it, changes are saved.
        #expect(try await far.queue.reread())
        #expect(far.screen == ["tunnel", "policy"])
        #expect(await far.queue.save(["tunnel", "policy", "a"]) == nil)
        #expect(far.has == ["tunnel", "policy", "a"])
    }

    /// A Shortcut's change reads the helper's configuration itself, so
    /// it works before the app's first reading, and so does a change
    /// made on screen after it.
    @Test func aChangeFromOutsideCountsAsTheFirstRead() async throws {
        let far = FarEnd()
        far.unread = true
        far.has = ["tunnel"]
        #expect(try await far.queue.change { $0.append("x") } == nil)
        #expect(far.has == ["tunnel", "x"])
        #expect(await far.queue.save(["tunnel", "x", "a"]) == nil)
        #expect(far.has == ["tunnel", "x", "a"])
    }

    /// A reading that is not shown (a save waits, or the helper is
    /// down) is not a first read.
    @Test func aReadingThatFailsIsNotAFirstRead() async throws {
        let far = FarEnd()
        far.unread = true
        far.down = true
        await #expect(throws: FarEnd.Down.self) { try await far.queue.reread() }
        #expect(await far.queue.save(["a"]) == SaveQueue<[String], Int>.notReadYet)
        #expect(far.sent.isEmpty)
    }

    /// A Shortcut's change is built on what the helper has after the
    /// saves on their way, not on a reading taken before them (which
    /// would undo them), and it works before the app has read anything.
    @Test func aChangeFromOutsideComesAfterTheSavesOnTheirWay() async throws {
        let far = FarEnd()
        far.has = ["start"]
        // The screen has nothing yet: the change is made on the helper's.
        #expect(try await far.queue.change { $0.append("x") } == nil)
        #expect(far.has == ["start", "x"])
        #expect(far.screen == ["start", "x"])
        // A save is on its way when the Shortcut runs.
        far.holdSaves = true
        far.queue.add(["start", "x", "a"])
        await far.until { far.waitingCalls == 1 }
        async let outside = far.queue.change { $0.append("y") }
        for _ in 0..<50 { await Task.yield() }
        #expect(far.sent.count == 2)
        far.holdSaves = false
        far.go()
        #expect(try await outside == nil)
        #expect(far.sent.last == ["start", "x", "a", "y"])
        #expect(far.has == ["start", "x", "a", "y"])
        #expect(far.screen == ["start", "x", "a", "y"])
    }

    /// A change made on screen while the Shortcut asks the helper is
    /// kept too: the Shortcut reads again after it.
    @Test func aChangeFromOutsideReadsAgainAfterAChangeOnScreen() async throws {
        let far = FarEnd()
        far.has = ["start"]
        #expect(try await far.queue.reread())
        far.holdReads = true
        async let outside = far.queue.change { $0.append("y") }
        await far.until { far.waitingCalls == 1 }
        far.holdReads = false
        far.queue.add(["start", "a"])
        far.go()
        #expect(try await outside == nil)
        #expect(far.sent == [["start", "a"], ["start", "a", "y"]])
        #expect(far.screen == ["start", "a", "y"])
    }

    /// A Shortcut that finds nothing to change, or a helper that cannot
    /// be read, changes nothing and sends nothing.
    @Test func aChangeFromOutsideThatThrowsChangesNothing() async {
        let far = FarEnd()
        far.has = ["start"]
        far.screen = ["shown"]
        await #expect(throws: FarEnd.Refusal.self) {
            _ = try await far.queue.change { _ in throw FarEnd.Refusal(word: "gone") }
        }
        far.down = true
        await #expect(throws: FarEnd.Down.self) {
            _ = try await far.queue.change { $0.append("y") }
        }
        #expect(far.sent.isEmpty)
        #expect(far.screen == ["shown"])
        #expect(far.queue.waiting == 0)
    }
}
