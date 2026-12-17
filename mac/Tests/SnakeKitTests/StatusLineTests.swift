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
        // The two answers differ, and the helper may have made the
        // first one last: it is asked.
        #expect(screen.rereads == 1)
    }

    /// The helper restarted the tunnel first and paused second, but the
    /// pause's answer came first and was passed over. The restart's
    /// answer says "not paused": the helper is asked.
    @Test func anEarlierChangesNewerAnswerIsReadAgain() {
        let screen = Screen()
        let pause = screen.line.begin { $0.paused = true }
        let restart = screen.line.begin { $0.restarting = true }
        screen.line.took(pause, State(paused: true, restarting: true))
        screen.line.took(restart, State(restarting: true))
        #expect(screen.state == State(restarting: true))
        #expect(screen.rereads == 1)
    }

    /// Two changes whose answers say the same: nothing to ask.
    @Test func twoAnswersThatAgreeAreNotReadAgain() {
        let screen = Screen()
        let pause = screen.line.begin { $0.paused = true }
        let restart = screen.line.begin { $0.restarting = true }
        screen.line.took(pause, State(paused: true, restarting: true))
        screen.line.took(restart, State(paused: true, restarting: true))
        #expect(screen.state == State(paused: true, restarting: true))
        #expect(screen.rereads == 0)
    }

    /// Three changes; the helper did the first one last (it ends
    /// paused), but the answers came in the order made. The last two
    /// agree with each other, not with the first: the helper is asked.
    @Test func anAnswerPassedOverEarlierIsNotForgotten() {
        let screen = Screen()
        let pause = screen.line.begin { $0.paused = true }
        let pick = screen.line.begin { $0.profile = 3 }
        let resume = screen.line.begin { $0.paused = false }
        screen.line.took(pause, State(paused: true, profile: 3))
        screen.line.took(pick, State(profile: 3))
        screen.line.took(resume, State(profile: 3))
        #expect(screen.rereads == 1)
    }

    /// A change taken without a state while another waits: the other
    /// one's answer may be the older. The helper is asked.
    @Test func aChangeTakenWithoutAStateWhileAnotherWaitsIsReadAgain() {
        let screen = Screen()
        // The older change ends without a state, the newer one's answer
        // looks fresh: only the trace of the first makes the line ask.
        var pause = screen.line.begin { $0.paused = true }
        var pick = screen.line.begin { $0.profile = 3 }
        screen.line.dropped(pause)
        #expect(screen.rereads == 0)
        screen.line.took(pick, State(profile: 3))
        #expect(screen.rereads == 1)
        // The other order.
        pause = screen.line.begin { $0.paused = true }
        pick = screen.line.begin { $0.profile = 4 }
        screen.line.dropped(pick)
        #expect(screen.rereads == 1)
        screen.line.took(pause, State(paused: true))
        #expect(screen.rereads == 2)
    }

    /// A reading asked for while changes waited stays older than the
    /// screen however they ended.
    @Test func aReadingAskedWhileChangesWaitedIsNeverShown() {
        // The last answer was not the newest change's.
        var screen = Screen()
        var first = screen.line.begin { $0.restarting = true }
        var second = screen.line.begin { $0.paused = true }
        var during = screen.line.mark
        screen.line.took(second, State(paused: true))
        screen.line.took(first, State(restarting: true))
        #expect(!screen.line.take(State(), askedAt: during))
        // Taken without a state.
        screen = Screen()
        first = screen.line.begin { $0.profile = 4 }
        during = screen.line.mark
        screen.line.dropped(first)
        #expect(!screen.line.take(State(), askedAt: during))
        #expect(screen.state == State(profile: 4))
        // Refused.
        screen = Screen()
        first = screen.line.begin { $0.paused = true }
        second = screen.line.begin { $0.profile = 4 }
        during = screen.line.mark
        screen.line.refused(first)
        screen.line.refused(second)
        #expect(!screen.line.take(State(paused: true), askedAt: during))
        #expect(screen.state == State())
        // Asked after they ended: shown.
        #expect(screen.line.take(State(profile: 6), askedAt: screen.line.mark))
    }

    /// A change was made with no state on screen; one appeared (the
    /// apps do not do that while a change waits, so this is only a
    /// safeguard); a second change is refused. Its guess goes.
    @Test func aRefusalAfterAStateAppearedTakesItsGuessOff() {
        let screen = Screen()
        screen.state = nil
        let first = screen.line.begin { $0.restarting = true }
        screen.state = State(profile: 2)
        let pause = screen.line.begin { $0.paused = true }
        #expect(screen.state == State(paused: true, profile: 2))
        screen.line.refused(pause)
        #expect(screen.state?.paused == false)
        screen.line.dropped(first)
    }

    /// The model wiped the screen (a restart) while a change waited: a
    /// refusal does not bring the old state back.
    @Test func aRefusalAfterAWipeShowsNothingOld() {
        let screen = Screen()
        let pause = screen.line.begin { $0.paused = true }
        screen.state = nil
        screen.line.wiped()
        screen.line.refused(pause)
        #expect(screen.state == nil)
        #expect(screen.rereads == 1)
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
        let pause = screen.line.begin { $0.paused = true }
        screen.line.refused(pause)
        #expect(screen.state == State())
        #expect(screen.rereads == 1)
    }

    /// Putting back the state from before an older change would take
    /// the newer guess away with it; leaving the refused guess would
    /// show "paused" beside "Could not pause".
    @Test func aRefusedOlderChangeTakesOnlyItsOwnGuessAway() {
        let screen = Screen()
        let pause = screen.line.begin { $0.paused = true }
        let restart = screen.line.begin { $0.restarting = true }
        screen.line.refused(pause)
        #expect(screen.state == State(restarting: true))
        #expect(screen.rereads == 0)
        // The last answer was made after the refusal: it has the truth.
        screen.line.took(restart, State(restarting: true, profile: 2))
        #expect(screen.state == State(restarting: true, profile: 2))
        #expect(screen.rereads == 0)
    }

    @Test func aRefusedNewerChangeTakesOnlyItsOwnGuessAway() {
        let screen = Screen()
        let pause = screen.line.begin { $0.paused = true }
        let restart = screen.line.begin { $0.restarting = true }
        screen.line.refused(restart)
        // The older change still waits: its guess stays.
        #expect(screen.state == State(paused: true))
        #expect(screen.rereads == 0)
        screen.line.took(pause, State(paused: true))
        // Its answer is older than the newest change shown: read again.
        #expect(screen.rereads == 1)
    }

    /// The helper took the pause while the profile switch waited (its
    /// answer was passed over); then the switch is refused. The pause
    /// stays on screen.
    @Test func aRefusalKeepsTheGuessOfAChangeTheHelperTook() {
        let screen = Screen()
        let pause = screen.line.begin { $0.paused = true }
        let pick = screen.line.begin { $0.profile = 3 }
        screen.line.took(pause, State(paused: true))
        #expect(screen.state == State(paused: true, profile: 3))
        screen.line.refused(pick)
        #expect(screen.state == State(paused: true))
        #expect(screen.rereads == 1)
    }

    /// Two guesses of the same thing: the refused older one must not
    /// come back over the newer one.
    @Test func aRefusedPauseUnderANewerResume() {
        let screen = Screen()
        screen.state = State(paused: true)
        let pause = screen.line.begin { $0.paused = true }
        let resume = screen.line.begin { $0.paused = false }
        screen.line.refused(pause)
        #expect(screen.state == State(paused: false))
        screen.line.took(resume, State(paused: false))
        #expect(screen.state == State(paused: false))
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
        #expect(!screen.line.take(State(), askedAt: during))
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

    /// A Shortcut resumes while the app's pause waits; the resume is
    /// answered first and passed over. The pause's answer is then shown,
    /// but which of the two the helper did last is not known: read.
    @Test func anAnswerPassedOverWhileAChangeWaitedIsReadAgain() {
        let screen = Screen()
        let pause = screen.line.begin { $0.paused = true }
        let shortcut = screen.line.mark
        screen.line.answer(State(paused: false), sentAt: shortcut)
        #expect(screen.rereads == 0)
        screen.line.took(pause, State(paused: true))
        #expect(screen.rereads == 1)
    }

    /// A profile switch: the save's answer comes through `answer`
    /// first (passed over, the switch waits), then ends the switch.
    /// The same state: nothing to read again.
    @Test func aChangesOwnAnswerPassedOverFirstIsNotReadAgain() {
        let screen = Screen()
        let pick = screen.line.begin { $0.profile = 3 }
        let save = screen.line.mark
        screen.line.answer(State(profile: 3), sentAt: save)
        screen.line.took(pick, State(profile: 3))
        #expect(screen.state == State(profile: 3))
        #expect(screen.rereads == 0)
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

    /// The helper took the change but its state did not come with the
    /// answer: the guess stays and the helper is read.
    @Test func aChangeTakenWithoutAStateReadsTheHelper() {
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

    /// The finding: two readings under way at once. The one asked for
    /// later came back first; the slower, older one would put the
    /// state back as it was before.
    @Test func anOlderReadingDoesNotReplaceANewerOne() {
        let screen = Screen()
        let older = screen.line.mark
        let newer = screen.line.mark
        #expect(screen.line.take(State(paused: true), askedAt: newer))
        #expect(!screen.line.take(State(), askedAt: older))
        #expect(screen.state == State(paused: true))
        #expect(!screen.line.isNewestReading(older))
        #expect(screen.line.isNewestReading(newer))
        #expect(!screen.line.isFresh(older))
        #expect(screen.line.isFresh(newer))
        #expect(screen.rereads == 0)
    }

    /// A reading held back by the model (a save waits) still counts:
    /// an older failure is not shown over it.
    @Test func aPassedReadingStillOrdersReadings() {
        let screen = Screen()
        let older = screen.line.mark
        let newer = screen.line.mark
        screen.line.passed(newer)
        #expect(!screen.line.failed(older))
        #expect(!screen.line.take(State(paused: true), askedAt: older))
        #expect(screen.state == State())
    }

    /// In the order asked, both are shown, the newer last.
    @Test func readingsInTheOrderAskedAreBothShown() {
        let screen = Screen()
        let older = screen.line.mark
        let newer = screen.line.mark
        #expect(screen.line.take(State(profile: 2), askedAt: older))
        #expect(screen.line.take(State(profile: 3), askedAt: newer))
        #expect(screen.state == State(profile: 3))
    }

    /// A failed older reading does not take a newer reading's state off
    /// the screen, and an older reading does not hide a newer failure.
    @Test func failuresTakeTheirTurnAmongReadings() {
        let screen = Screen()
        let older = screen.line.mark
        let newer = screen.line.mark
        #expect(screen.line.take(State(paused: true), askedAt: newer))
        #expect(!screen.line.failed(older))

        let first = screen.line.mark
        let second = screen.line.mark
        #expect(screen.line.failed(second))
        #expect(!screen.line.take(State(), askedAt: first))
        #expect(screen.state == State(paused: true))
    }

    /// A reading that came back while a change waited is not shown, but
    /// it is still newer than the readings asked for before it.
    @Test func aReadingPassedOverForAChangeStillOrdersReadings() {
        let screen = Screen()
        let older = screen.line.mark
        let pause = screen.line.begin { $0.paused = true }
        screen.line.took(pause, State(paused: true))
        let newer = screen.line.mark
        let change = screen.line.begin { $0.profile = 5 }
        #expect(!screen.line.take(State(paused: true), askedAt: newer))
        screen.line.took(change, State(paused: true, profile: 5))
        #expect(!screen.line.failed(older))
        #expect(screen.state == State(paused: true, profile: 5))
    }

    /// A save's answer is not ordered against readings: a reading asked
    /// for after the save was sent does not keep its answer off.
    @Test func aSavesAnswerAfterANewerReadingIsShown() {
        let screen = Screen()
        let save = screen.line.mark
        let reading = screen.line.mark
        #expect(screen.line.take(State(profile: 1), askedAt: reading))
        screen.line.answer(State(profile: 2), sentAt: save)
        #expect(screen.state == State(profile: 2))
        #expect(screen.rereads == 0)
    }
}
