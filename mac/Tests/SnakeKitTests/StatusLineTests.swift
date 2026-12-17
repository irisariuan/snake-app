import Testing

@testable import SnakeKit

/// A stand-in for the helper's state: who is paused, which tunnel restarts.
private struct State: Equatable {
    var paused = false
    var restarting = false
    var profile = 1
}

@MainActor
private final class Screen {
    var state: State? = State()
    var rereads = 0
    lazy var line = StatusLine<State>(
        shown: { [unowned self] in self.state },
        show: { [unowned self] in self.state = $0 },
        reread: { [unowned self] in self.rereads += 1 })
}

@MainActor
@Suite struct StatusLines {
    @Test func aChangeShowsAtOnceAndItsAnswerReplacesTheGuess() {
        let screen = Screen()
        let pause = screen.line.begin { $0.paused = true }
        #expect(screen.state?.paused == true)
        screen.line.took(pause, State(paused: true, profile: 2))
        #expect(screen.state == State(paused: true, profile: 2))
        #expect(screen.rereads == 0)
    }

    /// The finding: pause, then restart a tunnel. The pause's answer was
    /// made before the restart and showed the tunnel as it was.
    @Test func anOlderAnswerDoesNotReplaceANewerGuess() {
        let screen = Screen()
        let pause = screen.line.begin { $0.paused = true }
        let restart = screen.line.begin { $0.restarting = true }
        screen.line.took(pause, State(paused: true))
        #expect(screen.state == State(paused: true, restarting: true))
        screen.line.took(restart, State(paused: true, restarting: true, profile: 3))
        #expect(screen.state == State(paused: true, restarting: true, profile: 3))
        #expect(screen.rereads == 0)
    }

    /// The newer change is answered first: its answer may be from
    /// before the older change was done, so neither is shown, and the
    /// helper is read when both are through.
    @Test func answersInTheOtherOrderLeaveTheGuessesAndReadAgain() {
        let screen = Screen()
        let pause = screen.line.begin { $0.paused = true }
        let restart = screen.line.begin { $0.restarting = true }
        screen.line.took(restart, State(restarting: true))
        #expect(screen.state == State(paused: true, restarting: true))
        #expect(screen.rereads == 0)
        screen.line.took(pause, State(paused: true))
        #expect(screen.state == State(paused: true, restarting: true))
        #expect(screen.rereads == 1)
    }

    @Test func aRefusalPutsBackWhatWasShownAndReadsTheHelper() {
        let screen = Screen()
        let before = screen.state
        let pause = screen.line.begin { $0.paused = true }
        screen.line.refused(pause, before: before)
        #expect(screen.state == State())
        #expect(screen.rereads == 1)
    }

    /// Putting back the state from before an older change would take
    /// the newer guess away with it.
    @Test func aRefusedOlderChangeLeavesTheNewerGuess() {
        let screen = Screen()
        let before = screen.state
        let pause = screen.line.begin { $0.paused = true }
        let restart = screen.line.begin { $0.restarting = true }
        screen.line.refused(pause, before: before)
        #expect(screen.state == State(paused: true, restarting: true))
        #expect(screen.rereads == 0)
        // The last answer was made after the refusal: it has the truth.
        screen.line.took(restart, State(restarting: true))
        #expect(screen.state == State(restarting: true))
        #expect(screen.rereads == 0)
    }

    @Test func aRefusedNewerChangeDoesNotPutBackOverAnOlderOneStillWaiting() {
        let screen = Screen()
        let pause = screen.line.begin { $0.paused = true }
        let before = screen.state
        let restart = screen.line.begin { $0.restarting = true }
        screen.line.refused(restart, before: before)
        // The older change still waits: nothing is replaced yet.
        #expect(screen.state == State(paused: true, restarting: true))
        #expect(screen.rereads == 0)
        screen.line.took(pause, State(paused: true))
        // Its answer is older than the newest change shown: read again.
        #expect(screen.rereads == 1)
    }

    @Test func aReadingIsNotShownOverAChange() {
        let screen = Screen()
        // Asked before the change.
        let early = screen.line.mark
        let pause = screen.line.begin { $0.paused = true }
        // Asked while the change waits.
        let during = screen.line.mark
        #expect(!screen.line.take(State(), askedAt: early))
        #expect(!screen.line.take(State(), askedAt: during))
        #expect(screen.state?.paused == true)
        screen.line.took(pause, State(paused: true))
        // Both were asked before the answer: still older than the screen.
        #expect(!screen.line.take(State(), askedAt: early))
        #expect(screen.state?.paused == true)
        // Asked after it: shown.
        let late = screen.line.mark
        #expect(screen.line.take(State(paused: true, profile: 5), askedAt: late))
        #expect(screen.state == State(paused: true, profile: 5))
    }

    /// A reading that began before a change and ended after the
    /// change's answer is older than that answer.
    @Test func aReadingAcrossAWholeChangeIsNotShown() {
        let screen = Screen()
        let reading = screen.line.mark
        let pause = screen.line.begin { $0.paused = true }
        screen.line.took(pause, State(paused: true))
        #expect(!screen.line.take(State(), askedAt: reading))
        #expect(screen.state == State(paused: true))
    }

    /// A save shows no guess of the state; its answer carries one.
    @Test func aSavesAnswerIsNotShownOverAGuess() {
        let screen = Screen()
        let save = screen.line.mark
        let pause = screen.line.begin { $0.paused = true }
        screen.line.answer(State(profile: 2), sentAt: save)
        #expect(screen.state == State(paused: true))
        #expect(screen.rereads == 0)
        screen.line.took(pause, State(paused: true, profile: 2))
        #expect(screen.state == State(paused: true, profile: 2))
    }

    @Test func aSavesAnswerPassedOverIsReadAgainWhenNothingWaits() {
        let screen = Screen()
        let save = screen.line.mark
        let pause = screen.line.begin { $0.paused = true }
        screen.line.took(pause, State(paused: true))
        screen.line.answer(State(profile: 2), sentAt: save)
        #expect(screen.state == State(paused: true))
        #expect(screen.rereads == 1)
    }

    @Test func aSavesAnswerIsShownAndOlderReadingsAreNot() {
        let screen = Screen()
        let reading = screen.line.mark
        let save = screen.line.mark
        screen.line.answer(State(profile: 2), sentAt: save)
        #expect(screen.state == State(profile: 2))
        #expect(!screen.line.take(State(), askedAt: reading))
        #expect(screen.state == State(profile: 2))
        #expect(screen.rereads == 0)
    }

    /// A profile switch is a guess whose save can be undone with an
    /// earlier refused one: nothing to put back, the helper is read.
    @Test func aDroppedChangeReadsTheHelper() {
        let screen = Screen()
        let pick = screen.line.begin { $0.profile = 4 }
        screen.line.dropped(pick)
        #expect(screen.state == State(profile: 4))
        #expect(screen.rereads == 1)
    }

    @Test func withNoStateOnScreenAChangeStillCounts() {
        let screen = Screen()
        screen.state = nil
        let reading = screen.line.mark
        let pause = screen.line.begin { $0.paused = true }
        #expect(screen.state == nil)
        #expect(!screen.line.take(State(), askedAt: reading))
        screen.line.took(pause, State(paused: true))
        #expect(screen.state == State(paused: true))
    }
}
