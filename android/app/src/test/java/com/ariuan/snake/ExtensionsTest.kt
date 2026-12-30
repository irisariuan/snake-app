package com.ariuan.snake

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ExtensionsTest {
    private fun rule(domains: List<String> = emptyList(), mitm: List<String> = emptyList()) =
        Config(extensions = listOf(ExtensionCode("Work", "x")), policies = listOf(Policy(id = 1, name = "P", domains = domains, mitm = mitm)))

    @Test
    fun `finds the policies that ask`() {
        for (d in listOf("extension:work", "extension[onfail=block]:Work;is:late", "if:extension:WORK", "extension: work", "extension : work", "extension [onfail=block] : work")) {
            assertEquals(d, 1, rule(domains = listOf(d)).policiesAsking("Work").size)
        }
        for (d in listOf("extension:work2", "extension:my-work", "work", "noextension:work", "extension:workй")) {
            assertEquals(d, 0, rule(domains = listOf(d)).policiesAsking("Work").size)
        }
        assertEquals(1, rule(mitm = listOf("extension:example.com;run:\"work\"")).policiesAsking("Work").size)
        assertEquals(0, rule(mitm = listOf("extension:example.com;run:work-2")).policiesAsking("Work").size)
    }

    @Test
    fun `checks what is saved`() {
        val c = rule(domains = listOf("extension:work"))
        fun refused(x: ExtensionCode, old: String?) = (c.withExtension(x, old) as? ExtensionSave.Refused)?.why
        for (bad in listOf("", "-a", "a b", "a:b", "a".repeat(65))) assertNotNull(bad, refused(ExtensionCode(bad, "x"), null))
        assertNotNull(refused(ExtensionCode("WORK", "y"), null))
        assertTrue(refused(ExtensionCode("other", "x"), "Work")!!.contains("P"))
        assertNotNull(refused(ExtensionCode("a", "é".repeat(ExtensionCode.MOST / 2 + 1)), null))
        val sized = (c.withExtension(ExtensionCode(" work ", "x"), "Work") as ExtensionSave.Changed).config
        assertEquals(listOf(ExtensionCode("work", "x")), sized.extensions)
        val new = (c.withExtension(ExtensionCode("cafe\u0301", "x"), null) as ExtensionSave.Changed).config
        assertEquals("caf\u00e9", new.extensions[1].name)
        // As in the core: more numbers than 0 to 9, and an ı is no i.
        for (good in listOf("work²", "partⅣ")) assertNull(good, ExtensionCode.nameProblem(good))
        assertNotNull(ExtensionCode.nameProblem("a\uDB40\uDC2D"))
        assertNull(new.copy(extensions = listOf(ExtensionCode("s\u0131ra", "x"))).extension("sira"))
        assertEquals(listOf("Work"), new.withoutExtension("CAF\u00c9").extensions.map { it.name })
    }

    @Test
    fun `always sends the code and keeps what it does not know`() {
        // Without the field the core keeps what it has.
        assertEquals(0, Config().toJson().getJSONArray("extensions").length())
        val c = Config.parse("""{"extensions":[{"name":"a","code":"x","later":1}]}""")
        val sent = Config.parse(c.toJson().toString())
        assertEquals("x", sent.extension("A")?.code)
        assertEquals(1, c.toJson().getJSONArray("extensions").getJSONObject(0).getInt("later"))
    }

    @Test
    fun `makes a name of a file`() {
        assertEquals("work-hours", ExtensionCode.nameOf("work hours.js"))
        assertEquals("js", ExtensionCode.nameOf(".js"))
        assertEquals("ключ-1", ExtensionCode.nameOf("ключ 1.js"))
        assertEquals("a", ExtensionCode.nameOf("_a.js"))
        assertEquals("", ExtensionCode.nameOf(""))
        assertEquals(63, ExtensionCode.nameOf("名".repeat(30) + ".js").toByteArray().size)
        assertEquals("caf\u00e9", ExtensionCode.nameOf("cafe\u0301.js"))
    }

    @Test
    fun `finds a line and draws long ones in pieces`() {
        assertEquals(2..3, lineRange("a\nbc\n\nd", 2))
        assertNull(lineRange("a\nbc\n\nd", 3))
        assertEquals(6..6, lineRange("a\nbc\n\nd", 4))
        assertNull(lineRange("a\nbc\n\nd", 5))
        val long = "\uD83D\uDE00".repeat(1100)
        val got = ShownLine.pieces(listOf(ShownLine(number = 1), ShownLine("+", 2, "a$long")))
        assertEquals("a$long", got.joinToString("") { it.text })
        assertEquals(listOf(1, 2, 0, 0), got.map { it.number })
        assertTrue(got.drop(1).all { it.kind == "+" && !it.text.last().isHighSurrogate() })
    }

    @Test
    fun `reads what the code answered`() {
        fun t(s: String) = ExtensionTrial.parse(s)
        assertEquals(listOf("request"), t("""{"info":{"functions":["request"]}}""").functions)
        val bad = t("""{"error":{"kind":"syntax","message":"unexpected token","line":3,"column":1}}""")
        assertTrue(bad.functions == null && bad.errorLine == 3 && "3" in bad.error!!)
        assertTrue("yes" in t("""{"verdict":{"yes":true}}""").outcome!!)
        assertTrue("late" in t("""{"verdict":{"word":"late"}}""").outcome!!)
        assertTrue("nothing" in t("""{"change":{},"lines":[{"number":1,"text":"GET /"}]}""").outcome!!)
        assertTrue("changes this" in t("""{"change":{},"lines":[{"kind":"-","text":"a: b"}]}""").outcome!!)
        assertTrue(t("""{"change":{"reply":true}}""").reply)
        assertNotNull(t("""{"change":{},"body_state":"cut"}""").bodyNote)
        val q = ExtensionTrial.question("x", Record.parseList("""[{"time":"2026-12-12T09:40:07Z","network":"udp","app":{"id":"a.b"},"dst":"1.1.1.1:53","name":"c.d","lookup":true}]""")[0]).getJSONObject("record")
        assertEquals("a.b", q.getJSONObject("app").getString("id"))
        assertTrue(q.getBoolean("lookup") && q.getString("name") == "c.d")
    }

    @Test
    fun `allows at once and goes back when refused`() = runBlocking {
        val answer = CompletableDeferred<String>()
        val off = """[{"name":"a","allowed":false,"code":"x","before":"w"}]"""
        var late: CompletableDeferred<String>? = null
        val asked = java.util.concurrent.atomic.AtomicInteger()
        val work = ExtensionWork { method, _, body ->
            if (method == "GET") asked.incrementAndGet()
            if (method == "GET") late?.await() ?: off else {
                assertEquals("x", body?.getString("code"))
                answer.await()
            }
        }
        work.read()
        assertTrue(work.list.value[0].changed)
        // A reading from before the change may not undo what is shown.
        late = CompletableDeferred()
        val reading = async { work.read() }
        while (asked.get() < 2) yield()
        val change = async { work.allow("A", "x") }
        while (!work.list.value[0].allowed) yield()
        assertTrue(work.list.value[0].allowed)
        late.complete(off)
        reading.await()
        assertTrue(work.list.value[0].allowed)
        answer.completeExceptionally(Exception("the code of the extension changed meanwhile: look at it again"))
        assertNotNull(change.await())
        assertFalse(work.list.value[0].allowed)
    }

    @Test
    fun `says when one is paused`() {
        val s = Status.parse(JSONObject().put("version", "1").put("extensions", JSONArray().put(JSONObject().put("name", "a").put("allowed", true).put("paused", "2026-12-24T10:00:00Z"))).toString())
        assertTrue(s.extensionPaused && "extension" in s.summary(routing = true).text)
    }

    @Test
    fun `switches what it asks for and empties storages`() = runBlocking {
        val calls = ArrayList<String>()
        val open = """[{"name":"a","allowed":true,"code":"x","closed":true,"wishes":[{"door":"storage","kind":"storage","text":"t"},{"door":"network b.c","kind":"network","text":"u"},{"door":"network !d.b.c","kind":"except","text":"v"}]}]"""
        val work = ExtensionWork { method, path, body ->
            calls += "$method $path ${body ?: ""}"
            when {
                path.contains("/storage") -> """[{"area":"own","size":1025,"count":2,"values":[{"name":"n","value":"v","cut":true}],"holds":["h"]},{"area":"shared ads","name":"ads","size":0,"count":0,"values":[]}]"""
                method == "POST" -> throw Exception("no")
                else -> open
            }
        }
        work.read()
        val info = work.list.value[0]
        assertTrue(info.closed && info.hasSwitches && info.hasStorage && info.wishes.count { it.hasSwitch } == 2)
        val change = async { work.allow("a", "x", ExtensionGrant(listOf("storage"), listOf(ExtensionMark("sites", "a")))) }
        assertEquals("No.", change.await())
        assertEquals(listOf(info), work.list.value)
        val sent = JSONObject(calls.last().substringAfter("/allow "))
        assertEquals(listOf("storage"), sent.strings("open"))
        assertEquals("sites", sent.objects("told")[0].getString("what"))

        val all = work.storage("a")
        assertEquals(listOf("Its own storage", "Shared storage \u201cads\u201d"), all.map { it.title })
        assertEquals(listOf("2 values \u00b7 2 KB", "Nothing in it"), all.map { it.detail })
        assertTrue(all[0].values[0].cut && all[0].holds == listOf("h") && all[0].emptied().values.isEmpty())
        work.empty("a", "shared ads")
        assertEquals("DELETE /a/storage?area=shared%20ads", calls.last().trim())
    }

    @Test
    fun `only watches`() = runBlocking {
        var sent: JSONObject? = null
        val answer = CompletableDeferred<String>()
        val work = ExtensionWork { method, path, body ->
            when {
                path.endsWith("/log") -> """[{"time":"2026-12-24T10:00:00Z","text":"would block a.example","would":true},{"text":"mine"}]"""
                method == "POST" -> { sent = body; answer.await() }
                else -> """[{"name":"a","allowed":true,"code":"x"}]"""
            }
        }
        work.read()
        assertFalse(work.list.value[0].watch)
        val change = async { work.allow("a", "x", ExtensionGrant(watch = true)) }
        while (!work.list.value[0].watch) yield()
        assertTrue(sent!!.getBoolean("watch"))
        answer.complete("""[{"name":"a","allowed":true,"code":"x","watch":true}]""")
        assertEquals(null, change.await())
        assertTrue(work.list.value[0].watch && work.list.value[0].allowed)
        assertEquals(listOf(true, false), work.log("a").map { it.would })
        assertTrue(ShownCode.parse("""{"code":"x","lines":[],"watch":true}""").watch)
    }

    @Test
    fun `says what could go out`() {
        fun code(wish: String, pages: Boolean) =
            ShownCode.parse("""{"code":"x","lines":[],"wishes":[{"door":"d","kind":"$wish","text":"t"}],"knows":[{"what":"contents","from":"b"}],"say":["s"],"pages":$pages}""")
        assertTrue(code("network", false).warning.endsWith("the sites named above:"))
        assertTrue(code("network", true).warning.contains("or to those whose pages"))
        assertTrue(code("from", true).warning.contains("whose pages it changes"))
        assertEquals(ExtensionMark("contents", "b"), code("from", true).knows[0])
        assertFalse(ShownCode.parse("""{"code":"x","lines":null}""").hasSwitches)
    }
}
