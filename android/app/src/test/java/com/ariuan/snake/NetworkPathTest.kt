package com.ariuan.snake

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NetworkPathTest {
    @Test
    fun answer() {
        val p = NetworkPath.parse(
            """{"text":"t","hops":[{"kind":"router","name":"Home","state":"skipped"},{"kind":"server","name":"Tokyo","state":"straight","ms":23.4,"protocol":"Mamba"},{"kind":"server","name":"Osaka","state":"passed","can_skip":true,"notes":["a","b"]}]}""",
        )
        assertEquals(listOf("Skipped", "Connected straight to it \u00b7 23 ms \u00b7 Mamba", "Traffic goes through it \u00b7 can be skipped"), p.hops.map { it.stateText })
        assertEquals(listOf("a", "b"), p.hops[2].notes)
        assertTrue(NetworkPath.parse("""{"text":"Off","hops":[]}""").hops.isEmpty())
        assertEquals(ShownPath("exit=a%26b", "Out"), ShownPath.of(Exit(id = "a&b", name = "Out")))
        assertEquals("tunnel=a%26b%2Fc", ShownPath.ofTunnel("a&b/c", "A").query)
    }

    @Test
    fun fastHopIsKept() {
        val t = Tunnel(id = "a", name = "A", type = TYPE_SNAKEY)
        assertFalse(t.toJson().has("fast_hop"))
        val on = t.copy(fastHop = true)
        assertTrue(on.toJson().getBoolean("fast_hop"))
        assertEquals(on, Tunnel.from(JSONObject(on.toJson().toString())).copy(enabled = true))
    }
}
