package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Test

class TroubleTest {
    @Test
    fun theSameFailureIsToldOnce() {
        val t = Trouble()
        assertEquals("no answer", t.round("no answer"))
        assertEquals(null, t.round("no answer"))
        assertEquals(null, t.round("no answer"))
    }

    @Test
    fun aRoundThatWorksTellsNothing() {
        val t = Trouble()
        assertEquals(null, t.round(null))
    }

    @Test
    fun toldAgainAfterItWentAway() {
        val t = Trouble()
        assertEquals("no answer", t.round("no answer"))
        assertEquals(null, t.round(null))
        assertEquals("no answer", t.round("no answer"))
    }

    @Test
    fun anotherFailureIsTold() {
        val t = Trouble()
        assertEquals("no answer", t.round("no answer"))
        assertEquals("bad answer", t.round("bad answer"))
        assertEquals(null, t.round("bad answer"))
    }
}
