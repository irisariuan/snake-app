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
    override fun setOnline(online: Boolean) {}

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
        val model = ComputersModel(CoreCalls({ core }), scope, { problems += it })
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
            computers.show(listOf(ComputerPlace.Of("studio"), ComputerPlace.Gateway("studio")))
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
