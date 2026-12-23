package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Test

class UnopenedCoreTest {
    private val core = UnopenedCore("client.json: \"tunnels\" is no list")

    @Test
    fun everyCallSaysWhy() {
        val r = core.call("GET", "/v1/config")
        assertFalse(r.ok)
        assertEquals("client.json: \"tunnels\" is no list", apiError(r.body))
    }

    @Test
    fun aStartFailsWithTheReason() {
        val e = assertThrows(IllegalStateException::class.java) { core.tunSetup() }
        assertEquals("client.json: \"tunnels\" is no list", e.message)
        assertFalse(core.running)
    }
}
