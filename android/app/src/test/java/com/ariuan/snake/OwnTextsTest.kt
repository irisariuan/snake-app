package com.ariuan.snake

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OwnTextsTest {
    @Test
    fun whatWasTypedComesBackLate() {
        val own = OwnTexts()
        listOf("a", "ab", "abc").forEach(own::tell)
        assertFalse(own.isOthers("a", "abc"))
        // "ab" never came back.
        assertFalse(own.isOthers("abc", "abc"))
        // Seen already: now it is an undo from outside.
        assertTrue(own.isOthers("ab", "abc"))
    }

    @Test
    fun aChangeFromOutside() {
        val own = OwnTexts()
        assertFalse(own.isOthers("a", "a"))
        own.tell("ab")
        assertTrue(own.isOthers("a\napp", "ab"))
        // What was told before it does not count any more.
        assertTrue(own.isOthers("ab", "a\napp"))
    }

    @Test
    fun theSameTextAgain() {
        val own = OwnTexts()
        listOf("a", "ab", "a", "ab").forEach(own::tell)
        assertFalse(own.isOthers("a", "ab"))
        assertFalse(own.isOthers("ab", "ab"))
        assertFalse(own.isOthers("a", "ab"))
        assertFalse(own.isOthers("ab", "ab"))
    }
}
