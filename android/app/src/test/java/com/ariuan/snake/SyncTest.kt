package com.ariuan.snake

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private class SyncCore(val answer: (String, JSONObject) -> ApiResult) : CoreApi {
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
        val call = "$method ${path.removePrefix("/v1/sync")}"
        calls += call + (body?.takeIf { it != "null" } ?: "")
        return answer(call, JSONObject(body ?: "{}"))
    }
}

class SyncTest {
    private val paired = """{"home":"Home PC","addr":"192.0.2.7:7447","on":true,"busy":false,"has_key":true,"notes":[]}"""

    private fun run(core: SyncCore, test: suspend (SyncModel, MutableList<Problem>) -> Unit) = runBlocking {
        val scope = CoroutineScope(coroutineContext + Job())
        val problems = mutableListOf<Problem>()
        try {
            withTimeout(20_000) { test(SyncModel(CoreCalls({ core }), scope) { problems += it }, problems) }
        } finally {
            scope.cancel()
        }
    }

    private suspend fun until(what: () -> Boolean) {
        while (!what()) delay(5)
    }

    private fun SyncModel.enter() = repeat(5) { n -> change { it.add(n) } }

    @Test
    fun readsTheState() {
        val v = SyncView.parse(
            """{"home":"Home PC","on":true,"busy":true,"has_key":false,"last":"2026-12-29T08:00:00Z","problem":"p","needs":"key","key_from":"Surface",
               "link_name":"Mac","revision":"a-3","notes":[{"id":"1","at":"2026-12-29T07:00:00Z","kind":"arrived_off","names":["Work","Home"]},{"id":"2","kind":"later"}]}""",
        )
        assertEquals("Surface", v.keyFrom)
        assertEquals("a-3", v.revision)
        assertNotNull(v.last)
        assertTrue(v.notes[0].text!!.contains("Work, Home"))
        assertNull(v.notes[1].text)
        assertTrue(v.paired)
        assertFalse(SyncView.parse("""{"home":"","on":false,"notes":null}""").paired)
        // It may be paired all the same: saves then name their revision.
        assertTrue(SyncView.parse("""{"home":"","file_error":"damaged"}""").paired)
    }

    @Test
    fun namesOfOtherDevicesAreShownPlainly() {
        val note = SyncNote("1", null, "exit", "A\u202Eb")
        assertFalse(note.text!!.contains('\u202E'))
    }

    /** The kinds in snake-core's policysync.NoticeKind. */
    @Test
    fun everyNoticeHasWords() {
        val kinds = listOf(
            "policy_twice", "list_twice", "extension_twice", "folder", "exit", "defaults", "order", "default_profile_deleted",
            "tunnel", "tunnel_apart", "tunnels_removed", "rules_kept", "rules_apart", "list_kept", "arrived_off",
        )
        assertEquals(emptyList<String>(), kinds.filter { SyncNote("1", null, it, "A", "B", listOf("A")).text == null })
        assertTrue(listOf("rules_apart", "list_kept").all { SyncNote("1", null, it, "Work", "Work 2").text!!.contains("\u201cWork 2\u201d") })
    }

    @Test
    fun pairsWithTheIcons() {
        val core = SyncCore { call, body ->
            when (call) {
                "POST /pair" -> ApiResult(200, """{"id":"j1","enter":true}""")
                "POST /pair/j1/answer" -> ApiResult(200, if (body.optJSONArray("entered")?.length() == 5) paired else """{"error":"no"}""")
                else -> ApiResult(200, """{"home":""}""")
            }
        }
        run(core) { sync, _ ->
            sync.refresh()
            sync.pair("192.0.2.7", "Pixel")
            assertTrue(sync.join.value is SyncJoin.Connecting)
            until { sync.join.value is SyncJoin.Icons }
            sync.send() // not all entered yet
            assertTrue(sync.join.value is SyncJoin.Icons)
            sync.enter()
            sync.send()
            until { sync.join.value == null }
            assertNull(sync.complaint.value)
            assertEquals("Home PC", sync.view.value?.home)
        }
    }

    @Test
    fun wrongIconsEndIt() {
        val core = SyncCore { call, _ ->
            when (call) {
                "POST /key/take" -> ApiResult(200, """{"id":"k1","enter":true}""")
                "POST /key/take/k1/answer" -> ApiResult(200, """{"error":"the icons are wrong"}""")
                else -> ApiResult(200, paired)
            }
        }
        run(core) { sync, _ ->
            sync.takeKey("Pixel")
            until { sync.join.value is SyncJoin.Icons }
            sync.enter()
            sync.send()
            until { sync.complaint.value != null }
            assertNull(sync.join.value)
            assertTrue(sync.complaint.value!!.contains("The icons are wrong."))
        }
    }

