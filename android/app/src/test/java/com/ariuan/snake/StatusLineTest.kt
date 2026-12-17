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
        assertEquals(0, rereads)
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
    fun aRefusalPutsTheGuessBackAndReadsTheCore() {
        val pause = line.begin { it.copy(paused = true) }
        line.refused(pause) { it.copy(paused = false) }
        assertEquals(State(), state)
        assertEquals(1, rereads)
    }

    @Test
    fun aRefusedOlderChangeLeavesTheNewerGuess() {
        val pause = line.begin { it.copy(paused = true) }
        val resume = line.begin { it.copy(paused = false) }
        // Putting back "not paused" from before the first would be right by luck; putting back the first's own "before" must not happen at all.
        line.refused(pause) { it.copy(paused = true, profile = 99) }
        assertEquals(State(), state)
        assertEquals(0, rereads)
        line.took(resume, State(profile = 2))
        assertEquals(State(profile = 2), state)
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

    @Test
    fun aDroppedChangeReadsTheCore() {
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
