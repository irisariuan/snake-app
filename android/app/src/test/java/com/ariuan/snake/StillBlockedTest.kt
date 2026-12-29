package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The same cases as mac/Tests/SnakeKitTests/StillBlockedTests.swift. */
class StillBlockedTest {
    /** "Wide" blocks QUIC and IPv6, between two policies of the other exit. */
    private val config = Config(
        useExits = true,
        routers = listOf(RouterLink(key = "R", name = "Flat")),
        exits = listOf(
            Exit("e1", "Strict", tunnels = listOf("a"), leak = Leak(blockQuic = true, ipv6 = LEAK_IPV6_BLOCK)),
            Exit("e2", "Open", tunnels = listOf("a")),
        ),
        policies = listOf("Above" to "e2", "Wide" to "e1", "Below" to "e2").mapIndexed { i, (name, exit) ->
            Policy(id = i + 1, name = name, exit = exit, domains = listOf("$i.example"))
        },
    )
    private val open = LeakOwner.OfExit("e2")
    private val some = "Still blocked for “Below” because of a policy higher in the list: “Wide”"
    private val all = "Still blocked because of a policy higher in the list: “Wide”"

    private fun Config.quic(key: String? = null) = stillBlocked(WideOption.QUIC, open, key)
    private fun with(wide: Policy.() -> Policy) = config.copy(policies = config.policies.map { if (it.id == 2) it.wide() else it })
    private fun strict(edit: Exit.() -> Exit) = config.copy(exits = config.exits.map { if (it.id == "e1") it.edit() else it })

    @Test
    fun saysWhichPolicy() {
        assertEquals(some, config.quic())
        assertEquals(some, config.stillBlocked(WideOption.IPV6, open, null))
        assertNull(config.stillBlocked(WideOption.DOT, open, null))
        assertNull(config.stillBlocked(WideOption.DOH, open, null))
        // Its own exit's switch is the one shown.
        assertNull(config.stillBlocked(WideOption.QUIC, LeakOwner.OfExit("e1"), null))
        assertNull(config.stillBlocked(WideOption.QUIC, LeakOwner.OfExit("new"), null))
        assertEquals(all, config.stillBlocked(WideOption.QUIC, LeakOwner.OfPolicy(3), null))
        assertNull(config.stillBlocked(WideOption.QUIC, LeakOwner.OfPolicy(1), null))
        assertEquals(all, config.copy(policies = config.policies.drop(1)).quic())
    }

    @Test
    fun onlyWhereItCounts() {
        // For its own apps only.
        assertNull(with { copy(apps = listOf("name:Browser")) }.quic())
        assertNull(with { copy(apps = listOf("[tag=b;route=false]:name:Browser"), domains = listOf("app[tag=b]:b.example")) }.quic())
        assertEquals(some, with { copy(apps = listOf("[tag=b;route=false]:name:Browser")) }.quic())
        assertNull(with { copy(domains = listOf("app:(name:Browser):b.example")) }.quic())
        // An app that it leaves out.
        val out = with { copy(excludeApps = listOf("name:Browser")) }
        assertEquals(some, out.quic())
        assertNull(out.copy(policies = out.policies.map { if (it.id == 3) it.copy(apps = listOf("name:Browser")) else it }).quic())
        assertNull(out.copy(policies = out.policies.map { if (it.id == 3) it.copy(apps = listOf("[tag=b]:name:Browser")) else it }).quic())
        // One above takes everything, or it does itself.
        fun above(edit: Policy.() -> Policy) = config.copy(policies = config.policies.map { if (it.id == 1) it.edit() else it })
        assertNull(above { copy(allTraffic = true) }.quic())
        assertEquals(some, above { copy(allTraffic = true, enabled = false) }.quic())
        assertEquals(some, with { copy(allTraffic = true) }.quic())
        // Off, or without a tunnel.
        assertNull(with { copy(enabled = false) }.quic())
        assertNull(strict { copy(kind = ExitKind.DIRECT) }.quic())
        assertNull(strict { copy(leak = Leak()) }.quic())
        // By a rule list.
        val listed = with { copy(domains = listOf("app:(name:Browser):b.example"), lists = listOf("L")) }
        assertEquals(some, listed.copy(ruleLists = listOf(RuleList(name = "L", asns = listOf(64496)))).quic())
    }

    @Test
    fun goesByThePlaceAndProfile() {
        val router = strict { copy(kind = ExitKind.ROUTER, router = "R") }
        // On the router's own network the router carries it.
        assertEquals(listOf(some, null, some), listOf(null, "R", "other").map { router.quic(it) })
        val home = Profile(1, "Home", routers = listOf("R"), policies = listOf(1, 3))
        val c = config.copy(profiles = listOf(home))
        assertEquals(some, c.quic())
        assertNull(c.quic("R"))
        assertNull(config.copy(profiles = listOf(home.copy(policies = listOf(1, 2, 3), exits = mapOf(2 to "e2", 3 to "e1")))).quic("R"))
    }
}
