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
    fun policyWays() {
        val st = Status.parse("""{"running":true,"policies":[{"id":1,"state":"router","text":"Connected through router \u201cHome\u201d to \u201cSnakey Tunnel\u201d"},{"id":2,"state":"off","text":"Off"}]}""")
        val c = Config(policies = listOf(Policy(id = 1, name = "A"), Policy(id = 2, name = "B"), Policy(id = 3, name = "C", enabled = false)))
        assertEquals("Connected through router \u201cHome\u201d to \u201cSnakey Tunnel\u201d", policyWayLine(c.policies[0], c, st, null))
        // Just switched on here: the core has not said yet.
        assertEquals("Connecting", policyWayLine(c.policies[1], c, st, null))
        assertEquals("Off", policyWayLine(c.policies[2], c, st, null))
        assertEquals("Paused", policyWayLine(c.policies[0], c, st.copy(paused = Paused("")), null))
        assertNull(policyWayLine(c.policies[0], c, Status(), null))
        val r = Record.parseList("""[{"time":"t","network":"tcp","app":{},"dst":"1.2.3.4:443","verdict":{"action":"router"},"via":"router:X","straight":true,"way":"Connected straight to the server of \u201cX\u201d"},{"time":"t","network":"udp","app":{},"dst":"1.1.1.1:53","verdict":{},"via":"wg","lookup":true,"way":"x"}]""")
        assertTrue(r[0].straight)
        assertEquals("Connected straight to the server of \u201cX\u201d", r[0].went)
        assertEquals("", r[1].went)
    }

    @Test
    fun saysWhereAConnectionGoes() {
        val c = Config(tunnels = listOf(Tunnel(id = "a", name = "Tokyo", type = "wireguard"), Tunnel(id = "b", name = "Office", type = "wireguard")))
        fun say(json: String) = Verdict.parse(json).describe(c)
        assertEquals("No policy matches it. It goes out directly.", say("""{"action":"direct","matched":false}"""))
        assertEquals("Policy \u201cAds\u201d (rule ads.example.org) blocks it.", say("""{"action":"block","policy_name":"Ads","rule":"ads.example.org","matched":true,"place":"away"}"""))
        assertEquals("Policy \u201cBank\u201d (the app itself) sends it out directly.", say("""{"action":"direct","policy_name":"Bank","rule":"app","matched":true}"""))
        val both = say("""{"action":"tunnel","policy_name":"Work","tunnels":["a","b"],"kill_switch":true,"rule":"all","matched":true}""")
        assertEquals("Policy \u201cWork\u201d (all traffic) sends it through ${c.tunnelName("a")}, then ${c.tunnelName("b")}. When no tunnel works, it is blocked.", both)
        assertEquals("Policy \u201cW\u201d is for the router \u201cHome\u201d and tries ${c.tunnelName("a")}, then ${c.tunnelName("b")}. When no tunnel works, it goes out directly.", say("""{"action":"tunnel","policy_name":"W","tunnels":["a","b"],"via":"Home","matched":true}"""))
        assertEquals("Policy \u201cW\u201d is for the router \u201cHome\u201d, but has no tunnel to it.", say("""{"action":"tunnel","policy_name":"W","via":"Home","matched":true}"""))
        assertEquals("Policy \u201cW\u201d has no tunnel to send it through.", say("""{"action":"tunnel","policy_name":"W","tunnels":null,"matched":true}"""))
        assertEquals("Policy \u201cW\u201d hands it to the router\u2019s policy \u201cTV\u201d.\nDecided for the network of \u201cHome\u201d.", say("""{"action":"router","policy_name":"W","router_policy":"TV","matched":true,"place":"Home"}"""))
    }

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
    fun activityRowsKeepTheirKeys() {
        fun rec(time: String, dst: String) = Record(time = time, network = "tcp", app = "a", dst = dst, name = "", action = "direct", policyName = "", via = "direct", error = "")
        // Newest first, two alike in the same instant.
        val before = listOf(rec("09:00:02", "b"), rec("09:00:01", "a"), rec("09:00:01", "a"), rec("09:00:00", "old"))
        val keys = Record.rowKeys(before)
        assertEquals(4, keys.toSet().size)
        // A new record, one more alike, and the oldest dropped.
        val after = Record.rowKeys(listOf(rec("09:00:03", "c"), rec("09:00:02", "b"), rec("09:00:01", "a"), rec("09:00:01", "a"), rec("09:00:01", "a")))
        assertEquals(keys.take(3), after.subList(1, 4))
        assertEquals(5, after.toSet().size)
        // A row that changes (an answer came, or none did) is still the same row.
        assertEquals(keys, Record.rowKeys(before.map { it.copy(noAnswer = true, tookMs = 5) }))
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
                // The interception rules and lists are always sent, so that emptying them counts.
                assertEquals("$name policy $i", keys + "mitm" + "content" + "mitm_lists" + "mitm_auto", pa.getJSONObject(i).keys().asSequence().toSet())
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
        assertEquals(true, c.policies[0].killSwitch)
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
        assertEquals(true, p.killSwitch)
        assertTrue(p.toJson().getJSONObject("leak").getBoolean("webrtc"))
        // Encrypted DNS is refused, as a default: the device-wide choice still wins over it.
        assertEquals(Leak(blockDot = true, blockDoh = true, webRtc = true), p.leak)
        assertEquals(null, c.copy(blockDot = BLOCK_NEVER).chosen(p.leak).blockDot)
        assertEquals(null, c.copy(blockDoh = BLOCK_NEVER).chosen(p.leak).blockDoh)
        // The switches in the policy turn it off, also after a save.
        val off = c.copy(policies = listOf(p.copy(name = "c", leak = p.leak.choosingDot(false).choosingDoh(false))))
        val read = Config.parse(off.toJson().toString()).policies.first().leak
        assertEquals(listOf(false, false), listOf(read.blockDot, read.blockDoh))
    }

    private val key = "O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik="
    private val placesJson = """
        {"version":1,"mode":"isolated","future_setting":{"a":[1,2]},
         "tunnels":[{"id":"tokyo","name":"Tokyo","type":"wireguard","enabled":true,"conf":"x"},{"id":"office","name":"","type":"wireguard","enabled":true,"conf":"x"}],
         "policies":[
          {"id":1,"name":"A","enabled":true,"future":7,"at_routers":{"$key":{"action":"router_policy","router_policy":"Tokyo apps"}},
           "other_routers":{"action":"direct"},"leak":{"block_quic":true,"ipv6":"block"},"folder":"Office","asns":[13335],"exclude_apps":["id:a.b"]},
          {"id":2,"name":"B","enabled":true,"action":"via","via":"$key","via_fallback":"block","kill_switch":false,"all_traffic":true},
          {"id":3,"name":"C","enabled":true,"action":"block","folder":"Office"},
          {"id":4,"name":"D","enabled":true,"tunnels":["tokyo"]}],
         "rule_lists":[],"block_dot":"always","doh_canary":false,"other_dns":"tokyo",
         "global":{"tunnels":["tokyo"],"kill_switch":true,"leak":{"block_dot":true,"dns_server":"9.9.9.9"}},
         "folders":[{"name":"Office","off":true,"tunnels":["office"],"leak":{"dns_server":"announced","block_dot":false,"own_dot":true}},{"name":"Empty"}],
         "routers":[{"key":"$key","name":"Flat","group":"Home","tunnel":"tokyo","offered":["Tokyo apps"],"policies":{"4":"Old"}}]}
    """

    @Test
    fun placesFoldersAndLeakSurviveReadingAndWriting() {
        val c = Config.parse(placesJson)
        val a = c.policies[0]
        assertEquals(Place(PLACE_ROUTER_POLICY, routerPolicy = "Tokyo apps"), a.atRouters[key])
        assertEquals(Place(ACTION_DIRECT), a.otherRouters)
        assertEquals(Leak(blockQuic = true, ipv6 = LEAK_IPV6_BLOCK), a.leak)
        assertNull(a.killSwitch)
        assertEquals(listOf(13335L), a.asns)
        val b = c.policies[1]
        assertEquals(ACTION_VIA, b.action)
        assertEquals(key, b.via)
        assertEquals(FALLBACK_BLOCK, b.viaFallback)
        assertEquals(false, b.killSwitch)
        assertTrue(b.allTraffic)
        assertEquals(BLOCK_ALWAYS, c.blockDot)
        assertEquals(false, c.dohCanary)
        assertEquals("tokyo", c.otherDns)
        assertEquals("tokyo", c.routers[0].tunnel)
        assertEquals(listOf("Tokyo apps"), c.routers[0].offered)

        // Written and read again it is the same, and what this app does
        // not know (a newer core's settings) is still there.
        val text = c.toJson().toString()
        assertEquals(c, Config.parse(text))
        val o = JSONObject(text)
        assertEquals(2, o.getJSONObject("future_setting").getJSONArray("a").getInt(1))
        assertEquals(7, o.getJSONArray("policies").getJSONObject(0).getInt("future"))
        assertEquals("Old", o.getJSONArray("routers").getJSONObject(0).getJSONObject("policies").getString("4"))
        // Unset stays unset: no kill_switch key for a policy that inherits.
        assertFalse(o.getJSONArray("policies").getJSONObject(0).has("kill_switch"))
        assertFalse(o.getJSONArray("policies").getJSONObject(3).has("leak"))
    }

    @Test
    fun policySettingsComeFromTheFolderThenGlobal() {
        val c = Config.parse(placesJson)
        val (a, b, _, d) = c.policies
        // A is in Office: the folder's tunnels, the global kill switch.
        assertEquals(listOf("office"), c.tunnelsOf(a))
        assertTrue(c.killSwitchOf(a))
        val leak = a.leak.over(c.inherited(a).leak)
        assertEquals(DNS_ANNOUNCED, leak.dnsServer)
        assertEquals(false, leak.blockDot)
        assertEquals(true, leak.blockQuic)
        // B is in no folder and says no itself.
        assertEquals(listOf("tokyo"), c.tunnelsOf(b))
        assertFalse(c.killSwitchOf(b))
        assertEquals("9.9.9.9", c.inherited(b).leak.dnsServer)
        // D chooses its own tunnels.
        assertEquals(listOf("tokyo"), c.tunnelsOf(d))
        // A folder that is off turns its policies off.
        assertFalse(c.isOn(a))
        assertTrue(c.isOn(b))
    }

    @Test
    fun whatAPolicyDoesAtARouter() {
        val c = Config.parse(placesJson)
        val (a, b, block, d) = c.policies
        assertEquals(Place(PLACE_ROUTER_POLICY, routerPolicy = "Tokyo apps"), a.placeAt(key, MODE_CONNECTED))
        // No choice for another router: the one for other routers.
        assertEquals(Place(ACTION_DIRECT), a.placeAt("other", MODE_CONNECTED))
        // Handing connections to the router whose network this is: it decides.
        assertEquals(Place(PLACE_ROUTER_DECIDES), b.placeAt(key, MODE_CONNECTED))
        assertEquals(Place(ACTION_VIA, via = key), b.placeAt("other", MODE_CONNECTED))
        // Unset: block does as away, a tunnel policy leaves it to the router.
        assertEquals(Place(ACTION_BLOCK), block.placeAt(key, MODE_CONNECTED))
        assertEquals(Place(PLACE_ROUTER_DECIDES), d.placeAt(key, MODE_CONNECTED))
        // Alone, it keeps the device's own tunnels; a choice still counts.
        assertEquals(Place(ACTION_TUNNEL), d.placeAt(key, MODE_ISOLATED))
        assertEquals(Place(PLACE_ROUTER_DECIDES), b.placeAt(key, MODE_ISOLATED))
        assertEquals(Place(PLACE_ROUTER_POLICY, routerPolicy = "Tokyo apps"), a.placeAt(key, MODE_ISOLATED))
    }

    @Test
    fun oneRuleList() {
        val p = Config.parse(placesJson).policies[0].copy(apps = listOf("id:x.y"), domains = listOf("example.com"), cidrs = listOf("10.0.0.0/8"))
        assertEquals(
            listOf(RuleKind.App, RuleKind.ExcludedApp, RuleKind.Site, RuleKind.Asn, RuleKind.Range),
            p.rules.map { it.kind },
        )
        assertEquals(Rule(RuleKind.Asn, "13335"), typedRule(" AS13335 "))
        assertEquals(Rule(RuleKind.Asn, "64512"), typedRule("64512"))
        assertEquals(Rule(RuleKind.Range, "203.0.113.0/24"), typedRule("203.0.113.0/24"))
        assertEquals(Rule(RuleKind.Range, "192.0.2.7"), typedRule("192.0.2.7"))
        assertEquals(Rule(RuleKind.Range, "2001:db8::/32"), typedRule("2001:db8::/32"))
        assertEquals(Rule(RuleKind.Site, "*.example.org"), typedRule("*.example.org"))
        assertEquals(Rule(RuleKind.Site, "asda.com"), typedRule("asda.com"))
        assertNull(typedRule("  "))
        // Adding twice changes nothing; an app is either taken or excluded.
        val q = p.with(Rule(RuleKind.Asn, "13335")).with(Rule(RuleKind.Site, "b.example")).with(Rule(RuleKind.ExcludedApp, "id:x.y"))
        assertEquals(listOf(13335L), q.asns)
        assertEquals(listOf("example.com", "b.example"), q.domains)
        assertTrue(q.apps.isEmpty())
        assertEquals(listOf("id:a.b", "id:x.y"), q.excludeApps)
        assertEquals(p, p.with(Rule(RuleKind.Range, "192.0.2.0/24")).without(Rule(RuleKind.Range, "192.0.2.0/24")))
        assertTrue(q.without(Rule(RuleKind.Asn, "13335")).asns.isEmpty())
    }

    @Test
    fun appRulesByFileLocation() {
        assertEquals(Rule(RuleKind.App, "folder:/system"), typedRule("folder:/system"))
        assertEquals(Rule(RuleKind.App, "exact:/product/app/Chrome/Chrome.apk"), typedRule(" exact:/product/app/Chrome/Chrome.apk "))
        assertEquals(Rule(RuleKind.App, "where:/data/app/**/com.example.*"), typedRule("app:where:/data/app/**/com.example.*"))
        assertEquals(Rule(RuleKind.ExcludedApp, "folder:/system"), typedRule("!app:folder:/system"))
        assertEquals(Rule(RuleKind.ExcludedApp, "where:~/priv-app/"), typedRule("!where:~/priv-app/"))
        assertEquals(Rule(RuleKind.App, "id:com.example"), typedRule("app:id:com.example"))
        assertNull(typedRule("app:"))
        // A site whose name starts like a keyword is still a site.
        assertEquals(Rule(RuleKind.Site, "folder.example.com"), typedRule("folder.example.com"))
        assertEquals("folder", locationOf("Folder:/system"))
        assertEquals("where", locationOf("where:re:^/system/"))
        assertNull(locationOf("id:com.example"))
        val p = Policy(1, "P").with(typedRule("folder:/system")!!).with(typedRule("!exact:/system/app/A/A.apk")!!)
        assertEquals(listOf("folder:/system"), p.apps)
        assertEquals(listOf("exact:/system/app/A/A.apk"), p.excludeApps)
        assertEquals(p, Policy.from(p.toJson()))

        // What the core is told: the package, then the base APK's path.
        assertEquals("com.example\t/data/app/x/base.apk", appAnswer("com.example", "/data/app/x/base.apk"))
        assertEquals("com.example", appAnswer("com.example", null))
        assertEquals("com.example", appAnswer("com.example", ""))
    }

    @Test
    fun readsNameLookups() {
        val r = Record.parseList(
            """[{"time":"2026-12-12T09:40:08Z","network":"udp","app":{"id":"a.b"},"dst":"198.18.0.2:53","name":"x.example","verdict":{"action":"tunnel"},"via":"tokyo","lookup":true,"answers":["192.0.2.1","2001:db8::1"]},
                {"time":"2026-12-12T09:40:07Z","network":"udp","app":{},"dst":"198.18.0.2:53","name":"use-application-dns.net","verdict":{"action":"block"},"via":"block","lookup":true},
                {"time":"2026-12-12T09:40:06Z","network":"udp","app":{},"dst":"198.18.0.2:53","name":"plain.example","verdict":{},"via":"direct","lookup":true,"answers":null},
                {"time":"2026-12-12T09:40:05Z","network":"tcp","app":{},"dst":"192.0.2.1:443","name":"x.example","verdict":{"action":"direct"},"via":"direct"}]""",
        )
        assertTrue(r[0].lookup)
        assertEquals(listOf("192.0.2.1", "2001:db8::1"), r[0].answers)
        assertEquals("Asked through tokyo", r[0].asked)
        assertEquals("Answered no such name", r[1].asked)
        assertEquals("Asked directly", r[2].asked)
        assertTrue(r[2].answers.isEmpty())
        assertFalse(r[3].lookup)
    }

    @Test
    fun readsReverseNames() {
        val r = Record.parseList(
            """[{"network":"tcp","app":{},"dst":"203.0.113.9:80","reverse_name":"host.example\u202Enet","verdict":{},"via":"tokyo"},{"network":"tcp","app":{},"dst":"203.0.113.8:80","verdict":{},"via":"direct"}]""",
        )
        assertEquals("host.example\\u{202e}net", r[0].reverseName)
        assertEquals("", r[1].reverseName)
    }

    @Test
    fun foldersInTheList() {
        val c = Config.parse(placesJson)
        // Office stands where its first policy is and holds both of its policies; the empty folder comes last.
        assertEquals("F:Office P1 P3 P2 P4 F:Empty", rowsText(c, c.policyRows()))

        val renamed = c.replaceFolder("Office", c.folder("Office")!!.copy(name = "Work"))
        assertEquals(listOf("Work", "", "Work", ""), renamed.policies.map { it.folder })
        assertEquals(listOf("Work", "Empty"), renamed.folders.map { it.name })
        val added = c.replaceFolder("", Folder("New"))
        assertEquals(3, added.folders.size)
        assertEquals(c.policies, added.policies)
        val removed = c.removeFolder("Office")
        assertTrue(removed.policies.all { it.folder.isEmpty() })
        assertEquals(listOf("Empty"), removed.folders.map { it.name })
    }

    @Test
    fun forgettingARouterTakesEveryChoiceForIt() {
        val c = Config.parse(placesJson).forgetRouter(key)
        assertTrue(c.routers.isEmpty())
        assertTrue(c.policies.all { it.atRouters.isEmpty() })
        assertEquals("", c.policies[1].action)
        assertEquals("", c.policies[1].via)
        // The core accepts it: no policy names the router any more.
        assertFalse(c.toJson().toString().contains(key))
    }

    @Test
    fun whatWentThroughAForgottenRouterLeavesNoOtherWay() {
        fun via(id: Int, key: String, block: Boolean, vararg tunnels: String) = Policy(
            id = id, name = "p$id", action = ACTION_VIA, via = key, viaFallback = if (block) FALLBACK_BLOCK else "", tunnels = tunnels.toList(),
        )
        val carried = mapOf("k2" to Place(PLACE_ROUTER_POLICY, routerPolicy = "X"))
        val c = Config(
            mode = MODE_CONNECTED,
            routers = listOf(RouterLink(key = "k1"), RouterLink(key = "k2")),
            policies = listOf(
                Policy(
                    id = 1, name = "p1", tunnels = listOf("t"),
                    atRouters = mapOf("k1" to Place(ACTION_DIRECT), "k2" to Place(ACTION_VIA, via = "k1")), otherRouters = Place(ACTION_DIRECT),
                ),
                via(2, "k1", true, "t").copy(killSwitch = false),
                via(3, "k1", false, "t"),
                via(4, "k1", true).copy(atRouters = carried),
                via(5, "k1", false),
                Policy(id = 6, name = "p6", killSwitch = true, atRouters = mapOf("k1" to Place(PLACE_ROUTER_POLICY, routerPolicy = "X"))),
                via(7, "k2", true),
            ),
            profiles = listOf(Profile(1, "Home", routers = listOf("k1", "k2"), policies = listOf(1, 2, 3, 4, 5, 6, 7))),
        )
        val after = c.forgetRouter("k1")
        val p = after.policies
        assertEquals(listOf("k2"), after.profiles[0].routers)
        assertEquals(c.profiles[0].policies, after.profiles[0].policies)
        // Its tunnels, not what "other routers" says, which is out directly.
        assertEquals(mapOf("k2" to Place(ACTION_TUNNEL)), p[0].atRouters)
        assertEquals(Place(ACTION_DIRECT), p[0].otherRouters)
        // Blocked without the router before: the kill switch now.
        assertEquals(listOf("", true, "", Place(ACTION_TUNNEL)), listOf(p[1].action, p[1].killSwitch, p[1].viaFallback, p[1].otherRouters))
        assertEquals("", p[2].action)
        assertNull(p[2].killSwitch)
        // No tunnels: never out directly where it was not allowed to.
        assertEquals(ACTION_BLOCK, p[3].action)
        assertEquals(carried, p[3].atRouters)
        assertEquals(ACTION_DIRECT, p[4].action)
        assertEquals("", p[4].via)
        assertEquals(listOf(ACTION_BLOCK, Place(PLACE_ROUTER_DECIDES)), listOf(p[5].action, p[5].otherRouters))
        assertTrue(p[5].atRouters.isEmpty())
        assertEquals(c.policies[6], p[6])
    }

    @Test
    fun routerEditorSavesOnlyItsRouterOntoTheLatestConfig() {
        val opened = Config.parse(placesJson)
        // In the editor: renamed, labels and tunnel changed, policy 1 now direct here, policy 3 given a choice.
        val draft = opened.copy(
            routers = opened.routers.map { it.copy(name = "Flat 2", group = "Work", tags = listOf("x"), tunnel = "office") },
            policies = opened.policies.map {
                when (it.id) {
                    1 -> it.copy(atRouters = mapOf(key to Place(ACTION_DIRECT)))
                    3 -> it.copy(atRouters = mapOf(key to Place(ACTION_BLOCK)))
                    else -> it
                }
            },
        )
        // Meanwhile, elsewhere: policy 4 switched off, a policy added, the mode changed, the router saw new policies.
        val latest = opened.copy(
            mode = MODE_CONNECTED,
            policies = opened.policies.map { if (it.id == 4) it.copy(enabled = false) else it } + Policy(id = 5, name = "E"),
            routers = opened.routers.map { it.copy(offered = listOf("Tokyo apps", "New")) },
        )
        val saved = latest.withRouterFrom(draft, key)
        assertEquals(MODE_CONNECTED, saved.mode)
        assertFalse(saved.policies.first { it.id == 4 }.enabled)
        assertEquals(listOf(1, 2, 3, 4, 5), saved.policies.map { it.id })
        val r = saved.savedRouter(key)!!
        assertEquals(listOf("Flat 2", "Work", "office"), listOf(r.name, r.group, r.tunnel))
        assertEquals(listOf("x"), r.tags)
        assertEquals(listOf("Tokyo apps", "New"), r.offered)
        assertEquals(Place(ACTION_DIRECT), saved.policies[0].atRouters[key])
        assertEquals(Place(ACTION_BLOCK), saved.policies[2].atRouters[key])
        // A choice cleared in the editor goes.
        val cleared = latest.withRouterFrom(opened.copy(policies = opened.policies.map { it.copy(atRouters = emptyMap()) }), key)
        assertNull(cleared.policies[0].atRouters[key])
        // A router forgotten meanwhile stays forgotten.
        val gone = latest.forgetRouter(key)
        assertEquals(gone, gone.withRouterFrom(draft, key))
    }

    @Test
    fun settingsEditorSavesOnlyItsSettingsOntoTheLatestConfig() {
        val opened = Config.parse(placesJson)
        val draft = opened.copy(
            global = Settings(tunnels = listOf("office"), killSwitch = false),
            otherDns = "", blockDot = "", blockDoh = BLOCK_NEVER, dohCanary = null,
        )
        val latest = opened.copy(
            profilePick = 2,
            policies = opened.policies.map { it.copy(enabled = false) },
            tunnels = opened.tunnels + Tunnel(id = "paris", name = "Paris", type = TYPE_WIREGUARD),
        )
        val saved = latest.withSettingsFrom(draft, opened)
        assertEquals(draft.global, saved.global)
        assertEquals(listOf("", "", BLOCK_NEVER), listOf(saved.otherDns, saved.blockDot, saved.blockDoh))
        assertNull(saved.dohCanary)
        assertEquals(2, saved.profilePick)
        assertTrue(saved.policies.none { it.enabled })
        assertEquals(3, saved.tunnels.size)
        // Nothing changed on the page: the latest config as it is.
        assertEquals(latest, latest.withSettingsFrom(opened, opened))
        // One changed elsewhere stays, beside one changed here.
        val elsewhere = opened.copy(global = opened.global.copy(killSwitch = false), blockDot = BLOCK_NEVER)
        val both = elsewhere.withSettingsFrom(opened.copy(otherDns = "office"), opened)
        assertEquals(elsewhere.copy(otherDns = "office"), both)
    }

    /** As TestEncryptedDNSOwnChoice in snake-core (decide/leak_test.go). */
    @Test
    fun aPolicysOwnEncryptedDnsWins() {
        val p = Policy(1, "P", folder = "F", leak = Leak(blockDot = true))
        fun of(mode: String, p: Policy, folder: Leak = Leak(), global: Leak = Leak()): Triple<Boolean?, Boolean?, Boolean?> {
            val c = Config(blockDot = mode, policies = listOf(p), folders = listOf(Folder("F", settings = Settings(leak = folder))), global = Settings(leak = global))
            val above = c.withDeviceDns(c.inherited(p).leak)
            return Triple(c.chosen(p.leak).blockDot, above.blockDot, above.dohCanary)
        }
        // A value nobody chose for this policy counts only while policies decide.
        assertEquals(Triple(true, false, true), of("", p))
        assertEquals(Triple(null, false, true), of(BLOCK_NEVER, p))
        assertEquals(Triple(null, true, true), of(BLOCK_ALWAYS, p.copy(leak = Leak(blockDot = false))))
        // One chosen wins, and is saved so.
        val own = Leak().choosingDot(false)
        assertEquals(false, of(BLOCK_ALWAYS, p.copy(leak = own)).first)
        assertEquals(own, Leak.from(own.toJson()))
        assertTrue(own.choosingDot(null).isEmpty)
        // The folder's own choice comes next; the global settings cannot win.
        assertEquals(Triple(null, false, false), of(BLOCK_ALWAYS, p, folder = own.copy(dohCanary = false)))
        assertEquals(Triple(null, true, true), of(BLOCK_ALWAYS, p, global = own.copy(dohCanary = false)))
    }

    /** Every setting of snake-core's config.Config, as it writes them. */
    private val everySetting = """{"version":7,"mode":"x","tunnels":[
        {"id":"x","name":"x","type":"x","enabled":true,"conf":"x","username":"x","password":"x"}],
        "policies":[{"id":7,"name":"x","enabled":true,"action":"x","via":"x","via_fallback":"x","at_routers":{"x":{"action":"x","via":"x","router_policy":"x","router_tunnel":"x"}},"other_routers":{"action":"x","via":"x","router_policy":"x","router_tunnel":"x"},"tunnels":["x"],"router_policy":"x","router_policies":{"x":"x"},"kill_switch":false,"apps":["x"],"exclude_apps":["x"],"domains":["x"],"asns":[7],"cidrs":["x"],"lists":["x"],
        "leak":{"dns_server":"x","block_dot":false,"block_doh":false,"block_quic":false,"ipv6":"x","dns_protocol":"dot","dns_tls_name":"x","dns_doh_path":"x","webrtc":false,"own_dot":true,"own_doh":true,"doh_canary":false},"all_traffic":true,"folder":"x","drop_mode":"x"}],
        "rule_lists":[{"name":"x","description":"x","source":"x","domains":["x"],"asns":[7],"cidrs":["x"]}],"routers":[{"key":"x","name":"x","port":7,"group":"x","tags":["x"],"tunnel":"x","policies":{"7":"x"},"offered":["x"]}],"router_port":7,"block_dot":"x","block_doh":"x","doh_canary":false,"dns_lists":{"doh_domains":["x"],"doh_addresses":["x"],"canary_domains":["x"]},"other_dns":"x",
        "global":{"tunnels":["x"],"kill_switch":false,"leak":{"dns_server":"x","block_dot":false,"block_doh":false,"block_quic":false,"ipv6":"x","dns_protocol":"dot","dns_tls_name":"x","dns_doh_path":"x","webrtc":false,"own_dot":true,"own_doh":true,"doh_canary":false}},
        "folders":[{"name":"x","off":true,"parent":"x","at":7,"tunnels":["x"],"kill_switch":false,"leak":{"dns_server":"x","block_dot":false,"block_doh":false,"block_quic":false,"ipv6":"x","dns_protocol":"dot","dns_tls_name":"x","dns_doh_path":"x","webrtc":false,"own_dot":true,"own_doh":true,"doh_canary":false}}],"profiles":[{"id":7,"name":"x","routers":["x"],"policies":[7]}],"default_profile":7,"profile_pick":7,"profile_switches":true}"""

    @Test
    fun aComputersSettingsAreKeptWhole() {
        val c = Config.answer(everySetting)
        assertFalse(c.newer)
        assertNull(c.revision)
        assertEquals("r1", Config.answer("""{"version":1,"revision":"r1"}""").revision)
        assertFalse(c.copy(revision = "r1").toJson().has("revision"))
        // Something this app would remove; what it only does not know, it keeps.
        assertTrue(Config.answer("""{"tunnels":[{"id":"a"},5]}""").newer)
        assertFalse(Config.answer("""{"tunnels":[{"id":"a","mtu":0}],"global":{"leak":{"block_new":false}}}""").newer)
        assertFalse(Config.answer("""{"tunnels":[{"id":"a","routes":[],"extra":null}],"new":{"x":1}}""").newer)
        // What an earlier choice left behind says nothing.
        assertFalse(Config.answer("""{"policies":[{"id":1,"action":"block","via":"k","at_routers":{"k":{"action":"direct","router_policy":"A"}}}]}""").newer)
    }

    /** What this app does not know yet, at every level. Lost, a server that is asked encrypted would be asked in plain. */
    @Test
    fun unknownSettingsAreKept() {
        val asked = """"dns_server":"9.9.9.9","dns_protocol":"dot","dns_tls_name":"dns.quad9.net","dns_doh_path":"/q""""
        val text = """{"tunnels":[{"id":"a","new":1}],
            "global":{"new":1,"leak":{$asked,"webrtc":true}},
            "folders":[{"name":"F","new":1,"leak":{$asked}}],
            "policies":[{"id":1,"name":"P","new":1,"leak":{$asked,"webrtc":false},"at_routers":{"k":{"action":"router_policy","router_policy":"A","router_tunnel":"2","new":1}},"other_routers":{"action":"direct","new":1}}],
            "routers":[{"key":"k","new":1}],"profiles":[{"id":1,"name":"H","new":1}],"new":1}"""
        fun check(there: Any?, kept: Any?, at: String) {
            when (there) {
                is JSONObject -> there.keys().forEach { check(there.get(it), (kept as JSONObject).opt(it), "$at.$it") }
                is org.json.JSONArray -> for (i in 0 until there.length()) check(there.get(i), (kept as org.json.JSONArray).opt(i), "$at[$i]")
                else -> assertEquals(at, there, kept)
            }
        }
        val c = Config.parse(text)
        check(JSONObject(text), c.toJson(), "")
        // Also when an editor saves something else.
        val edited = c.withSettingsFrom(c.copy(global = c.global.copy(killSwitch = true)), c).replaceFolder("F", c.folders[0].copy(name = "G"))
        assertEquals(true, edited.global.killSwitch)
        assertEquals(c.global.leak, edited.global.leak)
        assertEquals(c.global.rest, edited.global.rest)
        assertEquals(c.folders[0].settings, edited.folders[0].settings)
    }

    @Test
    fun sitesByServerName() {
        val c = Config(sniffSni = true)
        assertTrue(Config.parse(c.toJson().toString()).sniffSni)
        assertFalse(Config().toJson().has("sniff_sni"))
        // The Default page saves it, onto the latest settings.
        assertTrue(Config(mode = MODE_CONNECTED).withSettingsFrom(c, Config()).sniffSni)
        assertTrue(c.withSettingsFrom(Config(), Config()).sniffSni)
    }

    @Test
    fun callsAreInherited() {
        assertEquals(true, Leak().over(Leak(webRtc = true)).webRtc)
        assertEquals(false, Leak(webRtc = false).over(Leak(webRtc = true)).webRtc)
        assertFalse(Leak(webRtc = false).isEmpty)
    }

    @Test
    fun blockedConnectionsStaySilent() {
        val p = Policy(1, "P").pretending(true)
        assertEquals("pretend", p.toJson().getString("drop_mode"))
        assertTrue(Policy.from(p.toJson()).pretends)
        assertFalse(p.pretending(false).toJson().has("drop_mode"))
        assertFalse(Policy.from(JSONObject("""{"id":1,"drop_mode":"reject"}""")).pretends)
    }

    @Test
    fun theFastestTunnelFirst() {
        for (word in listOf("latency", "speed", "balanced")) {
            val p = Policy(1, "P", selection = word)
            assertEquals(word, p.toJson().getString("selection"))
            assertEquals(word, Policy.from(p.toJson()).selection)
            assertFalse(p.ordered)
        }
        assertTrue(Policy(1, "P").ordered && Policy(1, "P", selection = "priority").ordered)
        assertFalse(Policy(1, "P").toJson().has("selection"))
    }

    @Test
    fun whatAnOlderHelperWouldDrop() {
        val st = Status.parse("""{"version":"1","features":["own_dns"]}""")
        assertTrue(st.knows("own_dns"))
        assertFalse(st.knows("webrtc"))
        assertFalse(Status.parse("""{"version":"1"}""").knows("own_dns"))
        // Nothing read yet.
        assertTrue(Status().knows("own_dns"))
    }

    @Test
    fun whatTheCoreTidiesIsStillWhatWasSent() {
        val sent = Config(
            tunnels = listOf(Tunnel("a", "A", TYPE_WIREGUARD)),
            policies = listOf(Policy(1, "P", tunnels = listOf("a", "gone"))),
            profiles = listOf(Profile(1, " Home ", policies = listOf(1, 1, 7))),
            defaultProfile = 4,
        )
        val has = sent.copy(
            policies = listOf(Policy(1, "P", tunnels = listOf("a"))),
            profiles = listOf(Profile(1, "Home", policies = listOf(1))),
            defaultProfile = 0, profileSwitches = true, revision = "r2",
        )
        assertTrue(has.holds(sent))
        assertFalse(has.copy(policies = listOf(Policy(1, "Q", tunnels = listOf("a")))).holds(sent))
        val r = Revisions()
        r.saved("r1", "r2")
        r.saved("r2", "r3")
        r.saved("r3", "r3")
        assertEquals("r3", r.newest("r1"))
        assertNull(r.newest(null))
    }

    @Test
    fun tunnelIds() {
        val c = Config(tunnels = listOf(Tunnel(id = "tokyo", name = "Tokyo", type = TYPE_WIREGUARD)))
        assertEquals("tokyo-2", c.newTunnelId("Tokyo"))
        assertEquals("my-vpn-1", c.newTunnelId("My VPN #1"))
        assertEquals("tunnel", c.newTunnelId("東京"))
        assertEquals("direct-2", c.newTunnelId("Direct"))
        assertEquals("block-2", c.newTunnelId("block"))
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

    private val snakeyConf = """
        {"name":"Pixel","pin":"sha256/abc","cert":"c","key":"k","server_pin":"sha256/srv",
         "mamba":{"addr":"vps.example.net:7443","server_key":"S","key":"K","pub":"P"},
         "quic":{"addr":"vps.example.net:443","knock_key":"N"},
         "ws":{"url":"wss://cdn.example.net/snakey"},"mtu":1280}
    """.trimIndent()

    @Test
    fun snakeyInviteIsFoundInPastedText() {
        assertEquals("snakey-invite:AbC-_9", snakeyInvite("  here:\nsnakey-invite:AbC\n-_9. Thanks"))
        assertNull(snakeyInvite("no invite here"))
        assertNull(snakeyInvite("snakey-invite: "))
    }

    @Test
    fun snakeyProtocolPickerKeepsTheRest() {
        val t = Tunnel(id = "vps", name = "VPS", type = TYPE_SNAKEY, conf = snakeyConf)
        assertEquals("Snakey", t.kindName)
        assertEquals("Pixel" to "sha256/abc", t.snakeyDevice)
        assertEquals("P", t.snakeyMambaKey)
        assertEquals(listOf(SnakeyProtocol.MAMBA, SnakeyProtocol.VIPER, SnakeyProtocol.BOA), t.snakeyProtocols)
        assertNull(t.snakeyProtocol)
        val boa = t.withSnakeyProtocol(SnakeyProtocol.BOA)
        assertEquals(SnakeyProtocol.BOA, boa.snakeyProtocol)
        assertEquals("ws", JSONObject(boa.conf).getJSONArray("transports").getString(0))
        assertEquals(1280, JSONObject(boa.conf).getInt("mtu"))
        assertEquals("K", JSONObject(boa.conf).getJSONObject("mamba").getString("key"))
        val auto = boa.withSnakeyProtocol(null)
        assertNull(auto.snakeyProtocol)
        assertFalse(JSONObject(auto.conf).has("transports"))
        // "viper" and "boa" are read as the config names quic and ws.
        assertEquals(SnakeyProtocol.VIPER, SnakeyProtocol.of("viper"))
        assertEquals(SnakeyProtocol.BOA, SnakeyProtocol.of("Boa"))
    }

    @Test
    fun snakeyCobraAndPassthrough() {
        val withCobra = JSONObject(snakeyConf).put("cobra", JSONObject().put("addr", "vps.example.net:7443")).toString()
        val t = Tunnel(id = "vps", name = "VPS", type = TYPE_SNAKEY, conf = withCobra)
        assertEquals(listOf(SnakeyProtocol.MAMBA, SnakeyProtocol.COBRA, SnakeyProtocol.VIPER, SnakeyProtocol.BOA), t.snakeyProtocols)
        assertEquals(SnakeyProtocol.COBRA, SnakeyProtocol.of("Cobra"))
        assertEquals("cobra", JSONObject(t.withSnakeyProtocol(SnakeyProtocol.COBRA).conf).getJSONArray("transports").getString(0))
        assertEquals(false, t.snakeyPassthrough)
        val on = t.withSnakeyPassthrough(true)
        assertEquals(true, on.snakeyPassthrough)
        assertTrue(JSONObject(on.conf).getBoolean("passthrough"))
        assertFalse(JSONObject(on.withSnakeyPassthrough(false).conf).has("passthrough"))
        // Cobra alone carries the shared Mamba key.
        val cobraOnly = Tunnel(id = "c", name = "C", type = TYPE_SNAKEY, conf = """{"pin":"p","cobra":{"addr":"a:1","server_key":"s","key":"k","pub":"CP"}}""")
        assertEquals("CP", cobraOnly.snakeyMambaKey)
        assertEquals(false, cobraOnly.snakeyPassthrough)
        // So does Krait alone.
        val kraitOnly = Tunnel(id = "k", name = "K", type = TYPE_SNAKEY, conf = """{"pin":"p","krait":{"meet":"https://m.example","room":"r","pub":"KP"}}""")
        assertEquals("KP", kraitOnly.snakeyMambaKey)
        assertEquals(false, kraitOnly.snakeyPassthrough)
        assertEquals(listOf(SnakeyProtocol.KRAIT), kraitOnly.snakeyProtocols)
        assertEquals(SnakeyProtocol.KRAIT, SnakeyProtocol.of("krait"))
        // Viper and Boa only: no passthrough to set.
        val noUdp = Tunnel(id = "v", name = "V", type = TYPE_SNAKEY, conf = """{"pin":"p","quic":{"addr":"a:1"}}""")
        assertNull(noUdp.snakeyPassthrough)
        assertEquals(noUdp, noUdp.withSnakeyPassthrough(true))
    }

    @Test
    fun snakeyBbrOnlyWithViper() {
        val t = Tunnel(id = "vps", name = "VPS", type = TYPE_SNAKEY, conf = snakeyConf)
        assertEquals(false, t.snakeyUsesBbr)
        val on = t.withSnakeyBbr(true)
        assertEquals(true, on.snakeyUsesBbr)
        assertEquals(false, on.withSnakeyBbr(false).snakeyUsesBbr)
        val noViper = Tunnel(id = "m", name = "M", type = TYPE_SNAKEY, conf = """{"pin":"p","mamba":{"addr":"a:1","server_key":"s","key":"k"}}""")
        assertNull(noViper.snakeyUsesBbr)
        assertEquals("", noViper.snakeyMambaKey)
        // Not snakey: nothing to read, nothing changed.
        val wg = Tunnel(id = "w", name = "W", type = TYPE_WIREGUARD, conf = "[Interface]")
        assertTrue(wg.snakeyProtocols.isEmpty())
        assertEquals(wg, wg.withSnakeyProtocol(SnakeyProtocol.MAMBA))
    }

    @Test
    fun snakeyImportAddsATunnel() {
        val made = SnakeyImport.parse(JSONObject().put("conf", snakeyConf).put("pin", "sha256/abc").put("mamba_key", "P").toString())
        assertEquals("P", made.mambaKey)
        val (c, t) = Config().withSnakey("Home VPS", made)
        assertEquals("home-vps", t.id)
        assertEquals(TYPE_SNAKEY, c.tunnels.single().type)
        assertEquals("snakey", c.toJson().getJSONArray("tunnels").getJSONObject(0).getString("type"))
        assertTrue(Status.parse("""{"snakey":true}""").snakey)
        assertFalse(Status.parse("{}").snakey)
    }

    @Test
    fun snakeyOffloadOnlyWithMamba() {
        val t = Tunnel(id = "vps", name = "VPS", type = TYPE_SNAKEY, conf = snakeyConf)
        assertEquals(true, t.snakeyOffload)
        val off = t.withSnakeyOffload(false)
        assertEquals(false, off.snakeyOffload)
        assertTrue(JSONObject(off.conf).getJSONObject("mamba").getBoolean("no_offload"))
        assertFalse(JSONObject(off.withSnakeyOffload(true).conf).getJSONObject("mamba").has("no_offload"))
        val viperOnly = Tunnel(id = "v", name = "V", type = TYPE_SNAKEY, conf = """{"pin":"p","quic":{"addr":"a:1","knock_key":"k"}}""")
        assertNull(viperOnly.snakeyOffload)
    }

    private val profilesJson = """
        {"version":1,"policies":[{"id":1,"name":"A"},{"id":2,"name":"B"},{"id":3,"name":"C"}],
         "routers":[{"key":"home","name":"Flat"},{"key":"work","name":"Office"}],
         "profiles":[{"id":1,"name":"Home","routers":["home"],"policies":[1,2],"extra":true},{"id":2,"name":"Work","policies":[2,3]}],
         "default_profile":2}
    """.trimIndent()

    @Test
    fun profilesRoundTrip() {
        val c = Config.parse(profilesJson)
        assertEquals(2, c.profiles.size)
        assertEquals(2, c.defaultProfile)
        assertEquals(0, c.profilePick)
        val o = c.toJson()
        assertEquals(2, o.getInt("default_profile"))
        assertFalse(o.has("profile_pick"))
        val home = o.getJSONArray("profiles").getJSONObject(0)
        assertEquals("home", home.getJSONArray("routers").getString(0))
        assertTrue(home.getBoolean("extra"))
        // A profile with no policies still says so: the core reads a missing list as none too.
        val (empty, made) = Config().withNewProfile("Empty")
        assertEquals(1, made.id)
        assertEquals(0, empty.toJson().getJSONArray("profiles").getJSONObject(0).getJSONArray("policies").length())
    }

    @Test
    fun profileAtFollowsPickRouterDefault() {
        val c = Config.parse(profilesJson)
        assertEquals("Home", c.profileAt("home")?.name)
        assertEquals("Work", c.profileAt("work")?.name)
        assertEquals("Work", c.profileAt(null)?.name)
        assertEquals("Home", c.copy(profilePick = 1).profileAt("work")?.name)
        assertNull(c.copy(defaultProfile = 0).profileAt(null))
        assertNull(Config().profileAt("home"))
    }

    @Test
    fun profileEditing() {
        var c = Config.parse(profilesJson)
        assertEquals(setOf(1, 2), c.profilesUsing(2))
        c = c.withPolicyIn(3, setOf(1))
        assertEquals(listOf(1, 2, 3), c.profile(1)!!.policies)
        assertEquals(listOf(2), c.profile(2)!!.policies)
        c = c.withRouterLinked("home", 2)
        assertTrue(c.profile(1)!!.routers.isEmpty())
        assertEquals("Work", c.profileLinkedTo("home")?.name)
        c = c.withRouterLinked("home", 0)
        assertNull(c.profileLinkedTo("home"))
        c = c.copy(profilePick = 2).withoutProfile(2)
        assertEquals(0, c.defaultProfile)
        assertEquals(0, c.profilePick)
        assertEquals(listOf("Home"), c.profiles.map { it.name })
    }

    /** Each profile keeps its own on/off per policy (snake-core config.On / validateProfiles). */
    @Test
    fun profileSwitches() {
        // Policy 3 is switched off on its own: an older app's config drops it from every profile once.
        var c = Config.parse(profilesJson).let { it.copy(policies = it.policies.map { p -> if (p.id == 3) p.copy(enabled = false) else p.copy(enabled = true) }) }
        c = c.adoptProfileSwitches()
        assertTrue(c.profileSwitches)
        assertEquals(listOf(2), c.profile(2)!!.policies)
        assertTrue(c.toJson().getBoolean("profile_switches"))
        // Adopted once: a later call keeps what the profile has.
        c = c.withSwitch(3, true, 2).adoptProfileSwitches()
        assertEquals(listOf(2, 3), c.profile(2)!!.policies)
        assertTrue(c.switchOn(3, 2))
        // The switch is the profile's, not the policy's own.
        assertFalse(c.policies.first { it.id == 3 }.enabled)
        assertFalse(c.switchOn(3, null))
        c = c.withSwitch(2, false, 2)
        assertFalse(c.switchOn(2, 2))
        assertTrue(c.switchOn(2, 1))
        // No profile runs: the policy's own switch.
        c = c.withSwitch(3, true, null)
        assertTrue(c.policies.first { it.id == 3 }.enabled)
        // The running profile, from the core's status or worked out here.
        assertEquals(1, c.shownProfile(Status.parse("""{"profile":{"id":1,"name":"Home","why":"router"}}""")))
        assertEquals(2, c.shownProfile(Status.parse("{}")))
        assertEquals(1, c.shownProfile(Status.parse("""{"home":{"state":"home","key":"home"}}""")))
        assertNull(c.copy(defaultProfile = 0).shownProfile(Status.parse("{}")))
    }

    @Test
    fun newPolicyJoinsRunningElseDefault() {
        val c = Config.parse(profilesJson)
        assertEquals(setOf(1), c.profilesForNewPolicy(ProfileStatus(1, "Home", PROFILE_BY_ROUTER)))
        assertEquals(setOf(2), c.profilesForNewPolicy(null))
        assertTrue(c.copy(defaultProfile = 0).profilesForNewPolicy(null).isEmpty())
        val s = Status.parse("""{"profile":{"id":1,"name":"Home","why":"router"}}""")
        assertEquals(ProfileStatus(1, "Home", PROFILE_BY_ROUTER), s.profile)
        assertNull(Status.parse("{}").profile)
    }

    @Test
    fun pausedStatus() {
        assertNull(Status.parse("{}").paused)
        val forever = Status.parse("""{"paused":{}}""").paused!!
        assertNull(forever.ends)
        assertEquals("Paused until resumed", forever.text())
        val timed = Status.parse("""{"paused":{"until":"2026-12-13T06:05:00.123456789Z"}}""").paused!!
        assertEquals(java.time.Instant.parse("2026-12-13T06:05:00.123456789Z"), timed.ends)
        assertEquals("Paused until 14:05", timed.text(java.time.ZoneId.of("Asia/Hong_Kong"), java.util.Locale.UK))
        assertEquals(30, JSONObject(pauseBody(30)).getInt("minutes"))
        assertEquals(listOf(5, 30, 60, 0), PAUSE_CHOICES.map { it.first })
    }

    @Test
    fun tunnelLabelsAndNames() {
        val c = Config(
            tunnels = listOf(
                Tunnel(id = "tokyo", name = "Tokyo", type = TYPE_WIREGUARD),
                Tunnel(id = "tokyo-2", name = "Tokyo", type = TYPE_OPENVPN),
                Tunnel(id = "vps", name = "", type = TYPE_SNAKEY),
            ),
        )
        assertEquals("Tokyo (WireGuard)", c.tunnelName("tokyo"))
        assertEquals("Tokyo (OpenVPN)", c.tunnelName("tokyo-2"))
        assertEquals("vps (Snakey)", c.tunnelName("vps"))
        assertEquals("gone", c.tunnelName("gone"))
        // Same name, other type: allowed. Same type: taken, case and spaces ignored.
        assertTrue(c.tunnelNameTaken(" tokyo ", TYPE_WIREGUARD))
        assertFalse(c.tunnelNameTaken("Tokyo", TYPE_SNAKEY))
        assertFalse(c.tunnelNameTaken("Tokyo", TYPE_WIREGUARD, exceptId = "tokyo"))
        assertFalse(c.tunnelNameTaken("", TYPE_SNAKEY))
        assertEquals("Tokyo 2", c.freeTunnelName("Tokyo", TYPE_WIREGUARD))
        assertEquals("Osaka", c.freeTunnelName("Osaka", TYPE_WIREGUARD))
        assertEquals("Tokyo (WireGuard)", c.viaName("tokyo"))
        assertEquals("direct", c.viaName("direct"))
        val r = Record.parseList("""[{"time":"t","network":"tcp","dst":"1.2.3.4:443","via":"tokyo","abandoned":true,"error":"the app no longer wanted this attempt","verdict":{}},{"time":"t","network":"udp","dst":"198.18.0.2:53","name":"a.b","via":"tokyo","lookup":true,"verdict":{}}]""")
        assertTrue(r[0].abandoned)
        assertFalse(r[1].abandoned)
        assertFalse(r[0].noAnswer)
        assertTrue(Record.parseList("""[{"time":"t","network":"tcp","dst":"1.2.3.4:443","via":"router:Home","no_answer":true,"verdict":{}}]""")[0].noAnswer)
        assertEquals("Asked through Tokyo (WireGuard)", r[1].asked(c))
    }

    @Test
    fun deletingATunnelInUseIsRefused() {
        val c = Config(
            tunnels = listOf(Tunnel(id = "tokyo", name = "Tokyo", type = TYPE_WIREGUARD), Tunnel(id = "spare", name = "Spare", type = TYPE_WIREGUARD)),
            policies = listOf(Policy(id = 1, name = "Claude", tunnels = listOf("tokyo"))),
        )
        assertNull(c.deleteProblem("spare"))
        val p = c.deleteProblem("tokyo")!!
        assertEquals("Could not delete \u201cTokyo (WireGuard)\u201d", p.title)
        assertEquals("This tunnel is still in use by \u201cClaude\u201d. Take it out of that policy first.", p.text)
        val two = c.copy(policies = c.policies + Policy(id = 2, name = "", tunnels = listOf("tokyo")))
        assertEquals("This tunnel is still in use by \u201cClaude\u201d, \u201cPolicy 2\u201d. Take it out of those policies first.", two.deleteProblem("tokyo")!!.text)
        val followed = Config(tunnels = c.tunnels, policies = listOf(Policy(id = 1, name = "TV", tunnels = listOf("tokyo"), from = Origin("k", 1))))
        assertTrue(followed.deleteProblem("tokyo")!!.text.endsWith(" For a policy that follows a router, choose another tunnel on that router's page."))
        assertEquals("The tunnel \"x\" was deleted.", sentence("the tunnel \"x\" was deleted"))
        assertEquals("Fine.", sentence("Fine."))
    }

    /** A policy must not go out directly because the only tunnel it had, though not by name, was deleted. */
    @Test
    fun aTunnelThatIsTheOnlyWayIsInUse() {
        val base = Config(
            tunnels = listOf(Tunnel(id = "home", name = "Home", type = TYPE_WIREGUARD), Tunnel(id = "spare", name = "Spare", type = TYPE_WIREGUARD)),
            routers = listOf(RouterLink(key = "k", name = "Flat", tunnel = "home")),
        )
        fun users(id: String, p: Policy, c: Config = base) = c.copy(policies = listOf(p)).tunnelUsers(id).map { it.name }
        val via = Policy(id = 1, name = "Via", action = ACTION_VIA, via = "k")
        assertEquals(listOf("Via"), users("home", via))
        assertEquals(emptyList<String>(), users("spare", via))
        assertTrue(base.copy(policies = listOf(via)).deleteProblem("home")!!.text.endsWith("Choose another way for that policy first."))
        // Its traffic would be blocked for good; or its own tunnels carry it on.
        assertEquals(listOf("Via"), users("home", via.copy(tunnels = listOf("spare"), viaFallback = FALLBACK_BLOCK)))
        assertEquals(emptyList<String>(), users("home", via.copy(tunnels = listOf("spare"))))
        val spareOff = base.copy(tunnels = base.tunnels.map { it.copy(enabled = it.id != "spare") })
        assertEquals(listOf("Via"), users("home", via.copy(tunnels = listOf("spare")), spareOff))
        // Only at another router's network.
        assertEquals(listOf("There"), users("home", Policy(id = 1, name = "There", action = ACTION_DIRECT, otherRouters = Place(ACTION_VIA, via = "k"))))
        // From the Default page: as long as it is the last one there.
        val plain = Policy(id = 1, name = "Default")
        assertEquals(emptyList<String>(), users("home", plain, base.copy(global = Settings(tunnels = listOf("home", "spare")))))
        assertEquals(listOf("Default"), users("home", plain, base.copy(global = Settings(tunnels = listOf("home")))))
        assertEquals(emptyList<String>(), users("home", plain.copy(action = ACTION_DIRECT), base.copy(global = Settings(tunnels = listOf("home")))))
        // A list that no place uses keeps nothing.
        assertEquals(emptyList<String>(), users("home", plain.copy(action = ACTION_DIRECT, tunnels = listOf("home"))))
    }

    @Test
    fun lookupsProtectedByTheRouterSaySo() {
        val list = Record.parseList("""[
            {"network":"udp","name":"a","verdict":{"action":"router","router_policy":"Tokyo apps"},"via":"direct","lookup":true},
            {"network":"udp","name":"b","verdict":{"action":"router"},"via":"direct","lookup":true},
            {"network":"udp","name":"c","verdict":{"action":"block"},"via":"direct","lookup":true},
            {"network":"udp","name":"d","verdict":{"action":"direct"},"via":"direct","lookup":true},
            {"network":"tcp","name":"e","verdict":{"action":"tunnel"},"via":"tokyo"}]""")
        assertEquals("Asked directly \u00b7 App protected by the router\u2019s \u201cTokyo apps\u201d", list[0].asked)
        assertEquals("Asked directly \u00b7 App protected by the router", list[1].asked)
        assertEquals("Asked directly, connections blocked", list[2].asked)
        assertEquals("Asked directly", list[3].asked)
        assertEquals(listOf(true, true, false, false, true), list.map { it.locked })
        val st = Status.parse("""{"running":true,"tunnels":[{"id":"s","name":"S","type":"snakey","running":true,"protocol":"Mamba","rx":1,"tx":2}]}""")
        assertEquals("Connected over Mamba", st.tunnels[0].connectedText)
    }

    @Test
    fun rulesRoundTripAsText() {
        val p = Policy(1, "P").copy(
            apps = listOf("id:com.android.chrome", "folder:/system"),
            excludeApps = listOf("id:com.example.bank"),
            domains = listOf("example.com", "**.video.example"),
            asns = listOf(13335L),
            cidrs = listOf("203.0.113.0/24"),
            lists = listOf("ads"),
        )
        val apps = RuleText.appsText(p)
        val sites = RuleText.sitesText(p)
        assertEquals("app:id:com.android.chrome\napp:folder:/system\n!app:id:com.example.bank", apps)
        assertEquals("example.com\n**.video.example\n\nasn:13335\n\ncidr:203.0.113.0/24", sites)
        assertEquals(p, RuleText.apply(apps, sites, p.copy(apps = emptyList(), domains = emptyList())))
        // Comments, blank lines, AS prefixes and bare addresses.
        val q = RuleText.apply("# mine\nAPP: id:x\n", "asn:AS64500\n2001:db8::/32\n# c\n198.51.100.7\nip:192.0.2.0/24", Policy(2, "Q"))
        assertEquals(listOf("id:x"), q.apps)
        assertEquals(listOf(64500L), q.asns)
        assertEquals(listOf("2001:db8::/32", "198.51.100.7", "192.0.2.0/24"), q.cidrs)
        assertTrue(q.domains.isEmpty())
        // An if: rule over several lines may repeat one.
        val rule = "if:a.example\nthen:route:(\nb.example\n)\nelse:drop:(\nb.example\n)"
        assertEquals(rule.split("\n"), RuleText.apply("", rule, Policy(3, "R")).domains)
        // Lines with a problem are left out and named.
        val bad = "app:\nasn:x\ncidr:300.1.1.1"
        assertEquals(listOf("line 1: an app rule after app:", "line 2: a network number, such as asn:13335", "line 3: an address or range, such as 203.0.113.0/24"), RuleText.problems(RuleText.parse(bad, RULES_SITES)))
        assertEquals("2 apps · 1 app left out", RuleText.summary(RuleText.parse(apps, RULES_APPS)))
        assertFalse(RuleText.isAddress("example.com"))
        assertFalse(RuleText.isAddress("10.0.0.0/33"))
        assertTrue(RuleText.isAddress("::1"))
    }

    @Test
    fun hiddenRulesAreCounted() {
        assertNull(RuleText.hiddenNote("# a note\n", 0))
        val note = RuleText.hiddenNote("drop:ads.example\n\ncidr:192.168.1.0/24", 2)!!
        assertTrue(note, "1 site rule · 1 address range · 2 rule lists." in note)
    }

    @Test
    fun appLinesAddAndRemove() {
        var t = RuleText.addingApps("# browsers\napp:id:a", listOf("id:a", "id:b"))
        assertEquals("# browsers\napp:id:a\napp:id:b", t)
        t = RuleText.removingApps(t, setOf("id:a"))
        assertEquals("# browsers\napp:id:b", t)
        assertEquals("!app:folder:/vendor", RuleText.addingApps("", listOf("folder:/vendor"), leftOut = true))
    }

    @Test
    fun appSitesRoundTrip() {
        val p = Policy(1, "P").copy(
            apps = listOf("[tag=web;route=false]:id:com.android.chrome", "[Cc]lock", "id:a.b"),
            excludeApps = listOf("id:com.example.bank"),
            domains = listOf("app[tag=web]:youtube.com", "app:(id:a.c):192.0.2.1", "app[tag=web]:cidr:192.0.2.0/24", "example.com"),
        )
        val apps = RuleText.appsText(p)
        assertEquals("app[tag=web;route=false]:id:com.android.chrome\napp:[Cc]lock\napp:id:a.b\n!app:id:com.example.bank", apps)
        val sites = RuleText.sitesText(p)
        assertEquals(p, RuleText.apply(apps, sites, p.copy(apps = emptyList(), domains = emptyList())))
        assertEquals("com.android.chrome", packageOfRule(p.apps[0]))
        // The picker keeps the options of an app that stays, and moves one that is left out now.
        assertEquals("$apps\napp:id:z", RuleText.choosing(apps, listOf("com.android.chrome", "a.b", "z"), p, leftOut = false))
        assertEquals("app:[Cc]lock\napp:id:a.b\n!app:id:com.android.chrome", RuleText.choosing(apps, listOf("com.android.chrome"), p, leftOut = true))
        assertEquals("app:[Cc]lock\n!app:id:com.example.bank", RuleText.choosing(apps, emptyList(), p, leftOut = false))
        // Suggestions of installed apps after the options, and in brackets in the sites box.
        val phone = listOf(InstalledApp("com.android.chrome", "Chrome", false))
        fun offered(t: String, mode: String) = packageCompletion(t, t.length, phone, mode)?.let { it.start to it.items.single().text }
        assertEquals(14 to "id:com.android.chrome", offered("app[tag=web]: chr", RULES_APPS))
        assertEquals(5 to "id:com.android.chrome", offered("app:(chr", RULES_SITES))
        assertNull(offered("app[tag=web]:chr", RULES_SITES))
        assertEquals(apps, JSONObject(RuleCheck.body(sites, RULES_SITES, null, apps)).getString("apps"))
    }

    @Test
    fun coreRuleCheckIsRead() {
        val c = RuleCheck.parse("""{"lines":[{"line":1,"kind":"app","parts":[{"start":0,"len":4,"kind":"keyword"},{"start":4,"len":2,"kind":"name"}]},{"line":3,"kind":"site","parts":[{"start":0,"len":12,"kind":"domain"}],"error":"invalid domain \"exa mple.com\"","mark":{"start":0,"len":12,"kind":""}}],"errors":1,"warnings":0,"completion":{"start":4,"end":6,"items":[{"text":"folder:","detail":"every program inside a folder","kind":"keyword"},{"text":"pid:","detail":"one running process","kind":"keyword"},{"text":"children[depth=","detail":"the programs it starts, down to a number of steps","kind":"keyword"}]}}""")
        assertEquals(1, c.errors)
        assertEquals(RulePart(4, 2, "name"), c.lines[0].parts[1])
        assertEquals("invalid domain \"exa mple.com\"", c.lines[1].error)
        assertEquals(RulePart(0, 12, ""), c.lines[1].mark)
        assertEquals(listOf("folder:"), c.completion!!.forAndroid()!!.items.map { it.text })
        val body = JSONObject(RuleCheck.body("a", RULES_APPS, null))
        assertEquals("a", body.getString("text"))
        assertEquals("apps", body.getString("mode"))
        assertTrue(body.isNull("cursor"))
        assertEquals(7, JSONObject(RuleCheck.body("a", RULES_SITES, 7)).getInt("cursor"))
    }

    @Test
    fun installedAppsAreSuggested() {
        val apps = listOf(InstalledApp("com.android.chrome", "Chrome", false), InstalledApp("org.mozilla.firefox", "Firefox", false))
        val text = "app:id:com.example\napp:id:chr"
        val c = packageCompletion(text, text.length, apps)!!
        assertEquals(text.indexOf("id:chr"), c.start)
        assertEquals(listOf("id:com.android.chrome"), c.items.map { it.text })
        val (t, at) = applySuggestion(text, c, c.items[0])
        assertEquals("app:id:com.example\napp:id:com.android.chrome", t)
        assertEquals(t.length, at)
        // By label, after app: alone; nothing for a bare app: or a site line.
        assertEquals("id:org.mozilla.firefox", packageCompletion("!app:fire", 9, apps)!!.items.single().text)
        assertNull(packageCompletion("app:", 4, apps))
        assertNull(packageCompletion("example.com", 5, apps))
        val core = RuleCompletion(4, 7, listOf(RuleSuggestion("id:", "", "keyword")))
        val merged = mergeCompletions(core, packageCompletion("app:fire", 8, apps))!!
        assertEquals(listOf("id:", "id:org.mozilla.firefox"), merged.items.map { it.text })
    }

    @Test
    fun tunnelRestart() {
        assertEquals("/v1/tunnels/my%20vps/restart", restartPath("my vps"))
        val idle = TunnelStatus("t", "T", "wireguard", running = false, error = "", lastHandshake = "", rx = 0, tx = 0)
        assertEquals(false, idle.canRestart)
        assertEquals("Not used by a policy", idle.stateText(false))
        val up = idle.copy(running = true, lastHandshake = "2026-12-14T10:00:00Z")
        assertEquals(true, up.canRestart)
        assertEquals("Restarting\u2026", up.stateText(true))
        val core = idle.copy(running = true, error = "restarting")
        assertEquals(true, core.isRestarting)
        assertEquals("Restarting\u2026", core.stateText(false))
    }

    private fun order(c: Config) = c.policies.joinToString(" ") { if (it.folder.isEmpty()) "${it.id}" else "${it.folder}${it.id}" }

    @Test
    fun stateSummary() {
        val up = TunnelStatus("t", "Tokyo", "wireguard", running = true, error = "", lastHandshake = "2026-12-14T10:00:00Z", rx = 0, tx = 0)
        val idle = up.copy(id = "o", running = false, lastHandshake = "")
        assertEquals(SnakeState.OFF, Status(tunnels = listOf(up)).summary(routing = false).state)
        assertEquals(SnakeState.ROUTING, Status(tunnels = listOf(up, idle)).summary(true).state)
        assertEquals(SnakeState.CONNECTING, Status(tunnels = listOf(up.copy(error = "restarting"))).summary(true).state)
        assertEquals(SnakeState.CONNECTING, Status(tunnels = listOf(up.copy(lastHandshake = ""))).summary(true).state)
        val bad = Status(tunnels = listOf(up.copy(running = false, error = "no answer within 10s"))).summary(true)
        assertEquals(SnakeState.TROUBLE, bad.state)
        assertEquals("No answer within 10s", bad.text)
        val home = Status(mode = MODE_CONNECTED, home = HomeStatus(state = "home"), tunnels = listOf(up.copy(error = "x")))
        assertEquals(SnakeState.AT_HOME, home.summary(true).state)
        // Alone, the device's own tunnels work at a saved router too.
        assertEquals(SnakeState.TROUBLE, home.copy(mode = MODE_ISOLATED).summary(true).state)
        assertEquals(SnakeState.PAUSED, Status(paused = Paused(""), tunnels = listOf(up)).summary(true).state)
    }

    private fun rowsText(c: Config, rows: List<PolicyRow>) = rows.joinToString(" ") { r ->
        when (r) {
            is PolicyRow.FolderRow -> "F:${r.name}"
            is PolicyRow.PolicyItem -> "P${r.id}"
        }
    }

    private fun tree(c: Config) = c.treeSequence().joinToString(" ") { r ->
        "  ".repeat(c.depthOf(r)).let { "" } + when (r) {
            is PolicyRow.FolderRow -> "F:${r.name}" + (c.folder(r.name)!!.parent.takeIf { it.isNotEmpty() }?.let { "<$it" } ?: "")
            is PolicyRow.PolicyItem -> "P${r.id}" + (c.policies.first { it.id == r.id }.folder.takeIf { it.isNotEmpty() }?.let { "<$it" } ?: "")
        }
    }

    private fun step(c: Config, row: PolicyRow, up: Boolean): Config {
        val rows = c.policyRows()
        return c.stepRow(rows, rows.indexOf(row), up)
    }

    @Test
    fun nestedFoldersList() {
        val c = Config(
            policies = listOf(Policy(1, "a"), Policy(2, "b", folder = "Team"), Policy(3, "c", folder = "Office"), Policy(4, "d")),
            folders = listOf(Folder("Office"), Folder("Team", parent = "Office"), Folder("Empty")),
        )
        assertEquals("P1 F:Office F:Team<Office P2<Team P3<Office P4 F:Empty", tree(c))
        assertEquals(2, c.depthOf(PolicyRow.PolicyItem(2)))
        assertEquals("Office \u203a Team", c.folderPath("Team"))
        // Closing Office hides Team and all in it.
        assertEquals("P1 F:Office P4 F:Empty", rowsText(c, c.policyRows(setOf("Office"))))
        // Settings: innermost folder first, then outward, then global.
        val s = c.copy(
            global = Settings(tunnels = listOf("g"), killSwitch = false),
            folders = listOf(Folder("Office", settings = Settings(tunnels = listOf("o"), killSwitch = true)), Folder("Team", parent = "Office", settings = Settings(tunnels = listOf("t"))), Folder("Empty")),
        )
        assertEquals(listOf("t"), s.inherited(s.policies[1]).tunnels)
        assertEquals(true, s.inherited(s.policies[1]).killSwitch)
        assertEquals(listOf("o"), s.inherited(s.policies[2]).tunnels)
        // A folder that is off turns off all inside it.
        val off = c.copy(folders = c.folders.map { if (it.name == "Office") it.copy(off = true) else it })
        assertFalse(off.isOn(off.policies[1]))
        assertTrue(off.isOn(off.policies[0]))
        // Removing Office moves Team and policy 3 up to the top level.
        val r = c.removeFolder("Office")
        assertEquals("", r.folder("Team")!!.parent)
        assertEquals("", r.policies[2].folder)
        // Renaming Office takes Team along.
        assertEquals("Work", c.replaceFolder("Office", Folder("Work")).folder("Team")!!.parent)
        // JSON keeps parent and at.
        val j = Config.parse(c.copy(folders = c.folders + Folder("Late", at = 2)).toJson().toString())
        assertEquals("Office", j.folder("Team")!!.parent)
        assertEquals(2, j.folder("Late")!!.at)
    }

    @Test
    fun nestedFoldersMove() {
        val c = Config(
            policies = listOf(Policy(1, "a"), Policy(2, "b", folder = "A"), Policy(3, "c", folder = "A"), Policy(4, "d")),
            folders = listOf(Folder("A"), Folder("E")),
        )
        assertEquals("P1 F:A P2<A P3<A P4 F:E", tree(c))
        // Down from 1: into A, in front of 2.
        assertEquals("F:A P1<A P2<A P3<A P4 F:E", tree(step(c, PolicyRow.PolicyItem(1), up = false)))
        // Up from 2 (first in A): out of A, above its header.
        assertEquals("P1 P2 F:A P3<A P4 F:E", tree(step(c, PolicyRow.PolicyItem(2), up = true)))
        // Down from 4: right under the empty folder E's header, so into E.
        val inE = step(c, PolicyRow.PolicyItem(4), up = false)
        assertEquals("P1 F:A P2<A P3<A F:E P4<E", tree(inE))
        // E (holding 4) up: first into A as its last item, then in front of 3; E's policy comes along.
        val eUp = step(inE, PolicyRow.FolderRow("E"), up = true)
        assertEquals("P1 F:A P2<A P3<A F:E<A P4<E", tree(eUp))
        assertEquals("P1 F:A P2<A F:E<A P4<E P3<A", tree(step(eUp, PolicyRow.FolderRow("E"), up = true)))
        // And back down: out of A again.
        assertEquals("P1 F:A P2<A P3<A F:E P4<E", tree(step(eUp, PolicyRow.FolderRow("E"), up = false)))
        // An empty folder can move: E up goes in front of 4 (it keeps its place with `at`).
        val e1 = step(c, PolicyRow.FolderRow("E"), up = true)
        assertEquals("P1 F:A P2<A P3<A F:E P4", tree(e1))
        assertEquals(3, e1.folder("E")!!.at)
        // The last policy at the very bottom leaves its folder going down.
        val bottom = Config(policies = listOf(Policy(1, "a"), Policy(2, "b", folder = "A")), folders = listOf(Folder("A")))
        assertEquals("P1 P2", tree(step(bottom, PolicyRow.PolicyItem(2), up = false)).replace("F:A ", "").replace(" F:A", ""))
        // A folder never goes into itself; nesting a folder with setParent.
        val nested = c.setParent("E", "A")
        assertEquals("P1 F:A P2<A P3<A F:E<A P4", tree(nested))
        assertEquals(c, c.setParent("A", "A"))
        assertEquals(nested, nested.setParent("A", "E"))
    }

    @Test
    fun threeDeepAndEveryStep() {
        val c = Config(
            policies = listOf(Policy(1, "a", folder = "C"), Policy(2, "b", folder = "A"), Policy(3, "c")),
            folders = listOf(Folder("A"), Folder("B", parent = "A"), Folder("C", parent = "B"), Folder("E")),
        )
        assertEquals("F:A F:B<A F:C<B P1<C P2<A P3 F:E", tree(c))
        // Under C's last row, with a row of depth 1 below: depths 1 to 3.
        val rows = c.policyRows()
        val d = c.dropRows(rows, PolicyRow.PolicyItem(3))
        assertEquals(1..3, c.dropLevels(d, d.indexOf(PolicyRow.PolicyItem(2))))
        // Under the last row of the list, three deep: four depths.
        val deep = Config(policies = listOf(Policy(3, "c"), Policy(1, "a", folder = "C")), folders = c.folders.filter { it.name != "E" })
        val dd = deep.dropRows(deep.policyRows(), PolicyRow.PolicyItem(3))
        assertEquals(0..3, deep.dropLevels(dd, dd.size))
        // Every row stepped every way: no row lost, the list reads back the same from JSON, and it ends somewhere.
        for (row in c.treeSequence()) for (up in listOf(true, false)) {
            var x = c
            repeat(20) {
                val r = x.policyRows()
                val next = x.stepRow(r, r.indexOf(row), up)
                assertEquals(c.policies.map { it.id }.toSet(), next.policies.map { it.id }.toSet())
                assertEquals(c.folders.map { it.name }.toSet(), next.folders.map { it.name }.toSet())
                assertEquals(next.treeSequence(), Config.parse(next.toJson().toString()).treeSequence())
                // A folder never goes into itself: no chain of parents loops.
                next.folders.forEach { f -> assertTrue(next.folderChain(f.name).last().parent.isEmpty()) }
                x = next
            }
            val r = x.policyRows()
            assertEquals(x, x.stepRow(r, r.indexOf(row), up))
        }
    }

    @Test
    fun routerTunnelsShowTheirType() {
        for ((id, type) in listOf("wgc1" to "WireGuard", "wgx12" to "WireGuard", "ovpnc5" to "OpenVPN", "ovx1" to "OpenVPN", "skx2" to "Snakey")) {
            assertEquals("Osaka ($type)", routerTunnelLabel(id, "Osaka"))
            assertEquals("$id ($type)", routerTunnelLabel(id))
        }
        // What this app does not know is not guessed.
        assertEquals("Osaka", routerTunnelLabel("new1", "Osaka"))
        // An older router or core sends the id as the name.
        assertEquals("wgc4 (WireGuard)", routerTunnelLabel("wgc4", "wgc4"))
    }

    @Test
    fun pickedRouterTunnel() {
        val pl = Place(PLACE_ROUTER_POLICY, routerPolicy = "Tokyo", routerTunnel = "wgc3")
        assertEquals("wgc3", pl.toJson().optString("router_tunnel"))
        assertEquals(pl, Place.from(pl.toJson()))
        assertFalse(Place(ACTION_DIRECT, routerTunnel = "wgc3").toJson().has("router_tunnel"))
        assertFalse(Config.answer("""{"policies":[{"id":1,"at_routers":{"k":{"action":"direct","router_tunnel":"A"}}}]}""").newer)
        val home = Status.parse(
            """{"home":{"state":"home","policies":[{"id":4,"name":"Tokyo","choices":[{"id":9,"tunnel":"wgc3","name":"Osaka","active":"wgc3"},{"id":10,"tunnel":"wgc4","active":"wgc3"}]},{"id":5,"name":"Old"}]}}""",
        ).home
        assertEquals(listOf(RouterChoice("wgc3", "Osaka"), RouterChoice("wgc4", "wgc4", usable = false)), home.policies[0].choices)
        assertEquals(emptyList<RouterChoice>(), home.policies[1].choices)
    }

    @Test
    fun watchesRoutersAsTheCoreDoes() {
        assertFalse(Config().watchesRouters)
        assertTrue(Config(mode = MODE_CONNECTED).watchesRouters)
        assertTrue(Config(policies = listOf(Policy(id = 1, name = "Work", action = ACTION_VIA))).watchesRouters)
        assertFalse(Config(profiles = listOf(Profile(id = 1, name = "Home"))).watchesRouters)
        assertTrue(Config(profiles = listOf(Profile(id = 1, name = "Home", routers = listOf("key")))).watchesRouters)
        // Alone: its policies can be chosen only after they were seen.
        assertTrue(Config(routers = listOf(RouterLink(key = "key"))).watchesRouters)
    }

    @Test
    fun routerPoliciesAreKnownAwayToo() {
        val s = Status.parse(
            """{"home":{"state":"home","key":"here","policies":[{"id":1,"name":"Live"}]},"router_policies":{"here":["Old"],"office":["Guests"],"silent":[]}}""",
        )
        // On its network the live list wins; elsewhere the last one.
        assertEquals(listOf("Live"), s.offered(RouterLink(key = "here")))
        assertEquals(listOf("Guests"), s.offered(RouterLink(key = "office", offered = listOf("Noted"))))
        // It offers none, which is not the same as not seen yet.
        assertEquals(emptyList<String>(), s.offered(RouterLink(key = "silent")))
        assertEquals(null, s.offered(RouterLink(key = "new")))
        assertEquals(listOf("Noted"), Status().offered(RouterLink(key = "office", offered = listOf("Noted"))))
    }

    @Test
    fun routersAreFoundByNameGroupAndTag() {
        val r = RouterLink(key = "k", name = "Caf\u00e9", group = "Paris", tags = listOf("family", "fibre"))
        listOf("", " cafe ", "PAR", "fib", "caf\u00e9").forEach { assertTrue(it, r.matches(it)) }
        assertFalse(r.matches("office"))
    }

    @Test
    fun rulesOfARecord() {
        fun record(json: String) = Record.parseList("[$json]").single()
        val phone = record("""{"app":{"id":"com.android.chrome"},"dst":"[2001:db8::1]:443","name":"github.com","took_ms":2345}""")
        assertEquals("2.3 s", phone.took)
        assertEquals(
            listOf("Chrome" to "app:id:com.android.chrome", "github.com" to "github.com", "2001:db8::1" to "cidr:2001:db8::1/128"),
            phone.rules("Chrome"),
        )
        // A lookup's address is the DNS server's; one word is no site.
        val lookup = record("""{"dst":"192.0.2.1:53","name":"printer","lookup":true,"took_ms":0}""")
        assertEquals("0 ms", lookup.took)
        assertTrue(lookup.rules("Unknown app").isEmpty())
        // On a Mac: Safari, not WebKit's process that works for it.
        val mac = record("""{"app":{"path":"/System/WebKit.framework/com.apple.WebKit.Networking","owners":["/Applications/Safari.app/Contents/MacOS/Safari"]},"dst":"203.0.113.9:443"}""")
        assertNull(mac.took)
        assertEquals(listOf("Safari" to "app:/Applications/Safari.app", "203.0.113.9" to "cidr:203.0.113.9/32"), mac.rules(mac.programName))
        val windows = record("""{"app":{"path":"C:\\Tools\\a.exe"},"dst":""}""")
        assertEquals(listOf("a" to "app:C:\\Tools\\a.exe"), windows.rules(windows.programName))
    }

    /** Network numbers have 32 bits: a larger one than an Int holds stays as it is. */
    @Test
    fun largeNetworkNumbers() {
        val p = Config.parse("""{"policies":[{"id":1,"name":"x","asns":[4200000000]}]}""").policies[0]
        assertEquals(listOf(4200000000L), p.asns)
        assertEquals(4200000000L, p.toJson().getJSONArray("asns").getLong(0))
        assertEquals(listOf(4294967295L), RuleText.apply("", "asn:4294967295\nasn:4294967296\nasn:0", p).asns)
        assertEquals(1, RuleText.problems(RuleText.parse("asn:4294967296", RULES_SITES)).size)
        assertEquals(listOf(4200000000L, 4200000001L), p.with(Rule(RuleKind.Asn, "4200000001")).asns)
    }

    @Test
    fun routerCopiesAskForIconsFirst() {
        val ask = RouterCopies.parse("""{"router":"Flat","key":"k","enter":4,"policies":[]}""")
        assertEquals(RouterCopies(enter = 4), ask)
        assertEquals("wrong", RouterCopies.parse("""{"enter":4,"problem":"wrong","policies":null}""").problem)
        // A router that asks for none gives its policies at once.
        assertEquals(RouterCopies(listOf("Work"), id = "a"), RouterCopies.parse("""{"id":"a","policies":[{"name":"Work"}]}"""))
        var entry = PairEntry(count = ask.enter)
        for (n in listOf(5, 5, 0)) entry = entry.add(n)
        assertFalse(entry.isFull)
        entry = entry.add(63).add(7)
        assertTrue(entry.isFull)
        assertEquals(listOf(5, 5, 0, 63), entry.numbers)
        assertFalse(entry.undo().isFull)
    }
}
