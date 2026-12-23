package com.ariuan.snake

import com.ariuan.snake.ui.PAIR_COLORS
import com.ariuan.snake.ui.PairingGroup
import com.ariuan.snake.ui.label
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PairingIconsTest {
    @Test
    fun theGroupsHoldEveryIconOnce() {
        assertEquals(8, PairingGroup.all.size)
        assertEquals((0 until 64).toList(), PairingGroup.all.flatMap { it.icons }.sorted())
        assertEquals(PairingGroup.all[3], PairingGroup.of(6))
        assertNull(PairingGroup.of(64))
    }

    /** snakey-protocol snakey/pair/icons.go ColorNames, in order. */
    @Test
    fun theColoursHaveTheirNumbers() {
        assertEquals(listOf("Red", "Yellow", "Green", "Blue", "Purple"), PAIR_COLORS.map { it.mark.name })
        assertEquals("Blue Key", PairPick(6, 3).label)
        assertEquals("Key", PairPick(6).label)
    }
}
