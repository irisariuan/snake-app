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
}
