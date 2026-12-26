package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The same cases as mac/Tests/SnakeKitTests/ExitsTests.swift. */
class ExitsTest {
    private val config = Config(
        useExits = true,
        tunnels = listOf("a", "b").map { Tunnel(id = it, name = it.uppercase(), type = "wireguard") },
        routers = listOf(RouterLink(key = "R", name = "Flat", tunnel = "b")),
        exits = listOf(
            Exit("e1", "One", tunnels = listOf("a"), killSwitch = true),
            Exit("e2", "Flat", ExitKind.ROUTER, router = "R", routerPolicy = "Apps"),
        ),
        policies = listOf(Policy(id = 1, name = "P", exit = "e1"), Policy(id = 2, name = "Q", exit = Exit.BLOCK_ID)),
        profiles = listOf(
            Profile(1, "Home", routers = listOf("R"), policies = listOf(1, 2), exits = mapOf(1 to "e2")),
            Profile(2, "Away"),
        ),
    )

    @Test
    fun readsAndWrites() {
        val sent = config.sent()
        assertTrue(sent.getBoolean("exits_known") && sent.getBoolean("use_exits"))
        assertEquals("e2", sent.getJSONArray("profiles").getJSONObject(0).getJSONObject("exits").getString("1"))
        assertEquals("router", sent.getJSONArray("exits").getJSONObject(1).getString("kind"))
        assertFalse(sent.getJSONArray("exits").getJSONObject(0).has("kind"))
        assertEquals(config, Config.parse(sent.toString()))
        assertFalse(Config().sent().has("exits_known"))
        // A setting not known here stays.
        val newer = """{"version":1,"exits":[{"id":"e1","name":"One","new":1,"missing":[{"kind":"tunnel","id":"x","name":"B","type":"own"}]}]}"""
        val e = Config.parse(newer).toJson().getJSONArray("exits").getJSONObject(0)
        assertEquals(1, e.getInt("new"))
        assertEquals("x", e.getJSONArray("missing").getJSONObject(0).getString("id"))
    }

    @Test
    fun goesByTheProfilesExit() {
        val p = config.policies[0]
        assertEquals(listOf("e1", "e2", "e1"), listOf(null, 1, 2).map { config.exitOf(p, it) })
        val away = config.effective(p, 2)
        assertTrue(away.tunnels == listOf("a") && away.killSwitch == true)
        val home = config.effective(p, 1)
        assertEquals(ACTION_VIA, home.action)
        assertEquals(Place(PLACE_ROUTER_POLICY, routerPolicy = "Apps"), home.atRouters["R"])
        assertEquals("", config.exitOf(p.copy(from = Origin("R")), 1))
    }

    @Test
    fun choosesATunnelOrRouterAlone() {
        val c = config.withWay(Exit.onlyTunnel("a"), config.policies[1], null)
            .withWay(Exit.onlyTunnel("b"), config.policies[0], 2)
            .withWay(Exit.onlyRouter("R"), config.policies[1], 1)
        assertEquals(listOf("a"), c.exit(c.policies[1].exit)!!.tunnels)
        val s = c.settleExits()
        assertEquals("e1", s.policies[1].exit)
        assertTrue(s.exits.size == 4 && s.exits.last().killSwitch)
        assertEquals(listOf("b"), s.exit(s.exitOf(s.policies[0], 2))!!.tunnels)
        // "Flat" leads to one of the router's policies, so this is another.
        assertEquals("Flat 2", s.exit(s.exitOf(s.policies[1], 1))!!.name)
        assertEquals(s, s.settleExits())
    }

    @Test
    fun profilesSayOnlyWhatIsOther() {
        assertEquals(emptyMap<Int, String>(), config.withWay("e1", config.policies[0], 1).profiles[0].exits)
        val c = config.withoutExit("e2", "e1")
        assertTrue(c.profiles[0].exits.isEmpty() && c.exits.map { it.id } == listOf("e1"))
        val d = config.withoutPolicy(1)
        assertTrue(d.profiles[0].exits.isEmpty() && d.profiles[0].policies == listOf(2))
        assertEquals(listOf(2), config.withWay(null, config.policies[0], 1).profiles[0].policies)
    }

    @Test
    fun deletesATunnel() {
        assertEquals(listOf("e1"), config.exitsKeeping("a").map { it.id })
        assertEquals(listOf("e2"), config.exitsKeeping("b").map { it.id })
        assertTrue(config.deleteProblem("a")!!.text.contains("One"))
        val c = config.withExit(Exit("e3", "Spare", tunnels = listOf("b")))
        assertEquals(listOf("e2"), c.exitsKeeping("b").map { it.id })
        assertEquals(listOf("e1", "e2"), c.withoutTunnel("b").exits.map { it.id })
    }

