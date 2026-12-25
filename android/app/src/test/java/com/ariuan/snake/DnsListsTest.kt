package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DnsListsTest {
    /** None and empty are different things, and both survive a save, as does what this app does not know. */
    @Test
    fun settings() {
        val c = Config.parse("""{"version":1,"dns_lists":{"doh_addresses":[],"canary_domains":["a.test"],"later":7}}""")
        assertNull(c.dnsLists.names)
        assertEquals(emptyList<String>(), c.dnsLists.addresses)
        assertEquals(listOf("a.test"), c.dnsLists.canary)
        val sent = c.toJson().getJSONObject("dns_lists")
        assertFalse(sent.has("doh_domains"))
        assertEquals(0, sent.getJSONArray("doh_addresses").length())
        assertEquals(7, sent.getInt("later"))
        assertFalse(Config().toJson().has("dns_lists"))
    }

    @Test
    fun draft() {
        val preset = DnsLists(listOf("# Google", "dns.google"), listOf("8.8.8.8"), listOf("use-application-dns.net"))
        val saved = DnsLists(addresses = emptyList())
        var d = DnsListsDraft.of(saved, preset)
        assertTrue(d.isPreset(DnsLists.Kind.Names))
        assertFalse(d.isPreset(DnsLists.Kind.Addresses))
        assertEquals(1, d.count(DnsLists.Kind.Names))
        assertTrue(d.changed.isEmpty)

        d = d.with(DnsLists.Kind.Names, "dns.google\n\nmy.dns.test\n").withPreset(DnsLists.Kind.Addresses)
        assertEquals(DnsLists(listOf("dns.google", "my.dns.test"), listOf("8.8.8.8")), d.changed)

        // The core leaves out what is the built-in list. A list changed elsewhere meanwhile stays.
        val now = saved.copy(canary = listOf("b.test"))
        assertEquals(DnsLists(d.changed.names, null, listOf("b.test")), now.with(DnsLists(d.changed.names), d.changed))
    }
}
