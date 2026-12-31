package com.ariuan.snake

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** A core with one computer, "studio"; answer decides each remote call (path without /v1/remote/studio). */
private class FakeCore(val answer: (String, String, JSONObject) -> ApiResult) : CoreApi {
    val calls = java.util.Collections.synchronizedList(mutableListOf<String>())
    override val demo = false
    override val version = ""
    override val running = false
    override fun tunSetup() = "{}"
    override fun start(tunFd: Int) {}
    override fun stop() {}
    override fun networkChanged() {}
    override fun setNetworks(networks: String) {}
    override fun setOnline(online: Boolean) {}
    override fun setMetered(metered: Boolean) {}
    override fun setZone(name: String, ahead: Int) {}

    override fun call(method: String, path: String, body: String?): ApiResult {
        calls += "$method $path"
        if (path == "/v1/computers") return ApiResult(200, """[{"id":"studio","name":"Studio","addr":"192.0.2.7:7446"}]""")
        return answer(method, path.removePrefix("/v1/remote/studio"), JSONObject(body ?: "{}"))
    }
}

class ComputersTest {
    private val refused = ApiResult(502, """{"error":"cannot reach Studio","refused":true}""")

    /** Runs a test on one thread, as the app does on the main one. */
    private fun run(core: FakeCore, test: suspend (ComputersModel, ComputerModel, MutableList<Problem>) -> Unit) = runBlocking {
        val scope = CoroutineScope(coroutineContext + kotlinx.coroutines.Job())
        val problems = mutableListOf<Problem>()
        val model = ComputersModel(android.app.Application(), CoreCalls({ core }), scope, { problems += it })
        try {
            model.refresh()
            withTimeout(20_000) { test(model, model.model("studio")!!, problems) }
        } finally {
            scope.cancel()
        }
    }

    private suspend fun until(what: () -> Boolean) {
        while (!what()) delay(5)
    }

    private fun view(c: ServerConfig) = ApiResult(200, JSONObject().put("config", c.toJson()).toString())

    /** JSON as maps and lists, which can be compared (Android's org.json has no such thing). */
    private fun plain(v: Any): Any = when (v) {
        is JSONObject -> v.keys().asSequence().associateWith { plain(v.get(it)) }
        is JSONArray -> (0 until v.length()).map { plain(v.get(it)) }
        else -> v
    }

    @Test
    fun serverConfigKeepsEveryField() {
        val text = """{"on":true,"host":"h","cert":"c","port":1,"no_viper":true,"ws":true,"ws_path":"/p","mamba_port":2,"cobra_port":3,
            "krait":true,"krait_meet":"https://meet.example.org","krait_stun":["stun.example.org:3478"],
            "passthrough":true,"congestion":"bbr","mtu":1300,"address":"10.1.0.1/24","routes":["10.0.0.0/8"],
            "devices":[{"name":"a","pin":"p","mamba_key":"m","address":"10.1.0.2"}],
            "gateway":{"on":true,"interface":"en0","devices":[{"name":"tv","address":"192.0.2.9"}],"home":{"network":"n","router":"r","mac":"m"}},
            "openvpn":{"on":true,"port":4,"tcp":true,"network":"n","ca":"a","cert":"b","clients":[{"name":"x","cn":"y","address":"z"}]},
            "wireguard":{"on":true,"port":5,"network":"w","clients":[{"name":"q","public_key":"k","address":"v"}]},"allow_sleep":true}"""
        assertEquals(plain(JSONObject(text)), plain(ServerConfig.from(JSONObject(text)).toJson()))
    }