    @Test
    fun forgetsARouter() {
        fun gone(change: (Exit) -> Exit) =
            config.copy(exits = config.exits.map { if (it.id == "e2") change(it) else it }).forgetRouter("R")
        val c = gone { it }
        assertTrue(c.exits.map { it.id } == listOf("e1") && c.exitOf(c.policies[0], 1) == Exit.DIRECT_ID)
        assertEquals(Exit.BLOCK_ID, gone { it.copy(fallback = FALLBACK_BLOCK) }.let { it.exitOf(it.policies[0], 1) })
        val t = gone { it.copy(tunnels = listOf("a")) }
        assertTrue(t.exits[1].kind == ExitKind.TUNNELS && t.exits[1].router.isEmpty() && t.exitOf(t.policies[0], 1) == "e2")
    }

    @Test
    fun savedByTheCoreInItsWay() {
        // It writes the older settings by the exits.
        val has = config.copy(policies = listOf(config.policies[0].copy(tunnels = listOf("a")), config.policies[1].copy(action = "block")))
        assertTrue(has.holds(config))
        assertFalse(has.copy(exits = has.exits.map { it.copy(killSwitch = false) }).holds(config))
    }

    /** Blocked for want of a way, it opens only when it has one. */
    @Test
    fun blockedStaysBlocked() {
        val waits = config.exits[1].copy(missing = listOf(Missing(Missing.CHOICE)))
        val c = config.copy(routers = listOf(config.routers[0].copy(tunnel = "")), exits = listOf(config.exits[0], waits))
        assertTrue(c.withExit(waits.copy(name = "Other")).exits[1].let { it.missing.size == 1 && it.holds })
        assertTrue(c.detail(waits, "this phone").endsWith("else blocked"))
        assertEquals(Exit.BLOCK_ID, c.forgetRouter("R").let { it.exitOf(it.policies[0], 1) })
        assertTrue(config.withExit(waits).exits[1].missing.isEmpty())
        // One with a tunnel left keeps to that.
        val left = waits.copy(tunnels = listOf("a"), missing = listOf(Missing(Missing.TUNNEL, name = "X")))
        assertTrue(c.copy(exits = listOf(c.exits[0], left)).forgetRouter("R").exits[1].let { it.kind == ExitKind.TUNNELS && it.holds && !it.killSwitch })
    }

    /** "Block" without the router is a kill switch, also on the router's own network. */
    @Test
    fun blocksOnTheRoutersNetworkToo() {
        val shut = config.exits[1].copy(killSwitch = false, fallback = FALLBACK_BLOCK)
        assertEquals(true, shut.give(config.policies[0]).killSwitch)
        assertTrue(config.withExit(shut).exits[1].killSwitch)
        // Not of a router any more.
        val e = config.withExit(shut.copy(kind = ExitKind.TUNNELS, tunnels = listOf("a"), missing = listOf(Missing(Missing.ROUTER, name = "Q")))).exits[1]
        assertTrue(e.missing.isEmpty() && !e.killSwitch && e.router.isEmpty())
    }

    @Test
    fun aProfileKeepsWhatWasMadeMeanwhile() {
        val c = config.copy(useExits = true, profiles = listOf(config.profiles[0].copy(routers = listOf("R")), config.profiles[1].copy(routers = listOf("S"))))
        val old = c.profiles[0].copy(name = "New", routers = listOf("R", "S"), exits = emptyMap())
        assertEquals(c.profiles[0].copy(name = "New"), c.withMade(old, old))
        // An exit chosen meanwhile stays.
        assertEquals(Exit.BLOCK_ID, c.withMade(old.copy(exits = mapOf(1 to Exit.BLOCK_ID)), old).exits[1])
        // One linked in the editor moves here.
        assertEquals(listOf("R", "S"), c.withMade(old, old.copy(routers = listOf("R"))).routers)
        assertEquals(old, c.copy(useExits = false).withMade(old, old))
    }

