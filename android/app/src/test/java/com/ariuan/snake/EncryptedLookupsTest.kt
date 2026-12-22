package com.ariuan.snake

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class EncryptedLookupsTest {
    private val asked = Leak(dnsServer = "10.0.0.53", dnsProtocol = "doh", dnsTlsName = "dns.home.example", dnsDohPath = "/q", blockQuic = true)

    @Test
    fun aWholeChoiceIsWritten() {
        assertEquals(asked, Leak.from(JSONObject(asked.toJson().toString())))
        assertEquals(asked, DnsChoice.of(asked).putInto(asked))
        val c = DnsChoice("9.9.9.9", DnsChoice.TLS)
        assertNull(c.missing)
        assertEquals("9.9.9.9 over TLS", c.text)
        assertEquals(Leak(dnsServer = "9.9.9.9", dnsProtocol = "dot", blockQuic = true), c.putInto(asked))
        // The path is for HTTPS only, and nothing is said of the tunnel's own.
        assertEquals("", DnsChoice.of(asked).copy(over = DnsChoice.TLS).putInto(asked).dnsDohPath)
        assertEquals(Leak(blockQuic = true), DnsChoice("").putInto(asked))
        assertEquals(Leak(dnsServer = DNS_ANNOUNCED), DnsChoice(DNS_ANNOUNCED, DnsChoice.TLS, "x").putInto(Leak()))
    }

    @Test
    fun halfAChoiceChangesNothing() {
        val c = DnsChoice("10.0.0.54", DnsChoice.TLS)
        assertTrue(c.incomplete)
        assertTrue(c.missing!!.contains("10.0.0.54"))
        assertEquals(asked, c.putInto(asked))
        assertFalse(c.copy(name = "dns.example.org").incomplete)
        assertFalse(c.copy(over = "").incomplete)
    }

    @Test
    fun anEmptyAddressChangesNothing() {
        // The address is emptied to type another one, or "Another server" was only just picked.
        for (c in listOf(DnsChoice.of(asked).copy(server = ""), DnsChoice(own = true))) {
            assertTrue(c.incomplete && !c.nameMissing && c.missing!!.contains("address"))
            assertEquals(asked, c.putInto(asked))
        }
        assertNull(DnsChoice("").missing)
        assertNull(DnsChoice(DNS_ANNOUNCED).missing)
    }

    @Test
    fun whatIsTypedShowsUntilTheSettingChangesOtherwise() {
        val half = DnsChoice("10.0.0.54", DnsChoice.TLS)
        val d = DnsDraft(half, DnsChoice.of(half.putInto(asked)))
        assertEquals(half, d.shown(asked))
        assertEquals(half, d.shown(asked.copy(blockQuic = null)))
        assertEquals(DnsChoice("1.1.1.1"), d.shown(Leak(dnsServer = "1.1.1.1")))
        assertEquals(DnsChoice.of(asked), DnsDraft.of(asked).shown(asked))
    }

    @Test
    fun howAServerIsAskedIsInheritedWithIt() {
        assertEquals("dot", Leak().over(Leak(dnsServer = "9.9.9.9", dnsProtocol = "dot")).dnsProtocol)
        val l = Leak(dnsServer = "1.1.1.1").over(asked)
        assertEquals(listOf("1.1.1.1", "", "", ""), listOf(l.dnsServer, l.dnsProtocol, l.dnsTlsName, l.dnsDohPath))
    }
}