    @Test
    fun settingsFindPortsUsedTwice() {
        val s = ServerSettings(ServerConfig(on = true, openVpnOn = true, mambaPort = 1194, port = 4443, cert = "c"))
        assertEquals("Mamba already uses UDP port 1194. Give OpenVPN another.", s.problem)
        // A server that is off holds no port.
        assertNull(ServerSettings(ServerConfig(on = true, mambaPort = 1194, port = 4443, cert = "c")).problem)
        val new = ServerSettings(ServerConfig())
        assertTrue(new.mamba && new.viper && new.problem == null)
        assertNotNull(new.copy(mambaPort = "+5").problem)
        assertNotNull(new.copy(host = "example.org:443").problem)
        assertNull(new.copy(host = "2001:db8::1").problem)
        assertNotNull(new.copy(mtu = "2000").problem)
        val c = new.copy(routes = "10.0.0.0/8, 192.168.0.0/16").applyTo(ServerConfig(devices = listOf(ServerDevice("a", "p"))))
        assertEquals(listOf("10.0.0.0/8", "192.168.0.0/16"), c.routes)
        assertEquals(1, c.devices.size)
        assertEquals(0, c.openVpnPort)
    }

    /** Krait alone: no host, no port, but a meeting point. */
    @Test
    fun krait() {
        val s = ServerSettings(ServerConfig()).copy(mamba = false, viper = false, krait = true)
        assertEquals("Krait needs a meeting point. Enter its address, such as https://meet.example.org.", s.problem)
        for (bad in listOf("meet.example.org", "https://", "https://a b", "ftp://meet.example.org")) {
            assertTrue(bad, s.copy(kraitMeet = bad).problem!!.contains("whole address"))
        }
        for (fine in listOf("https://my_meet.example.org", "https://münchen.example", "http://192.168.1.2:8080/meet")) {
            assertNull(fine, s.copy(kraitMeet = fine).problem)
        }
        val good = s.copy(kraitMeet = " https://meet.example.org ", kraitStun = "stun.example.org:3478, ")
        assertNull(good.problem)
        val c = good.applyTo(ServerConfig())
        assertTrue(c.krait && !c.isNew)
        assertEquals("https://meet.example.org", c.kraitMeet)
        assertEquals(listOf("stun.example.org:3478"), c.kraitStun)
        assertEquals(listOf(SnakeyProtocol.KRAIT to null), c.protocols)
        assertTrue(c.portsNote("the computer").contains("no port"))
        assertTrue(c.copy(mambaPort = 7443).portsNote("the computer").contains("router: UDP 7443. Krait"))
        assertFalse(ServerView.parse("""{"status":{"on":true}}""").hasKrait)
        val v = ServerView.parse("""{"status":{"on":true,"krait":true,"krait_room":"r","krait_online":true}}""")
        assertTrue(v.hasKrait && v.kraitOnline && v.kraitRoom == "r")
    }

    @Test
    fun profileFileNames() {
        assertEquals("a-b.ovpn", VpnProfile(ServerVpn.OPENVPN, "a/b", "").fileName)
        assertEquals("My-Phone-of-201.conf", VpnProfile(ServerVpn.WIREGUARD, "My Phone of 2017 x", "").fileName)
        assertEquals("client.conf", VpnProfile(ServerVpn.WIREGUARD, "\u65e5\u672c", "").fileName)
        assertFalse(VpnProfile(ServerVpn.WIREGUARD, "a", "SECRET").toString().contains("SECRET"))
    }

    @Test
    fun deviceCodes() {
        val pin = "sha256:" + "A".repeat(43)
        assertEquals(ServerDevice("", pin), serverDeviceIn(" $pin\n"))
        val code = java.util.Base64.getUrlEncoder().withoutPadding().encodeToString("""{"v":1,"name":"Phone","pin":"$pin","mamba_key":"k"}""".toByteArray())
        assertEquals(ServerDevice("Phone", pin, "k"), serverDeviceIn("here: snakey-device:" + code.chunked(20).joinToString("\n")))
        assertNull(serverDeviceIn("snakey-device:nonsense"))
        // The code a tunnel shows is one the other side reads.
        val tunnel = Tunnel(id = "t", name = "T", type = TYPE_SNAKEY, conf = """{"name":"Ann's phone??>","pin":"$pin","krait":{"pub":"k="}}""")
        val shown = tunnel.snakeyDeviceCode
        assertFalse(shown.any { it in "+/= " })
        assertEquals(ServerDevice("Ann's phone??>", pin, "k="), serverDeviceIn(shown))
        assertEquals("", tunnel.copy(conf = """{"pin":"sha256:short"}""").snakeyDeviceCode)
        assertNull(serverDeviceIn("A".repeat(43)))
        assertEquals("snake-control:192.0.2.1:7447", snakeControlTarget("x snake-control:192.0.2.1:7447 y"))
    }

