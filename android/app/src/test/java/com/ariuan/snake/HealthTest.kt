package com.ariuan.snake

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

class HealthTest {
    private fun tunnel(health: String, running: Boolean = true) = Status.parse(
        """{"version":"1","tunnels":[{"id":"a","name":"A","type":"wireguard","running":$running${if (health.isEmpty()) "" else ",\"health\":$health"}}]}""",
    ).tunnels.single()

    @Test
    fun whatTheRowSays() {
        assertNull(tunnel("").healthText(false))
        assertEquals("Checking\u2026", tunnel("").healthText(true))
        val good = """{"ok":true,"rtt_ms":23.4,"exit_ip":"203.0.113.9","country":"JP"}"""
        assertEquals("Answers in 23 ms \u00b7 comes out in ${countryName("JP")} (203.0.113.9)", tunnel(good).healthText(false))
        assertNull(tunnel(good, running = false).healthText(false))
        assertEquals("Answers in 1 ms \u00b7 country not known", tunnel("""{"ok":true,"rtt_ms":0.2,"country_error":"x"}""").healthText(false))
        assertEquals("Nothing answers through it: no answer within 4s", tunnel("""{"down":true,"error":"no answer within 4s"}""").healthText(false))
        assertEquals("No answer to the last check: no answer within 4s", tunnel("""{"error":"no answer within 4s","country":"JP"}""").healthText(false))
        assertEquals("The tunnel does not lead to the internet", tunnel("""{"error":"the tunnel does not lead to the internet"}""").healthText(false))
        assertNull(tunnel("{}").healthText(false))
    }

    @Test
    fun countriesByName() {
        assertEquals("Japan", countryName("JP", Locale.ENGLISH))
        assertEquals("\u65e5\u672c", countryName("JP", Locale.JAPANESE))
        assertEquals("not a code", countryName("not a code"))
        val all = countries("QQ", Locale.ENGLISH)
        assertTrue(all.size > 200 && all.last().first == "QQ")
        assertEquals(countries().size, countries("JP").size)
    }

    @Test
    fun aPolicyKeepsItsCountry() {
        val p = Policy(1, "P", country = "JP")
        assertEquals("JP", p.toJson().getString("expected_country"))
        assertEquals("JP", Policy.from(p.toJson()).country)
        assertFalse(p.copy(country = "").toJson().has("expected_country"))
    }

    @Test
    fun theCheckOfATunnelWithAnOddId() = assertEquals("/v1/tunnels/a%2Fb%20c/check", checkPath("a/b c"))
}