    @Test
    fun aPairingLeftMeanwhileIsToldNo() {
        val go = java.util.concurrent.CountDownLatch(1)
        val core = SyncCore { call, _ ->
            when (call) {
                "POST /pair" -> {
                    go.await()
                    ApiResult(200, """{"id":"j1","enter":true}""")
                }
                else -> ApiResult(200, """{"home":""}""")
            }
        }
        run(core) { sync, _ ->
            sync.pair("192.0.2.7", "Pixel")
            until { core.calls.isNotEmpty() }
            sync.stopJoining()
            go.countDown()
            until { core.calls.any { it.startsWith("POST /pair/j1/answer") } }
            assertTrue(core.calls.last().contains("\"match\":false"))
            assertNull(sync.join.value)
        }
    }

    @Test
    fun aRefusedSwitchGoesBack() {
        val core = SyncCore { call, _ -> if (call == "PUT ") ApiResult(400, """{"error":"cannot write"}""") else ApiResult(200, paired) }
        run(core) { sync, problems ->
            sync.refresh()
            sync.switch(false)
            assertEquals(false, sync.view.value?.on)
            until { problems.isNotEmpty() }
            assertEquals(true, sync.view.value?.on)
            assertEquals("Cannot write.", problems[0].text)
        }
    }

    @Test
    fun asksBeforeSwitchesChange() {
        var own = true
        val core = SyncCore { call, body ->
            if (call == "PUT /switches" && body.optJSONArray("agreed")?.length() == 1) own = false
            val o = JSONObject(paired).put("own_switches", own)
            if (call == "PUT /switches" && own) o.put("changes", org.json.JSONArray("""[{"name":"Work","profile":"Trip","on":true,"id":"1/2"}]"""))
            ApiResult(200, o.toString())
        }
        run(core) { sync, _ ->
            sync.refresh()
            assertEquals(true, sync.view.value?.ownSwitches)
            sync.syncSwitches(true)
            assertEquals(false, sync.view.value?.ownSwitches) // at once
            until { sync.ask.value != null }
            until { sync.view.value?.ownSwitches == true } // back
            val changes = (sync.ask.value as SyncAsk.Switches).changes
            assertTrue(changes[0].text.contains("Trip"))
            sync.syncSwitches(true, changes)
            assertNull(sync.ask.value)
            until { !own }
            assertEquals(false, sync.view.value?.ownSwitches)
        }
    }

    @Test
    fun keepsAThingHere() {
        var here = false
        val core = SyncCore { call, body ->
            when (call) {
                "GET /items" -> ApiResult(200, """{"items":[{"kind":"policy","id":"1","name":"Work","here":$here,"there":true}],"waits":[{"id":"2","name":"B","why":[{"kind":"uses","item":{"kind":"list","id":"L"},"name":"L"},{"kind":"later"}]}]}""")
                "PUT /items" -> {
                    val asks = body.optString("answer").isEmpty()
                    if (!asks) here = body.optBoolean("here")
                    ApiResult(200, JSONObject(paired).apply { if (asks) put("ask", JSONObject("""{"asks":"keep","used_by":["C"]}""")) }.toString())
                }
                else -> ApiResult(200, paired)
            }
        }
        run(core) { sync, problems ->
            sync.refreshItems()
            val all = sync.items.value!!
            assertEquals(SyncItem("list", "L", "L", here = true), all.waits[0].why[0].uses)
            assertNull(all.waits[0].why[1].uses)
            sync.keepHere(all.items[0], true)
            assertTrue(sync.items.value!!.items[0].here) // at once
            until { sync.ask.value != null }
            until { !sync.items.value!!.items[0].here } // back
            val ask = sync.ask.value as SyncAsk.Item
            assertEquals(listOf("C"), ask.usedBy)
            sync.keepHere(ask.item, true, SyncAsk.KEEP)
            until { here }
            until { sync.known?.home == "Home PC" }
            assertTrue(sync.items.value!!.items[0].here)
            assertTrue(problems.isEmpty())
        }
    }

    @Test
    fun asksOneAfterAnother() {
        val core = SyncCore { call, _ ->
            val o = JSONObject(paired).put("own_switches", true).put("own_dns", true)
            if (call == "PUT /switches") o.put("changes", org.json.JSONArray("""[{"name":"Work","on":true,"id":"0/2"}]"""))
            if (call == "PUT /dns") o.put("differs", true)
            ApiResult(200, o.toString())
        }
        run(core) { sync, _ ->
            sync.refresh()
            sync.syncSwitches(true)
            sync.syncDns(true)
            until { sync.view.value?.ownDns == true }
            // The first question stays until it is answered.
            assertTrue(sync.ask.value is SyncAsk.Switches)
            sync.dismiss(sync.ask.value!!)
            assertEquals(SyncAsk.Dns, sync.ask.value)
            sync.dismiss(SyncAsk.Dns)
            assertNull(sync.ask.value)
            // Another choice about the same thing: the older one asks no more.
            sync.syncDns(true)
            sync.syncSwitches(true)
            sync.syncDns(true, SyncAsk.HERE)
            until { sync.ask.value != null }
            assertTrue(sync.ask.value is SyncAsk.Switches)
        }
    }