    @Test
    fun switchesShowAtOnceAndGoBackWhenRefused() {
        var broken = false
        var list = """[{"id":1,"name":"A","on":true,"text":"Not tunnelled"},{"id":2,"name":"B","on":true,"text":"Not tunnelled"}]"""
        val core = FakeCore { method, path, _ ->
            when {
                path == "/status" -> ApiResult(200, """{"version":"1"}""")
                method == "POST" && broken -> ApiResult(409, """{"error":"no such policy"}""")
                method == "POST" -> ApiResult(200, """[{"id":1,"name":"A","on":false,"text":"Off"},{"id":2,"name":"B","on":true,"text":"Not tunnelled"}]""".also { list = it })
                else -> ApiResult(200, list)
            }
        }
        run(core) { _, there, problems ->
            there.refresh()
            there.switchPolicy(there.policies.value!![0], false)
            assertFalse(there.policies.value!![0].on)
            assertEquals("Off", there.policies.value!![0].detail)
            until { core.calls.contains("POST /v1/remote/studio/policies/1") }
            delay(50)
            assertTrue(problems.isEmpty())
            broken = true
            there.switchPolicy(there.policies.value!![1], false)
            assertFalse(there.policies.value!![1].on)
            until { problems.isNotEmpty() }
            assertTrue(there.policies.value!![1].on)
            assertFalse(there.policies.value!![0].on)
            assertEquals("Turning \u201cB\u201d off was undone. No such policy.", problems[0].text)
            assertEquals("On \u201cStudio\u201d", problems[0].title)
        }
    }

    /** A device pairs with the computer just after the phone has read the setup it changes. */
    @Test
    fun aDevicePairedMeanwhileStays() {
        var config = ServerConfig(host = "h")
        var revision = 1
        var reads = 0
        var restless = false
        val core = FakeCore { method, path, body ->
            fun now() = ApiResult(200, JSONObject().put("config", config.toJson()).put("revision", "r$revision").toString())
            when {
                method == "PUT" && path == "/server?revision=r$revision" -> {
                    config = ServerConfig.from(body)
                    revision++
                    now()
                }
                method == "PUT" -> ApiResult(409, """{"error":"the server's settings changed meanwhile: read them again and redo the change"}""")
                path == "/server" -> now().also {
                    if (++reads == 2) config = config.copy(devices = listOf(ServerDevice("Phone", "p")))
                    if (reads == 2 || restless) revision++
                }
                else -> ApiResult(200, "{}")
            }
        }
        run(core) { _, there, problems ->
            there.refreshServer()
            there.changeServer("") { it.copy(on = true) }
            until { !there.isWaiting }
            assertTrue(problems.isEmpty())
            assertTrue(config.on)
            assertEquals(listOf("Phone"), config.devices.map { it.name })
            assertEquals(config, there.server.value!!.config)
            // One that never keeps still is told, not asked for ever.
            restless = true
            there.changeServer("") { it.copy(host = "other") }
            until { problems.isNotEmpty() }
            assertEquals("h", there.server.value!!.config!!.host)
            assertEquals(2 + 4, core.calls.count { it.startsWith("PUT") })
        }
    }

    /** A computer that lets others do everything: its settings with their revision, as the helper keeps them. */
    private class Helper {
        var config = JSONObject("""{"version":1,"mode":"isolated","tunnels":[],"rule_lists":[],"profile_switches":true,
            "policies":[{"id":1,"name":"A","enabled":true},{"id":2,"name":"B","enabled":true}]}""")
        var revision = 1

        /** The next save arrives, but its answer does not. */
        var loseAnswer = false

        /** Nothing arrives. */
        var down = false

        /** Runs when the state is asked for. */
        var onStatus: () -> Unit = {}
        val sent = mutableListOf<String>()

        fun edit(change: (JSONObject) -> Unit) {
            change(config)
            revision++
        }

