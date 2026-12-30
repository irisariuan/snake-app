package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class StateRoundsTest {
    private val rounds = StateRounds()

    /** A look at this time that takes no time. */
    private fun look(now: Long, state: SnakeState? = SnakeState.ROUTING, lit: Boolean = true): Long {
        rounds.begins(now)
        return rounds.over(now, state, lit)
    }

    @Test
    fun seldomWhileNothingIsReported() {
        assertEquals(60_000L, look(0))
        assertEquals(60_000L, look(60_000, SnakeState.TROUBLE))
        assertEquals(60_000L, look(120_000, null))
        assertEquals(300_000L, look(180_000, lit = false))
    }

    @Test
    fun aReportIsFollowedByALook() {
        look(0)
        assertEquals(2_000L, rounds.heard(30_000, lit = true))
        // More lines about the same: the look is planned.
        assertNull(rounds.heard(30_100, lit = true))
        assertNull(rounds.heard(31_900, lit = true))
        assertEquals(60_000L, look(32_000))
    }

    @Test
    fun manyReportsAreNoMoreThanALookEveryFiveSeconds() {
        look(0)
        var looks = 0
        var at: Long? = null
        for (now in 100L..60_000L step 100) {
            if (now == at) {
                look(now)
                looks++
                at = null
            }
            rounds.heard(now, lit = true)?.let { at = now + it }
        }
        assertEquals(12, looks)
    }

    @Test
    fun withTheScreenOffAReportWaitsUntilAMinuteAfterTheLastLook() {
        look(0, lit = false)
        assertEquals(50_000L, rounds.heard(10_000, lit = false))
        look(60_000, lit = false)
        assertEquals(2_000L, rounds.heard(200_000, lit = false))
    }

    @Test
    fun aReportDuringALookIsNotForgotten() {
        rounds.begins(0)
        assertEquals(4_990L, rounds.heard(10, lit = true))
        // The look saw the core as it was before the line.
        assertEquals(4_900L, rounds.over(100, SnakeState.ROUTING, lit = true))
    }

    @Test
    fun aConnectingTunnelIsFollowedForAMinute() {
        var now = 0L
        repeat(12) {
            assertEquals(5_000L, look(now, SnakeState.CONNECTING))
            now += 5_000
        }
        assertEquals(60_000L, look(now, SnakeState.CONNECTING))
        // The next time anew.
        look(now + 60_000)
        assertEquals(5_000L, look(now + 120_000, SnakeState.CONNECTING))
        assertEquals(300_000L, look(now + 130_000, SnakeState.CONNECTING, lit = false))
    }

    @Test
    fun beforeTheFirstLookThereIsNothingToPlan() {
        assertNull(rounds.heard(0, lit = true))
    }
}