    @Test
    fun anEditorKeepsWhatWasMadeMeanwhile() {
        val old = config.policies[0].copy(exit = "", name = "New name")
        val way = config.copy(policies = listOf(old), profiles = listOf(config.profiles[1])).waysOf(1)
        val c = config.saving(old, way)
        assertTrue(c.policies[0].name == "New name" && c.policies[0].exit == "e1")
        assertEquals(config.profiles, c.profiles)
        // Chosen in the editor, it counts; the new profile stays.
        val d = config.saving(old.copy(exit = Exit.BLOCK_ID), way)
        assertTrue(d.policies[0].exit == Exit.BLOCK_ID && d.profiles == config.profiles)
        // In a profile that came meanwhile it goes on as it went, or as the person said there.
        val e = config.copy(profiles = config.profiles + Profile(9, "New", policies = listOf(1)))
        val own = config.waysOf(1)
        val p = e.policies[0]
        assertEquals("e1", e.saving(p.copy(exit = Exit.DIRECT_ID), own).let { it.exitOf(it.policies[0], 9) })
        val (q, way9) = own.choosing(Exit.BLOCK_ID, p, 9)
        assertEquals(Exit.BLOCK_ID, e.saving(q, way9).let { it.exitOf(it.policies[0], 9) })
        // Nothing is left over without a change, and off counts too.
        assertEquals(e, e.saving(p, own))
        val (r, met) = own.meeting(e, p)
        assertTrue(met.isOn(r, 9))
        assertFalse(1 in met.switched(false, r, 9).let { e.saving(it.first, it.second) }.profile(9)!!.policies)
        // Exits that were made while it was open are shown and can be changed.
        val (made, ways) = way.meeting(config, old)
        assertTrue(made.exit == "e1" && ways == config.waysOf(1))
        // A profile that comes before its exits are made keeps its own.
        val soon = e.copy(policies = e.policies.map { it.copy(exit = "") })
        val (w, waiting) = own.meeting(soon, p)
        assertTrue(waiting.isOn(w, 9))
        val (all, everywhere) = waiting.choosingAll(Exit.DIRECT_ID, w)
        val then = e.copy(profiles = e.profiles.map { if (it.id == 9) it.copy(exits = mapOf(1 to Exit.BLOCK_ID)) else it })
        assertEquals(Exit.BLOCK_ID, waiting.meeting(then, w).let { (r, met) -> met.exit(r, 9) })
        assertEquals(Exit.DIRECT_ID, everywhere.meeting(then, all).let { (r, met) -> met.exit(r, 9) })
        assertTrue(!soon.hasExits && then.hasExits)
    }

    @Test
    fun makingExitsIsOneSave() {
        val sent = config.copy(exits = emptyList(), policies = config.policies.map { it.copy(exit = "") }, profiles = config.profiles.map { it.copy(exits = emptyMap()) })
        val has = config.copy(profiles = config.profiles + Profile(3, "Router"), defaultProfile = 3)
        assertTrue(has.holds(sent))
        assertFalse(has.copy(policies = has.policies.map { it.copy(name = "Else") }).holds(sent))
        // The core may say outright that an exit is one of tunnels.
        assertFalse(Config.answer("""{"version":1,"exits":[{"id":"e1","name":"One","kind":"tunnels"}]}""").newer)
    }

    @Test
    fun newPolicies() {
        var c = config
        assertEquals("e1", c.newPolicy(false).exit)
        // One that lets traffic out without its tunnel is not the usual one.
        assertEquals("tunnel:b", c.copy(exits = c.exits.map { it.copy(killSwitch = false) }).newPolicy(false).exit)
        c = c.copy(exits = emptyList())
        assertEquals("tunnel:a", c.newPolicy(false).exit)
        c = c.copy(tunnels = emptyList())
        assertEquals("router:R", c.newPolicy(false).exit)
        assertEquals("", c.copy(routers = emptyList()).newPolicy(false).exit)
    }

    @Test
    fun exitsInTheEditor() {
        var p = Policy(id = 1, name = "a", exit = "e1")
        val c = Config(policies = listOf(p), profiles = listOf(Profile(1, "Home", policies = listOf(1), exits = mapOf(1 to "e2")), Profile(2, "Away", policies = listOf(1))))
        var way = c.waysOf(1)
        assertTrue(way.single(p) == "" && way.exit(p, 1) == "e2" && way.exit(p, 2) == "e1")
        // Its own exit is only for while no profile runs: the others stay.
        way.choosing("e3", p, null).let { p = it.first; way = it.second }
        assertTrue(p.exit == "e3" && way.exit(p, 1) == "e2" && way.exit(p, 2) == "e1")
        way.switched(false, p, 1).let { p = it.first; way = it.second }
        val d = c.copy(policies = listOf(p)).withWays(way, 1)
        assertTrue(d.profiles[0].policies.isEmpty() && d.profiles[1].exits == mapOf(1 to "e1"))
        way.choosingAll("e2", p).let { p = it.first; way = it.second }
        assertTrue(way.single(p) == "e2" && !way.isOn(p, 1))
        assertTrue(c.copy(policies = listOf(p)).withWays(way, 1).profiles.all { it.exits.isEmpty() })
        // The first choice of a new one is its own exit too.
        val (new, its) = PolicyExits(setOf(1)).choosing("e1", Policy(id = 2, name = "b"), 1)
        assertTrue(new.exit == "e1" && its.other.isEmpty())
    }
}