        val core = FakeCore { method, path, body ->
            val lost = ApiResult(502, """{"error":"cannot reach Studio"}""")
            when {
                down -> lost
                path == "/status" -> {
                    onStatus()
                    ApiResult(200, """{"version":"1","running":true,"config_revision":"r$revision"}""")
                }
                path == "/tunnels/nl/check" -> ApiResult(200, "{}")
                path == "/records" -> ApiResult(200, """[{"time":"2026-12-22T00:00:00Z","app":{"path":"/Applications/Safari.app/Contents/MacOS/Safari"},"dst":"192.0.2.1:443"}]""")
                method == "GET" && path == "/config" -> ApiResult(200, JSONObject(config.toString()).put("revision", "r$revision").toString())
                method == "PUT" -> {
                    sent += path
                    if (path != "/config?revision=r$revision") {
                        ApiResult(409, """{"error":"the settings changed meanwhile"}""")
                    } else {
                        config = JSONObject(body.toString())
                        revision++
                        if (loseAnswer) lost.also { loseAnswer = false }
                        else ApiResult(200, """{"version":"1","running":true,"config_revision":"r$revision","revision":"r$revision"}""")
                    }
                }
                else -> ApiResult(404, "{}")
            }
        }
    }

    private fun Config.named(id: Int, name: String) = copy(policies = policies.map { if (it.id == id) it.copy(name = name) else it })
    private val AppModel.names get() = config.value.policies.map { it.name }

    @Test
    fun aComputersSettingsAreReadWhenTheyChangeThere() {
        val helper = Helper()
        run(helper.core) { _, there, _ ->
            there.refresh()
            assertFalse(there.pages.loaded.value)
            assertFalse(helper.core.calls.any { it.endsWith("/config") || it.endsWith("/policies") || it.endsWith("/records") })
            there.refresh(settings = true)
            assertEquals(listOf("A", "B"), there.pages.names)
            there.refresh(settings = true)
            assertEquals(1, helper.core.calls.count { it.endsWith("/config") })
            helper.edit { it.getJSONArray("policies").remove(0) }
            there.refresh(settings = true)
            assertEquals(listOf("B"), there.pages.names)
        }
    }

    @Test
    fun aCheckedTunnelReadsNoActivity() {
        val helper = Helper()
        run(helper.core) { _, there, problems ->
            there.pages.checkTunnel("nl", "NL")
            until { there.pages.checking.value.isEmpty() }
            assertTrue(problems.isEmpty())
            assertEquals("r1", there.pages.status.value.configRevision)
            assertFalse(helper.core.calls.any { it.endsWith("/config") || it.endsWith("/records") })
            assertTrue(there.pages.records.value.isEmpty())
        }
    }

    @Test
    fun savesInARowAreMadeOnTopOfEachOther() {
        val helper = Helper()
        run(helper.core) { _, there, problems ->
            there.refresh(settings = true)
            val pages = there.pages
            pages.save(pages.config.value.named(1, "C"))
            pages.save(pages.config.value.named(2, "D"))
            assertEquals(listOf("C", "D"), pages.names)
            until { !there.isWaiting }
            assertTrue(problems.isEmpty())
            assertEquals(listOf("/config?revision=r1", "/config?revision=r2"), helper.sent)
            assertEquals(listOf("C", "D"), pages.names)
            assertFalse(helper.config.has("revision"))
        }
    }

    @Test
    fun aSaveOnOlderSettingsIsUndoneAndCanBeEditedAgain() {
        val helper = Helper()
        run(helper.core) { computers, there, problems ->
            there.refresh(settings = true)
            val pages = there.pages
            helper.edit { it.getJSONArray("policies").getJSONObject(1).put("name", "Other") }
            computers.show(listOf(ComputerPlace.Device(DeviceCard.ofComputer("studio")), ComputerPlace.Page("studio", ComputerPage.POLICIES), ComputerPlace.Editor("studio", Editing.OfPolicy(1))))
            pages.drafts.state("policy") { "typed" }
            pages.save(pages.config.value.named(1, "C"), Editing.OfPolicy(1))
            assertEquals(listOf("C", "B"), pages.names)
            computers.back()
            until { problems.isNotEmpty() }
            assertEquals(listOf("A", "Other"), pages.names)
            assertEquals("On \u201cStudio\u201d", problems[0].title)
            assertEquals("Could not save. The settings changed meanwhile. The change was undone.", problems[0].text)
            assertTrue(problems[0].canAgain())
            problems[0].again!!()
            assertEquals(ComputerPlace.Editor("studio", Editing.OfPolicy(1)), computers.pages.value.last())
            assertEquals("typed", pages.drafts.state("policy") { "" }.value)
            // Made on the settings as they are now, it goes through.
            pages.save(pages.config.value.named(1, "C"), Editing.OfPolicy(1))
            until { !there.isWaiting }
            assertEquals(1, problems.size)
            assertEquals(listOf("C", "Other"), pages.names)
        }
    }