    @Test
    fun savesATunnelForAll() {
        var refuses = false
        var saved = "[]"
        val core = SyncCore { call, _ ->
            if (call == "POST /tunnels/save" && !refuses) saved = """["t1"]"""
            if (call != "GET " && refuses) ApiResult(400, """{"error":"cannot write"}""")
            else ApiResult(200, JSONObject(paired).put("tunnels", JSONObject("""{"on":${saved != "[]"},"saved":$saved,"shares":{"u1":"all"}}""")).toString())
        }
        run(core) { sync, problems ->
            sync.refresh()
            assertFalse(sync.view.value!!.tunnels.on)
            sync.saveTunnels(listOf("t1"), true)
            assertTrue(sync.view.value!!.tunnels.isSaved("t1")) // at once
            until { sync.known!!.tunnels.isSaved("t1") }
            assertTrue(core.calls.any { it.startsWith("POST /tunnels/save") && it.contains("\"on\":true") })
            refuses = true
            sync.shareTunnels(false, remove = true)
            assertEquals(SyncTunnels(shares = mapOf("u1" to "all")), sync.view.value!!.tunnels)
            until { problems.isNotEmpty() }
            assertTrue(sync.view.value!!.tunnels.isSaved("t1")) // back
            sync.setShare("u2", SyncTunnels.OWN, listOf("t2"))
            assertEquals(mapOf("u1" to "all", "u2" to "own"), sync.view.value!!.tunnels.shares)
            assertTrue(sync.view.value!!.tunnels.isSaved("t2"))
            until { problems.size == 2 }
            assertFalse(sync.view.value!!.tunnels.isSaved("t2"))
        }
    }

    @Test
    fun aMissingTunnelGoesUntilTheSettingsAreRead() {
        var refuses = true
        val core = SyncCore { call, _ -> if (refuses && call == "POST /tunnels/use") ApiResult(400, """{"error":"gone"}""") else ApiResult(200, paired) }
        run(core) { sync, problems ->
            sync.refresh()
            sync.useFor("t1", "m1")
            assertTrue("m1" in sync.replaced.value)
            until { problems.isNotEmpty() }
            assertTrue(sync.replaced.value.isEmpty())
            refuses = false
            sync.useFor("t1", "m1")
            // A reading begun before the answer does not show it yet.
            val early = sync.replacedByNow()
            until { sync.replacedByNow() == setOf("m1") }
            sync.settingsRead(early)
            assertTrue("m1" in sync.replaced.value)
            sync.settingsRead(sync.replacedByNow())
            assertTrue(sync.replaced.value.isEmpty())
        }
    }

    @Test
    fun asksOnlyForTunnelsAddedToASharedList() {
        val c = Config.parse(
            """{"tunnels":[{"id":"t1","name":"One"},{"id":"t2","name":"Two"},{"id":"t3","name":"Three"}],"exits":[{"id":"e1","uid":"u1","name":"A","tunnels":["t1"]},{"id":"e2","uid":"u2","name":"B","only_here":true,"tunnels":["t1"]},
            {"id":"e3","uid":"u3","name":"C","missing":[{"kind":"tunnel","id":"m1","name":"Far"},{"kind":"tunnel","id":"own","type":"own"},{"kind":"router","id":"r"}]},
            {"id":"e4","name":"D","missing":[{"kind":"tunnel","id":"m1","name":"Far"}]}]}""",
        )
        val (a, b, far, new) = c.exits
        val t = SyncTunnels(on = true, saved = listOf("t2"), shares = mapOf("u1" to SyncTunnels.ALL, "u2" to SyncTunnels.ALL))
        val more = listOf("t1", "t2", "t3")
        assertEquals(listOf("t3"), t.toAsk(a.copy(tunnels = more), a, c.tunnels))
        // The others have t2 also while it is off here.
        assertEquals(listOf("t3"), t.copy(on = false).toAsk(a.copy(tunnels = more), a, c.tunnels))
        for (e in listOf(b, far, new)) assertEquals(emptyList<String>(), t.toAsk(e.copy(tunnels = more), e, c.tunnels))
        assertEquals(emptyList<String>(), t.toAsk(a, null, c.tunnels))
        assertEquals(listOf("m1"), c.missingTunnels.map { it.id })
    }

    @Test
    fun saysWhatIsOnlyHere() {
        val c = Config.parse(
            """{"folders":[{"name":"Office","only_here":true},{"name":"Team","parent":"Office"}],
            "policies":[{"id":1,"name":"A","only_here":true},{"id":2,"name":"B","folder":"Team"},{"id":3,"name":"C"}]}""",
        )
        assertEquals(listOf(true, true, false), c.policies.map(c::onlyHere))
    }
}
