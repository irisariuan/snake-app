package com.ariuan.snake

import java.io.ByteArrayInputStream
import java.io.InputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test

class ReadUpToTest {
    private val data = ByteArray(200_000) { it.toByte() }

    /** Hands out a little at a time, as a file from the network does. */
    private fun slow(): InputStream = object : ByteArrayInputStream(data) {
        override fun read(b: ByteArray, off: Int, len: Int) = super.read(b, off, minOf(len, 1000))
    }

    @Test
    fun readsToTheEndOrTheLimit() {
        assertArrayEquals(data, slow().readUpTo(1 shl 20))
        val input = slow()
        assertArrayEquals(data.copyOf(70_001), input.readUpTo(70_001))
        // Nothing past the limit was taken.
        assertEquals(data[70_001].toInt() and 0xff, input.read())
        assertEquals(0, ByteArrayInputStream(ByteArray(0)).readUpTo(10).size)
    }
}