    @Test
    fun aLostAnswerIsNoRefusal() {
        val helper = Helper()
        run(helper.core) { _, there, problems ->
            there.refresh(settings = true)
            val pages = there.pages
            helper.loseAnswer = true
            pages.save(pages.config.value.named(1, "C"))
            pages.save(pages.config.value.named(2, "D"))
            until { !there.isWaiting }
            assertTrue(problems.isEmpty())
            assertEquals(listOf("C", "D"), pages.names)
            // Nothing can be asked: it may have been saved.
            helper.down = true
            pages.save(pages.config.value.named(1, "E"))
            until { problems.isNotEmpty() }
            assertEquals("This may not have been saved. Cannot reach Studio.", problems[0].text)
            helper.down = false
            helper.edit { it.getJSONArray("policies").getJSONObject(0).put("name", "E") }
            there.refresh(settings = true)
            assertEquals(listOf("E", "D"), pages.names)
        }
    }

    @Test
    fun settingsOfANewerSnakeAreNotCutShort() {
        val helper = Helper()
        helper.config.put("tunnels", JSONArray().put(5))
        run(helper.core) { _, there, problems ->
            there.refresh(settings = true)
            there.pages.save(there.pages.config.value.named(1, "C"))
            assertTrue(problems.single().text.contains("Update Snake on this phone"))
            assertEquals(listOf("A", "B"), there.pages.names)
            assertTrue(helper.sent.isEmpty())
        }
    }

    @Test
    fun settingsThisAppDoesNotKnowComeBackWhole() {
        val helper = Helper()
        helper.config.getJSONArray("policies").getJSONObject(0).put("leak", JSONObject().put("block_new", false))
        run(helper.core) { _, there, problems ->
            there.refresh(settings = true)
            there.pages.save(there.pages.config.value.named(1, "C"))
            until { !there.isWaiting }
            assertTrue(problems.isEmpty())
            val saved = helper.config.getJSONArray("policies").getJSONObject(0)
            assertEquals("C", saved.getString("name"))
            assertFalse(saved.getJSONObject("leak").getBoolean("block_new"))
        }
    }

    @Test
    fun activityIsNotKeptAndARemovedComputerIsForgotten() {
        val helper = Helper()
        run(helper.core) { computers, there, _ ->
            computers.show(listOf(ComputerPlace.Page("studio", ComputerPage.ACTIVITY)))
            there.refresh(activity = true)
            assertEquals("Safari", there.pages.label(there.pages.records.value.single()))
            computers.back()
            assertTrue(there.pages.records.value.isEmpty())

            // Left while its state is on the way: the activity is not kept either.
            computers.show(listOf(ComputerPlace.Page("studio", ComputerPage.ACTIVITY)))
            helper.onStatus = {
                helper.onStatus = {}
                computers.back()
            }
            there.refresh(activity = true)
            assertTrue(there.pages.records.value.isEmpty())
            computers.remove(there.computer.value)
            assertNull(computers.model("studio"))
        }
    }

    @Test
    fun anOlderSnakeShowsItsSwitchesOnly() {
        run(FakeCore { _, path, _ -> ApiResult(200, if (path == "/status") """{"version":"1"}""" else """[{"id":1,"name":"A","on":true}]""") }) { _, there, _ ->
            there.refresh(settings = true, activity = true)
            assertEquals(1, there.policies.value?.size)
            assertFalse(there.pages.loaded.value)
        }
    }

