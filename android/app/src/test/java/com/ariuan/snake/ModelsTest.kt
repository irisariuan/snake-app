package com.ariuan.snake

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The fixtures are the Mac app's (mac/Tests/SnakeKitTests/Fixtures),
 * generated from the core's Go types: both apps must read the same JSON.
 */
class ModelsTest {
    private fun fixture(name: String): String =
        javaClass.classLoader!!.getResourceAsStream(name)!!.bufferedReader().readText()

    @Test
    fun readsStatus() {
        val s = Status.parse(fixture("status.json"))
        assertTrue(s.tunnels.isNotEmpty())
        assertTrue(s.version.isNotEmpty())
        // The fixture is from before "running" existed: a helper is always running.
        assertTrue(s.running)
    }

    @Test
    fun readsStatusAtHome() {
        val s = Status.parse(fixture("status-home.json"))
        assertEquals(MODE_CONNECTED, s.mode)
        assertEquals("home", s.home.state)
        assertEquals("3b6a 27bc ceb6 a42d", s.home.fingerprint)
        assertEquals(listOf("Tokyo apps", "Work"), s.home.policies.map { it.name })
        assertEquals(27, s.home.policies[0].tag)
        assertTrue(s.home.policies[1].restricted)
        assertEquals("tag", s.home.marking)
        assertEquals(listOf("Old one"), s.home.missing)
        assertTrue(s.tunnels.isEmpty())
    }

    @Test
    fun readsEmptyStatus() {
        val s = Status.parse(fixture("status-empty.json"))
        assertTrue(s.tunnels.isEmpty())
        assertEquals("off", s.home.state)
    }

    @Test
    fun readsStoppedStatus() {
        val s = Status.parse("""{"version":"dev","running":false,"mode":"isolated","interface":"","tunnels":[],"home":{"state":"off","policies":[]},"openvpn":false,"stats":{"Direct":0,"Tunnel":0,"Blocked":0,"Failed":0,"DNS":0}}""")
        assertFalse(s.running)
    }

    @Test
    fun readsRecords() {
        val r = Record.parseList(fixture("records.json"))
        assertEquals(2, r.size)
        assertEquals("github.com", r[0].name)
        assertEquals("home", r[0].via)
        assertEquals("Browser", r[0].policyName)
        assertEquals("", r[1].app)
        assertEquals("timeout", r[1].error)
        assertTrue(Record.parseList(fixture("records-empty.json")).isEmpty())
        assertTrue(Record.parseList("null\n").isEmpty())
    }

    @Test
    fun readsAnAndroidAppFromARecord() {
        val r = Record.parseList("""[{"time":"2026-12-12T09:40:01Z","network":"tcp","app":{"id":"com.android.chrome"},"dst":"1.2.3.4:443","verdict":{"action":"direct","matched":false},"via":"direct"}]""")
        assertEquals("com.android.chrome", r[0].app)
    }

    @Test
    fun configSurvivesReadingAndWriting() {
        for (name in listOf("config.json", "config-connected.json", "config-empty.json")) {
            val text = fixture(name)
            val c = Config.parse(text)
            val again = Config.parse(c.toJson().toString())
            assertEquals(name, c, again)
            // Nothing the core wrote is lost: every policy and tunnel
            // field of the fixture is still there after a round trip.
            val before = JSONObject(text)
            val after = c.toJson()
            assertEquals(name, before.optString("mode"), after.optString("mode"))
            val pb = before.optJSONArray("policies")
            val pa = after.getJSONArray("policies")
            assertEquals(name, pb?.length() ?: 0, pa.length())
            for (i in 0 until pa.length()) {
                val keys = pb!!.getJSONObject(i).keys().asSequence().toSet()
                assertEquals("$name policy $i", keys, pa.getJSONObject(i).keys().asSequence().toSet())
            }
            val tb = before.optJSONArray("tunnels")
            val ta = after.getJSONArray("tunnels")
            assertEquals(name, tb?.length() ?: 0, ta.length())
            for (i in 0 until ta.length()) {
                assertEquals("$name tunnel $i", tb!!.getJSONObject(i).toString(), ta.getJSONObject(i).toString())
            }
        }
    }

