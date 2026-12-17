package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StatusLineTest {
    /** A stand-in for the core's state. */
    private data class State(val paused: Boolean = false, val restarting: Boolean = false, val profile: Int = 1)

    private var state = State()
    private var rereads = 0
    private val line = StatusLine({ state }, { state = it }, { rereads++ })

    /** The finding: two readings under way at once; the slower, older one came back last. */
    @Test
    fun anOlderReadingDoesNotReplaceANewerOne() {
        val older = line.mark()
        val newer = line.mark()
        assertTrue(line.take(newer, State(paused = true)))
        assertFalse(line.take(older, State()))
        assertEquals(State(paused = true), state)
        assertFalse(line.isNewestReading(older))
        assertTrue(line.isNewestReading(newer))
        assertEquals(0, rereads)
    }

    @Test
    fun readingsInTheOrderAskedAreBothShown() {
        val older = line.mark()
        val newer = line.mark()
        assertTrue(line.take(older, State(profile = 2)))
        assertTrue(line.take(newer, State(profile = 3)))
        assertEquals(State(profile = 3), state)
    }

    @Test
    fun failuresTakeTheirTurnAmongReadings() {
        val older = line.mark()
        val newer = line.mark()
        assertTrue(line.take(newer, State(paused = true)))
        assertFalse(line.failed(older))
        val first = line.mark()
        val second = line.mark()
        assertTrue(line.failed(second))
        assertFalse(line.take(first, State()))
        assertEquals(State(paused = true), state)
    }

    /** Not shown while a change waits, but still newer than the readings asked for before it. */
    @Test
    fun aReadingPassedOverForAChangeStillOrdersReadings() {
        val older = line.mark()
        val newer = line.mark()
        val change = line.begin { it.copy(profile = 5) }
        assertFalse(line.take(newer, State()))
        line.took(change, State(profile = 5))
        assertFalse(line.isNewestReading(older))
        assertFalse(line.failed(older))
        assertEquals(State(profile = 5), state)
    }

    /** A save's answer is not ordered against readings. */
    @Test
    fun aSavesAnswerAfterANewerReadingIsShown() {
        val save = line.mark()
        val reading = line.mark()
        assertTrue(line.take(reading, State(profile = 1)))
        line.answer(save, State(profile = 2))
        assertEquals(State(profile = 2), state)
        assertEquals(0, rereads)
    }

    @Test
    fun aChangeShowsAtOnceAndItsAnswerReplacesTheGuess() {
        val pause = line.begin { it.copy(paused = true) }
        assertTrue(state.paused)
        line.took(pause, State(paused = true, profile = 2))
        assertEquals(State(paused = true, profile = 2), state)
        assertEquals(0, rereads)
    }

    /** The finding: pause, then switch profile. The pause's answer was made before the switch and showed the old profile. */
    @Test
    fun anOlderAnswerDoesNotReplaceANewerGuess() {
        val pause = line.begin { it.copy(paused = true) }
        val pick = line.begin { it.copy(profile = 3) }
        line.took(pause, State(paused = true))
        assertEquals(State(paused = true, profile = 3), state)
        line.took(pick, State(paused = true, profile = 3, restarting = true))
        assertEquals(State(paused = true, profile = 3, restarting = true), state)
        // The two answers differ, and the core may have made the first one last: it is asked.
        assertEquals(1, rereads)
    }

    /** The core switched profile first and paused second, but the pause's answer came first and was passed over. */
    @Test
    fun anEarlierChangesNewerAnswerIsReadAgain() {
        val pause = line.begin { it.copy(paused = true) }
        val pick = line.begin { it.copy(profile = 3) }
        line.took(pause, State(paused = true, profile = 3))
        line.took(pick, State(profile = 3))
        assertEquals(State(profile = 3), state)
        assertEquals(1, rereads)
    }

    @Test
    fun twoAnswersThatAgreeAreNotReadAgain() {
        val pause = line.begin { it.copy(paused = true) }
        val pick = line.begin { it.copy(profile = 3) }
        line.took(pause, State(paused = true, profile = 3))
        line.took(pick, State(paused = true, profile = 3))
        assertEquals(State(paused = true, profile = 3), state)
        assertEquals(0, rereads)
    }

    /** Three changes; the core did the first one last (it ends paused), but the answers came in the order made. The last two agree with each other, not with the first. */
    @Test
    fun anAnswerPassedOverEarlierIsNotForgotten() {
        val pause = line.begin { it.copy(paused = true) }
        val pick = line.begin { it.copy(profile = 3) }
        val resume = line.begin { it.copy(paused = false) }
        line.took(pause, State(paused = true, profile = 3))
        line.took(pick, State(profile = 3))
        line.took(resume, State(profile = 3))
        assertEquals(1, rereads)
    }

    /** A change taken without a state while another waits: the other one's answer may be the older. */
    @Test
    fun aChangeTakenWithoutAStateWhileAnotherWaitsIsReadAgain() {
        // The older change ends without a state, the newer one's answer
        // looks fresh: only the trace of the first makes the line ask.
        var pause = line.begin { it.copy(paused = true) }
        var pick = line.begin { it.copy(profile = 3) }
        line.dropped(pause)
        assertEquals(0, rereads)
        line.took(pick, State(profile = 3))
        assertEquals(1, rereads)
        // The other order.
        pause = line.begin { it.copy(paused = true) }
        pick = line.begin { it.copy(profile = 4) }
        line.dropped(pick)
        assertEquals(1, rereads)
        line.took(pause, State(paused = true))
        assertEquals(2, rereads)
    }

    /** A reading asked for while changes waited stays older than the screen however they ended. */
    @Test
    fun aReadingAskedWhileChangesWaitedIsNeverShown() {
        // The last answer was not the newest change's.
        var first = line.begin { it.copy(restarting = true) }
        var second = line.begin { it.copy(paused = true) }
        var during = line.mark()
        line.took(second, State(paused = true))
        line.took(first, State(restarting = true))
        assertFalse(line.take(during, State(profile = 9)))
        // Taken without a state.
        first = line.begin { it.copy(profile = 4) }
        during = line.mark()
        line.dropped(first)
        assertFalse(line.take(during, State(profile = 9)))
        // Refused.
        first = line.begin { it.copy(paused = true) }
        second = line.begin { it.copy(profile = 5) }
        during = line.mark()
        line.refused(first)
        line.refused(second)
        assertFalse(line.take(during, State(profile = 9)))
        // Asked after they ended: shown.
        assertTrue(line.take(line.mark(), State(profile = 6)))
        assertEquals(State(profile = 6), state)
    }

    /** The newer change is answered first: its answer may be from before the older one was done. */
    @Test
    fun answersInTheOtherOrderLeaveTheGuessesAndReadAgain() {
        val pause = line.begin { it.copy(paused = true) }
        val pick = line.begin { it.copy(profile = 3) }
        line.took(pick, State(profile = 3))
        assertEquals(State(paused = true, profile = 3), state)
        assertEquals(0, rereads)
        line.took(pause, State(paused = true))
        assertEquals(State(paused = true, profile = 3), state)
        assertEquals(1, rereads)
    }

    @Test
    fun aRefusalTakesTheGuessOffAndReadsTheCore() {
        val pause = line.begin { it.copy(paused = true) }
        line.refused(pause)
        assertEquals(State(), state)
        assertEquals(1, rereads)
    }

    /** Leaving the refused guess would show "paused" beside "Could not pause"; putting back the state from before it would take the newer guess away. */
    @Test
    fun aRefusedOlderChangeTakesOnlyItsOwnGuessAway() {
        val pause = line.begin { it.copy(paused = true) }
        val pick = line.begin { it.copy(profile = 3) }
        line.refused(pause)
        assertEquals(State(profile = 3), state)
        assertEquals(0, rereads)
        line.took(pick, State(profile = 3, restarting = true))
        assertEquals(State(profile = 3, restarting = true), state)
        assertEquals(0, rereads)
    }

    @Test
    fun aRefusedNewerChangeTakesOnlyItsOwnGuessAway() {
        val pause = line.begin { it.copy(paused = true) }
        val pick = line.begin { it.copy(profile = 3) }
        line.refused(pick)
        assertEquals(State(paused = true), state)
        assertEquals(0, rereads)
        line.took(pause, State(paused = true))
        // Its answer is older than the newest change shown: read again.
        assertEquals(1, rereads)
    }

    /** The core took the pause while the profile switch waited; then the switch is refused. The pause stays on screen. */
    @Test
    fun aRefusalKeepsTheGuessOfAChangeTheCoreTook() {
        val pause = line.begin { it.copy(paused = true) }
        val pick = line.begin { it.copy(profile = 3) }
        line.took(pause, State(paused = true))
        assertEquals(State(paused = true, profile = 3), state)
        line.refused(pick)
        assertEquals(State(paused = true), state)
        assertEquals(1, rereads)
    }

    /** Two guesses of the same thing: the refused older one must not come back over the newer one. */
    @Test
    fun aRefusedPauseUnderANewerResume() {
        state = State(paused = true)
        val pause = line.begin { it.copy(paused = true) }
        val resume = line.begin { it.copy(paused = false) }
        line.refused(pause)
        assertEquals(State(paused = false), state)
        line.took(resume, State(paused = false))
        assertEquals(State(paused = false), state)
    }

    @Test
    fun aReadingIsNotShownOverAChange() {
        val early = line.mark()
        val pause = line.begin { it.copy(paused = true) }
        val during = line.mark()
        assertFalse(line.take(early, State()))
        assertFalse(line.take(during, State()))
        assertTrue(state.paused)
        line.took(pause, State(paused = true))
        // Asked before the answer: older than the screen.
        assertFalse(line.take(early, State()))
        assertFalse(line.take(during, State()))
        assertTrue(state.paused)
        assertTrue(line.take(line.mark(), State(paused = true, profile = 5)))
        assertEquals(State(paused = true, profile = 5), state)
    }

    /** A save shows no guess of the state; its answer carries one. */
    @Test
    fun aSavesAnswerIsNotShownOverAGuess() {
        val save = line.mark()
        val pause = line.begin { it.copy(paused = true) }
        line.answer(save, State(profile = 2))
        assertEquals(State(paused = true), state)
        assertEquals(0, rereads)
        line.took(pause, State(paused = true, profile = 2))
        assertEquals(State(paused = true, profile = 2), state)
    }

    /** A tunnel's restart is answered while a pause waits, and passed over. Which of the two the core did last is not known: read. */
    @Test
    fun anAnswerPassedOverWhileAChangeWaitedIsReadAgain() {
        val pause = line.begin { it.copy(paused = true) }
        val restart = line.mark()
        line.answer(restart, State(restarting = true))
        assertEquals(0, rereads)
        line.took(pause, State(paused = true))
        assertEquals(State(paused = true), state)
        assertEquals(1, rereads)
    }

    /** A profile switch: the save's answer comes through answer first (passed over, the switch waits), then ends the switch. The same state: nothing to read again. */
    @Test
    fun aChangesOwnAnswerPassedOverFirstIsNotReadAgain() {
        val pick = line.begin { it.copy(profile = 3) }
        val save = line.mark()
        line.answer(save, State(profile = 3))
        line.took(pick, State(profile = 3))
        assertEquals(State(profile = 3), state)
        assertEquals(0, rereads)
    }

    /** A save's answer marked while a pause waited is older than the pause's answer. */
    @Test
    fun anAnswerSentWhileAChangeWaitedIsNotShownAfterIt() {
        val pause = line.begin { it.copy(paused = true) }
        val save = line.mark()
        line.took(pause, State(paused = true))
        line.answer(save, State())
        assertEquals(State(paused = true), state)
        assertEquals(1, rereads)
    }

    @Test
    fun aSavesAnswerPassedOverIsReadAgainWhenNothingWaits() {
        val save = line.mark()
        val pause = line.begin { it.copy(paused = true) }
        line.took(pause, State(paused = true))
        line.answer(save, State(profile = 2))
        assertEquals(State(paused = true), state)
        assertEquals(1, rereads)
    }

    @Test
    fun aSavesAnswerIsShownAndOlderReadingsAreNot() {
        val reading = line.mark()
        line.answer(line.mark(), State(profile = 2))
        assertEquals(State(profile = 2), state)
        assertFalse(line.take(reading, State()))
        assertEquals(State(profile = 2), state)
    }

    /** The core took the change but its state did not come with the answer: the guess stays and the core is read. */
    @Test
    fun aChangeTakenWithoutAStateReadsTheCore() {
        val pick = line.begin { it.copy(profile = 4) }
        line.dropped(pick)
        assertEquals(State(profile = 4), state)
        assertEquals(1, rereads)
    }

    /** Answers arrive on several threads: a guess is never lost to an answer that was checked before it was shown. */
    @Test
    fun aGuessIsNeverReplacedWhileItWaits() {
        repeat(200) {
            var screen = 0
            var broken = false
            val line = StatusLine<Int>({ screen }, { screen = it }, {})
            val reader = Thread { repeat(200) { line.take(line.mark(), -1) } }
            reader.start()
            repeat(200) { i ->
                val mark = line.begin { 1000 + i }
                // Only this thread ends the change, so the guess must still be there.
                if (synchronized(line) { screen } != 1000 + i) broken = true
                Thread.yield()
                if (synchronized(line) { screen } != 1000 + i) broken = true
                line.took(mark, 1000 + i)
            }
            reader.join()
            assertFalse(broken)
        }
    }
}