    @Test
    fun aFewLostReadingsKeepTheScreen() {
        var lost = false
        run(FakeCore { _, path, _ -> if (lost) refused else ApiResult(200, if (path == "/status") """{"version":"1"}""" else "null") }) { _, there, _ ->
            there.refresh()
            assertEquals("1", there.status.value?.version)
            assertEquals(emptyList<PolicySwitch>(), there.policies.value)
            lost = true
            repeat(2) { there.refresh() }
            assertNotNull(there.status.value)
            there.refresh()
            assertNull(there.status.value)
            assertEquals("Cannot reach Studio.", there.problem.value)
        }
    }

    @Test
    fun aSaveStartsFromWhatTheComputerHasThen() {
        var has = ServerConfig(on = true)
        val core = FakeCore { method, _, body ->
            if (method == "PUT") has = ServerConfig.from(body)
            view(has)
        }
        run(core) { computers, there, problems ->
            there.refreshServer()
            // A device paired meanwhile, which this phone has not seen.
            has = has.copy(devices = listOf(ServerDevice("Phone", "p")))
            computers.show(listOf(ComputerPlace.Device(DeviceCard.ofComputer("studio")), ComputerPlace.Gateway("studio")))
            computers.saveFromPage(there, "Naming") { it.copy(gatewayDevices = it.gatewayDevices + GatewayDevice("TV", "192.0.2.9")) }
            assertTrue(computers.working.value)
            assertEquals(1, there.server.value?.config?.gatewayDevices?.size)
            until { !computers.working.value }
            assertEquals(1, computers.pages.value.size)
            assertEquals(1, has.devices.size)
            assertEquals(1, has.gatewayDevices.size)
            assertTrue(problems.isEmpty())
        }
    }

    @Test
    fun aRefusedSaveTellsItsPageOrADialog() {
        val core = FakeCore { method, _, _ -> if (method == "PUT") ApiResult(400, """{"error":"bad address"}""") else view(ServerConfig()) }
        run(core) { computers, there, problems ->
            there.refreshServer()
            computers.open(ComputerPlace.Gateway("studio"))
            computers.saveFromPage(there, "Naming") { it.copy(on = true) }
            until { !computers.working.value }
            assertEquals("Naming was undone. Bad address.", computers.complaint.value)
            assertEquals(1, computers.pages.value.size)
            computers.saveFromPage(there, "Naming") { it.copy(on = true) }
            computers.back()
            until { problems.isNotEmpty() }
            assertNull(computers.complaint.value)
            assertFalse(there.server.value!!.config!!.on)
            // The whole screen is gone: the next one tells it.
            computers.saveFromPage(there, "Naming") { it.copy(on = true) }
            computers.closed()
            until { problems.size == 2 }
        }
    }

    @Test
    fun aProfileIsKeptUntilThePersonIsDone() {
        var lose = false
        var has = ServerConfig()
        val core = FakeCore { method, _, body ->
            if (method != "POST") return@FakeCore view(has)
            has = has.copy(wireGuardClients = has.wireGuardClients + VpnClient(ServerVpn.WIREGUARD, "k", body.optString("name")))
            if (lose) refused else ApiResult(200, """{"name":"Tablet","profile":"P"}""")
        }
        run(core) { computers, there, _ ->
            there.refreshServer()
            computers.open(ComputerPlace.Client("studio", ServerVpn.WIREGUARD))
            computers.addClient(there, ServerVpn.WIREGUARD, "Tablet", "h")
            assertTrue(there.newClient.value != null && there.newClient.value?.profile == null)
            until { !computers.working.value }
            assertEquals("P", there.newClient.value?.profile?.profile)
            there.newClient.value = null
            lose = true
            computers.addClient(there, ServerVpn.WIREGUARD, "Other", "h")
            until { !computers.working.value }
            assertNull(there.newClient.value)
            assertTrue(computers.complaint.value!!.startsWith("\u201cOther\u201d was added, but its profile did not arrive."))
        }
    }