    @Test
    fun connectedConfig() {
        val c = Config.parse(fixture("config-connected.json"))
        assertEquals(MODE_CONNECTED, c.mode)
        assertEquals("Tokyo apps", c.policies[0].routerPolicy)
        assertTrue(c.policies[0].killSwitch)
        // The one router of older versions becomes a saved router in
        // the group "Home", as in the core.
        assertEquals(1, c.routers.size)
        assertEquals("Home", c.routers[0].name)
        assertEquals("Home", c.routers[0].group)
        assertFalse(c.toJson().has("router"))
        assertTrue(c.tunnels.isEmpty())
    }

    @Test
    fun savedRoutersAndGroupPolicies() {
        val text = """{"version":1,"mode":"connected","tunnels":[],"rule_lists":[],"router_port":9444,
            "policies":[{"id":1,"name":"Browsers","enabled":true,"router_policy":"Tokyo apps","router_policies":{"Office":"Work","Cafe":""}}],
            "routers":[{"key":"a2V5MQ==","name":"Flat","group":"Home","tags":["fibre"]},{"key":"a2V5Mg==","name":"Desk","port":9445,"group":"Office"}]}"""
        val c = Config.parse(text)
        assertEquals(listOf("Home", "Office"), c.routerGroups)
        assertEquals(9444, c.routerPort)
        assertEquals(listOf("fibre"), c.routers[0].tags)
        assertEquals(9445, c.savedRouter("a2V5Mg==")?.port)
        val p = c.policies[0]
        assertEquals("Work", p.routerPolicyFor("Office"))
        assertEquals("", p.routerPolicyFor("Cafe"))
        assertEquals("Tokyo apps", p.routerPolicyFor("Home"))
        assertEquals(setOf("Tokyo apps", "Work"), p.routerPolicyNames)
        assertEquals(c, Config.parse(c.toJson().toString()))
        assertEquals("", c.toJson().getJSONArray("policies").getJSONObject(0).getJSONObject("router_policies").getString("Cafe"))
    }

    @Test
    fun newPoliciesStartWithTheKillSwitchOn() {
        val c = Config(policies = listOf(Policy(id = 4, name = "a"), Policy(id = 2, name = "b")))
        val p = c.newPolicy()
        assertEquals(5, p.id)
        assertTrue(p.killSwitch)
    }

    @Test
    fun tunnelIds() {
        val c = Config(tunnels = listOf(Tunnel(id = "tokyo", name = "Tokyo", type = TYPE_WIREGUARD)))
        assertEquals("tokyo-2", c.newTunnelId("Tokyo"))
        assertEquals("my-vpn-1", c.newTunnelId("My VPN #1"))
        assertEquals("tunnel", c.newTunnelId("東京"))
    }

    @Test
    fun tunnelTypes() {
        assertEquals(TYPE_WIREGUARD, tunnelTypeOf("# home\n[Interface]\nPrivateKey = x\n"))
        assertEquals(TYPE_OPENVPN, tunnelTypeOf("client\nremote vpn.example.com 1194\n"))
        assertTrue(asksForSignIn("client\nauth-user-pass\n"))
        assertFalse(asksForSignIn("client\nauth-user-pass creds.txt\n"))
    }

    @Test
    fun appRules() {
        assertEquals("id:com.android.chrome", appRule("com.android.chrome"))
        assertEquals("com.android.chrome", packageOfRule("id:com.android.chrome"))
        assertEquals("com.android.chrome", packageOfRule(" ID: com.android.chrome "))
        assertNull(packageOfRule("/Applications/Safari.app"))
        assertNull(packageOfRule("name:curl"))
    }

    @Test
    fun errors() {
        assertEquals("mode: unknown", apiError("""{"error":"mode: unknown"}"""))
        assertEquals("plain", apiError("plain"))
    }
}