    @Test
    fun aPairingEndsOnTheComputerWhenItsPageCloses() {
        val gate = CompletableDeferred<Unit>()
        val core = FakeCore { method, path, _ ->
            if (method == "POST" && path == "/server/pair") runBlocking { gate.await() }
            ApiResult(200, """{"id":"w1","state":"waiting"}""")
        }
        run(core) { _, there, _ ->
            there.pairing.open()
            // Closed before the wait even started there.
            there.pairing.close()
            gate.complete(Unit)
            until { core.calls.contains("POST /v1/remote/studio/server/pair/w1/cancel") }
            assertNull(there.pairing.state.value)
        }
    }

    @Test
    fun theIconsAreEnteredOnTheDevice() {
        val bodies = java.util.Collections.synchronizedList(mutableListOf<String>())
        val core = FakeCore { _, path, body ->
            if (body.length() > 0) bodies += path + body.keys().asSequence().sorted().map { " $it=${body.get(it)}" }.joinToString("")
            when {
                path.endsWith("/answer") -> ApiResult(200, """{"id":"laptop","name":"Laptop"}""")
                path == "/v1/computers/pair" -> ApiResult(200, """{"id":"j1","enter":true,"icons":[]}""")
                else -> ApiResult(200, """{"id":"w1","state":"waiting","enter":[{"n":1,"color":3,"name":"Blue Gaze"}]}""")
            }
        }
        run(core) { computers, there, _ ->
            val join = runBlocking { computers.join("192.0.2.9", "Phone") }.getOrThrow()
            assertTrue(join.enter)
            var entry = PairEntry.ofServer()
            for ((n, color) in listOf(3 to 0, 3 to 4, 63 to 4, 0 to 1, 5 to 2, 6 to 3)) entry = entry.copy(color = color).add(n)
            assertTrue(entry.isFull)
            assertEquals(listOf(PairPick(3, 0), PairPick(3, 4), PairPick(63, 4), PairPick(0, 1)), entry.undo().picks)
            runBlocking { computers.answer(join.id, PairAnswer.Entered(entry.undo().undo().undo().undo().picks)) }.getOrThrow()
            there.pairing.open()
            until { there.pairing.state.value != null }
            assertEquals(listOf(PairJoin.Icon(1, "Blue Gaze", 3)), there.pairing.state.value!!.enter)
            assertNull(there.pairing.state.value!!.compared(true))
            assertEquals(
                listOf("/v1/computers/pair colors=true name=Phone where=192.0.2.9", "/server/pair colors=true name="),
                listOf(bodies[0], bodies[2]),
            )
            val sent = JSONArray(bodies[1].substringAfter("/v1/computers/pair/j1/answer entered="))
            assertEquals(1, sent.length())
            assertEquals(3 to 0, sent.getJSONObject(0).let { it.getInt("n") to it.getInt("color") })
        }
    }

    @Test
    fun anOlderDeviceIsComparedOnlyWhenChosen() {
        val icons = """[{"n":1,"name":"Knife"}]"""
        val p = ServerPairing.parse("""{"id":"w1","state":"waiting","enter":$icons,"older":{"from":"192.0.2.5","icons":[{"n":2,"name":"Fork"}]}}""")
        assertNull(p.compared(false))
        assertEquals(listOf("Fork"), p.compared(true)!!.map { it.name })
        assertEquals("192.0.2.5", p.older!!.from)
        assertTrue(ServerPairing.parse("""{"id":"w1","state":"waiting","older_refused":true}""").olderRefused)
        assertTrue(ServerPairing.parse("""{"id":"w1","state":"waiting","older_again":true}""").olderAgain)
        // An older helper, or the device after the person said they match.
        assertEquals(listOf("Knife"), ServerPairing.parse("""{"id":"w1","state":"icons","icons":$icons}""").compared(false)!!.map { it.name })
    }

    @Test
    fun differingIconsStopThePairing() {
        val core = FakeCore { _, _, _ -> ApiResult(200, """{"id":"w1","state":"icons","icons":[{"n":1,"name":"Fork"}]}""") }
        run(core) { _, there, _ ->
            there.pairing.open()
            until { there.pairing.state.value != null }
            there.pairing.answer(false)
            assertEquals("Not paired. The icons differed, so nothing was shared.", there.pairing.complaint.value)
            until { core.calls.contains("POST /v1/remote/studio/server/pair/w1/answer") }
        }
    }
}
