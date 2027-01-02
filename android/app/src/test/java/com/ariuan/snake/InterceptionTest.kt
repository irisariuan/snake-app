package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class InterceptionTest {
    /** As maps and lists, to compare: Android's JSONObject has no such call. */
    private fun plain(v: Any?): Any? = when (v) {
        is JSONObject -> v.keys().asSequence().associateWith { plain(v.get(it)) }
        is JSONArray -> (0 until v.length()).map { plain(v.get(it)) }
        else -> v
    }

    @Test
    fun settingsKeepWhatTheyDoNotKnow() {
        val text = """{"mode":"isolated","mitm":{"on":true,"open_ech":true,"later":{"a":1}}}"""
        val c = Config.parse(text)
        assertTrue(c.rest.isEmpty())
        assertTrue(c.intercepts.openEch)
        val back = c.toJson().getJSONObject("mitm")
        assertEquals(plain(JSONObject(text).getJSONObject("mitm")), plain(back))
        // Empty ones stay as they came, and are not kept once the person emptied them.
        assertNotNull(Config.parse("""{"mitm":{}}""").toJson().optJSONObject("mitm"))
        assertNull(Config().intercepting(Interception()).toJson().optJSONObject("mitm"))
        assertNull(Config.parse("{}").mitm)
    }

    @Test
    fun keptBodies() {
        assertEquals(6, Interception(keepBodies = -1).keptChoices.size)
        assertEquals(5L shl 20, Interception(keepBodies = 5L shl 20).keptChoices.last().first)
        // Back to the start only: the core has to be told.
        val m = Interception(keepBodies = 0)
        assertTrue(m.toJson().has("keep_bodies"))
        assertEquals(m, Interception.from(m.toJson()))
        val on = Interception(on = true)
        assertTrue(Config(mitm = on).holds(Config(mitm = on.copy(keepBodies = 0))))
    }

    @Test
    fun acceptsIncoming() {
        assertNull(Interception().acceptIncoming)
        // Off again: the core has to be told, and answers without it.
        val m = Interception(on = true, acceptIncoming = false)
        assertTrue(m.toJson().has("accept_incoming"))
        assertEquals(m, Interception.from(m.toJson()))
        assertTrue(Config(mitm = Interception(on = true)).holds(Config(mitm = m)))
        assertFalse(Config(mitm = Interception(on = true)).holds(Config(mitm = m.copy(acceptIncoming = true))))
    }

    @Test
    fun capturesUnseen() {
        assertNull(Interception().onlyWatched)
        // On again: the core has to be told, and answers without it.
        val m = Interception(on = true, onlyWatched = false)
        assertTrue(m.toJson().has("only_watched"))
        assertEquals(m, Interception.from(m.toJson()))
        assertTrue(Config(mitm = Interception(on = true)).holds(Config(mitm = m)))
        assertFalse(Config(mitm = Interception(on = true)).holds(Config(mitm = m.copy(onlyWatched = true))))
    }

    @Test
    fun fileNames() {
        fun name(path: String, type: String, sent: Boolean = false) = Exchange.from(
            JSONObject().put("id", 1).put("path", path).put("req_headers", JSONArray().put("Content-Type: $type")).put("resp_headers", JSONArray().put("Content-Type: $type")),
        ).fileName(sent)
        assertEquals("movie.mp4", name("/a/movie.mp4?x=/y.exe", ""))
        assertEquals("list.json", name("/a/list", "application/json; charset=utf-8"))
        assertEquals("answer.png", name("/", "image/png"))
        assertEquals("request.txt", name("/up.php", "text/plain", sent = true))
    }

    @Test
    fun rulesOfAPolicy() {
        val p = Policy(id = 1, name = "P").withSites("  a.example \n\n# why\ndrop:b.example/ads\ndrop:b.example/ads\n")
        assertEquals(listOf("a.example", "# why", "drop:b.example/ads", "drop:b.example/ads"), p.mitm)
        assertTrue(p.hasSites && p.takesNothing)
        // Sent also when it is empty: without the field the core keeps the rules.
        assertEquals(0, p.withSites("").toJson().getJSONArray("mitm").length())
        // From elsewhere they wait until they are agreed to.
        val held = p.copy(mitmHeld = true)
        assertEquals(held, Policy.from(held.toJson()))
        assertTrue(held.withSites(held.mitm.joinToString("\n")).mitmHeld)
        assertTrue(held.withSites("a.example").mitmHeld)
        assertTrue(!Policy.from(held.withSites("").toJson()).mitmHeld)
        // What a yes also allows.
        val led = Config(ruleLists = listOf(RuleList("L", domains = listOf("Redirect [mode=connect]:a.example;to:b.example", "redirector.example"))))
        assertEquals(listOf("Redirect [mode=connect]:a.example;to:b.example"), led.redirects(held.copy(lists = listOf("L", "gone"))))
        assertEquals(emptyList<String>(), led.redirects(held))
        assertTrue(!Policy(id = 1, name = "P", mitm = listOf("# why"), domains = listOf("x.example")).run { hasSites || takesNothing })
        // They are this device's, also of a router's policy.
        assertTrue(p.sameOnRouter(p.withSites("")))
        assertEquals(p.mitm, Config(policies = listOf(p.withSites(""))).savingOwn(p, p.withSites(""), emptySet(), emptySet()).policies[0].mitm)
        assertEquals(RuleText.Kind.Site, RuleText.parse("app:x", RULES_INTERCEPT).single().kind)
    }

    @Test
    fun openedByItself() {
        // Sent also when it is off: without the field the core keeps it.
        assertTrue(!Config().newPolicy().toJson().getBoolean("mitm_auto"))
        val p = Config().newPolicy(intercepts = true).copy(mitmHeld = true)
        assertEquals(p, Policy.from(p.toJson()))
        assertEquals(p, p.usingMitm("gone", false))
        // They wait only where a rule leads a site.
        val led = p.copy(name = "Led", domains = listOf("redirect:a.example;to:b.example"))
        assertEquals(listOf("Led"), Config(policies = listOf(p, led)).waitingForYes.map { it.name })
        // It is this device's, also of a router's policy.
        val was = p.copy(mitmAuto = false, mitmHeld = false)
        assertTrue(p.sameOnRouter(was))
        assertEquals(p, Config(policies = listOf(was)).savingOwn(p, was, emptySet(), emptySet()).policies[0])
        val sites = NeededSite.parse("""[{"rule":"r","site":"a","state":"auto"},{"rule":"r","site":"b","state":"needed"},{"rule":"x","site":"a","state":"auto"},{"rule":"r","site":"","state":"later"}]""")
        assertEquals(listOf("b", "r", "a"), sites.map { it.title })
        assertEquals("later", sites[1].detail)
        assertEquals(emptyList<NeededSite>(), NeededSite.parse("[]"))
    }

    @Test
    fun ruleTakesItsPlace() {
        val a = ContentRule(pattern = "a")
        val b = ContentRule(pattern = "b")
        val p = Policy(id = 1, name = "P", content = listOf(a, b), mitmHeld = true)
        assertEquals(listOf(a.copy(disabled = true), b), p.withContent(a.copy(disabled = true), 0).content)
        assertEquals(listOf(a, b, a), p.withContent(a, null).content)
        // Sent also when there are none: without the field the core keeps them.
        assertEquals(0, Policy(id = 1, name = "P").toJson().getJSONArray("content").length())
        // They wait together with the lines, and are this device's, also of a router's policy.
        assertEquals(p, Policy.from(p.toJson()))
        val was = p.copy(content = emptyList())
        assertTrue(p.sameOnRouter(was))
        assertEquals(p.content, Config(policies = listOf(was)).savingOwn(p, was, emptySet(), emptySet()).policies[0].content)
    }

    @Test
    fun ruleIsTidied() {
        val r = ContentRule(name = " x ", direction = CONTENT_UPLOAD, where = CONTENT_URL, pattern = " p ", replace = "left")
        assertEquals(CONTENT_BODY, r.towards(CONTENT_DOWNLOAD).where)
        val t = r.tidied(" a.example/shop \n\n", "app:id:com.example.a\n# why\napp[tag=x]:id:b\napp:id:com.example.a")
        assertEquals(ContentRule(name = "x", direction = CONTENT_UPLOAD, where = CONTENT_URL, pattern = " p ", sites = listOf("a.example/shop"), apps = listOf("id:com.example.a", "[tag=x]:id:b")), t)
        assertEquals("app:id:com.example.a\napp[tag=x]:id:b", t.appsText)
        assertNotNull(ContentRule.appsProblem("app:id:a\n!app:id:b"))
        assertNull(ContentRule.appsProblem("app:id:a"))
    }

    @Test
    fun liveTrafficAdds() {
        fun e(id: Long, status: Int = 0) = Exchange(id, status = status)
        var l = LiveTraffic().adding(LiveTraffic(listOf(e(1), e(2)), 2, content = true), 0)
        // The first one got its answer.
        l = l.adding(LiveTraffic(listOf(e(1, 200), e(3)), 4, content = true), 2)
        assertEquals(listOf(1L, 2L, 3L), l.events.map { it.id })
        assertEquals(200, l.events[0].status)
        assertTrue(l.content)
        // An answer to an older question.
        assertEquals(l, l.adding(LiveTraffic(listOf(e(9)), 9), 2))
        // The core started again.
        assertEquals(listOf(1L), l.adding(LiveTraffic(listOf(e(1)), 1, content = true), 4).events.map { it.id })
        // Switched off they stay.
        val off = LiveTraffic(listOf(e(3), e(4)), 4, true).switched(false)
        assertEquals(listOf(3L, 4L), off.events.map { it.id })
        assertFalse(off.content)
        val many = LiveTraffic().adding(LiveTraffic((1L..300).map { e(it) }, 300, content = true), 0)
        assertEquals(listOf(200L, 101L), listOf(many.events.size.toLong(), many.events[0].id))
        // A WebSocket that goes on stays, but the list is not only for those.
        val one = LiveTraffic().adding(LiveTraffic((1L..300).map { e(it).copy(webSocket = it == 1L) }, 300, content = true), 0)
        assertEquals(listOf(200L, 1L, 102L), listOf(one.events.size.toLong(), one.events[0].id, one.events[1].id))
        val sockets = LiveTraffic().adding(LiveTraffic((1L..300).map { e(it).copy(webSocket = it in 1L..75L, stream = it in 76L..150L) }, 300, content = true), 0)
        assertEquals(listOf(200, 100), listOf(sockets.events.size, sockets.events.count { it.staysOpen }))
    }

    @Test
    fun streams() {
        val e = Exchange.parse("""{"id":1,"status":200,"received":73,"stream":true}""")
        assertEquals("200 \u00b7 Streaming", e.progress)
        assertEquals("200 \u00b7 Streaming \u00b7 " + bytesText(73), e.detail(""))
        assertEquals("200 \u00b7 Streamed \u00b7 " + bytesText(73), e.copy(done = true).detail(""))
        assertEquals("200", e.copy(done = true).progress)
        assertTrue("Stream" !in e.copy(heldAnswer = "waiting").detail("") && "Stream" !in e.copy(heldAnswer = "stopped", done = true).detail(""))
    }

    @Test
    fun readsMessages() {
        val e = Exchange.parse(
            """{"id":1,"status":101,"websocket":true,"msgs_sent":1,"msgs_received":2,"messages":[{"n":7,"sent":true,"kind":"text","size":17,"text":"a\u202eb","blocked":true},
            {"n":8,"kind":"binary","size":3},{"n":9,"kind":"close","size":5,"code":1000,"text":"bye"}]}""",
        )
        assertEquals("Connected \u00b7 3 messages", e.detail(""))
        assertEquals(listOf("a\\u{202e}b", "Binary data", "Closed the connection \u00b7 1000 \u00b7 bye"), e.messages.map { it.line })
        assertEquals(listOf(true, true, false), e.messages.map { it.opens })
        assertTrue(e.messages[0].sent && e.messages[0].detail.endsWith("\u00b7 Blocked"))
        assertEquals("101", e.copy(done = true).outcome)
        assertEquals("JSON", SocketMessage.whole("""{"message":{},"parsed":{"kind":"text","format":"JSON","blocks":[],"raw":["{}"]}}""")?.format)
        assertNull(SocketMessage.whole("""{"message":{}}"""))
    }

    @Test
    fun pausedAnswers() {
        val on = LiveTraffic.parse("""{"events":[{"id":1,"host":"a.example","status":200,"held":"sent","held_answer":"waiting"}],"seq":2,"content":true,"hold":["a.example"],"hold_what":"both"}""")
        assertTrue(on.events[0].isWaiting && on.events[0].answerWaits)
        assertEquals("Paused", on.events[0].outcome)
        assertEquals("1 answer waits for you.", on.waitingText)
        assertEquals("2 requests and answers wait for you.", on.copy(events = on.events + Exchange(2, held = "waiting")).waitingText)
        assertEquals("Requests to a.example and their answers are paused.", on.copy(events = emptyList()).waitingText)
        // Only what waits changed.
        assertEquals("answers", on.adding(on.copy(events = emptyList(), holdWhat = "answers"), 2).holdWhat)
        assertEquals("", on.switched(false).holdWhat)
        assertEquals("Stopped", Exchange(1, heldAnswer = "stopped", blocked = "download", done = true).outcome)
        assertTrue(Exchange(1, heldAnswer = "changed", edited = true).detail("").endsWith("changed by you"))
        val a = AnswerDraft.parse("""{"status":404,"headers":["A: 1"],"body":"x","body_state":"fixed"}""")
        assertTrue(a.isBodyFixed)
        assertEquals(a, AnswerDraft.parse(a.toJson().toString()))
    }

    @Test
    fun protobufDrafts() {
        val note = "This is Protobuf, written with the numbers of its fields. Snake turns it back into bytes."
        val d = RequestDraft.parse("""{"method":"POST","url":"u","headers":[],"body":"1: 5\n","body_format":"protobuf","from":7}""")
        assertEquals(note, d.bodyNote)
        assertEquals("protobuf", d.withHeaders("A: 1").copy(body = "1: 6").toJson().getString("body_format"))
        assertEquals(d, RequestDraft.parse(d.toJson().toString()))
        val a = AnswerDraft.parse("""{"status":200,"headers":[],"body":"1: 5\n","body_format":"protobuf"}""")
        assertEquals(note, a.bodyNote)
        assertEquals(a, AnswerDraft.parse(a.toJson().toString()))
        // Of an older core, and of a newer one.
        val plain = RequestDraft.parse("""{"method":"GET","url":"u","headers":[],"body":"","from":7}""")
        assertNull(plain.bodyNote)
        assertTrue(!plain.toJson().has("body_format"))
        val plainAnswer = AnswerDraft.parse("""{"status":200,"headers":[],"body":""}""")
        assertNull(plainAnswer.bodyNote)
        assertTrue(!plainAnswer.toJson().has("body_format"))
        val new = AnswerDraft.parse("""{"status":200,"headers":[],"body":"","body_format":"new"}""")
        assertNull(new.bodyNote)
        assertEquals("new", new.toJson().getString("body_format"))
        val fixed = AnswerDraft(bodyState = "fixed").bodyNote
        assertTrue(fixed != null && fixed != note)
    }

    @Test
    fun pausedRequests() {
        val on = LiveTraffic.parse("""{"events":[{"id":1,"host":"a.example","held":"waiting"}],"seq":2,"content":true,"hold":["a.example"]}""")
        assertTrue(on.events[0].isWaiting)
        assertEquals("Paused", on.events[0].outcome)
        // Only the sites changed.
        assertEquals(emptyList<String>(), on.adding(on.copy(events = emptyList(), hold = emptyList()), 2).hold)
        assertTrue(on.switched(false).hold.isEmpty())
        assertEquals("Stopped", Exchange(1, held = "stopped", blocked = "upload", done = true).outcome)
        assertEquals("200 \u00b7 0 B \u00b7 sent by you", Exchange(1, status = 200, done = true, again = true).detail(""))
        assertEquals(listOf("a.example", "*.b.example"), LiveTraffic.sites(" a.example, *.b.example\n"))
        val d = RequestDraft.parse("""{"method":"PUT","url":"https://a.example/","headers":["A: 1","B: 2"],"body":"x","body_state":"cut","from":7}""")
        assertEquals("A: 1\nB: 2", d.headerText)
        assertEquals(d, RequestDraft.parse(d.toJson().toString()))
        assertEquals(listOf("C: 3"), d.withHeaders("C: 3\n\n").headers)
        assertNotNull(d.bodyNote)
        assertTrue(d.copy(bodyState = "fixed").isBodyFixed)
    }

    /** Requests are rows of the Activity list, by time; one from before every connection comes last. */
    @Test
    fun requestsInActivity() {
        val records = Record.parseList("""[{"time":"2026-12-24T10:00:05Z","dst":"b:443"},{"time":"2026-12-24T10:00:01Z","dst":"a:443","conn":7}]""")
        val rows = Record.rowKeys(records).zip(records) { key, r -> ActivityItem.Connection(key, r) }
        val requests = LiveTraffic.parse("""{"events":[{"id":1,"time":"2026-12-24T10:00:00Z"},{"id":2,"time":"2026-12-24T10:00:01.5Z","conn":7},{"id":3,"time":"2026-12-24T12:00:09+02:00"}],"seq":3}""").events
        assertEquals(listOf("request|3", rows[0].key, "request|2", rows[1].key, "request|1"), ActivityItem.list(rows, requests).map { it.key })
        assertEquals(records[1].conn, requests[1].conn)
    }

    @Test
    fun readsTheCore() {
        val s = InterceptionStatus.parse("""{"on":true,"ca":{"subject":"Snake CA","fingerprint":"AB","not_after":"2036-11-28T10:00:00Z"},"intercepted":1,"hidden":0,
            "list":[{"app":{"id":"com.example.a"},"name":"a.example","until":"2026-12-24T10:00:00Z","reason":"why"}]}""")
        assertEquals(InterceptionStatus.LeftAlone("com.example.a", "a.example", "why", false), s.list[0])
        assertNotNull(s.ca?.notAfter)
        assertTrue(InterceptionStatus.parse("""{"on":false,"list":null}""").list.isEmpty())
        val e = Exchange.parse("""{"id":3,"time":"2026-12-24T10:00:00.5+01:00","app":{"id":"x"},"host":"a.example","method":"GET","path":"/","status":200,"received":2048,"done":true,"edited":true,"matches":[{"rule":"r","action":"replace","count":2}]}""")
        assertEquals("200 \u00b7 X \u00b7 2 KB \u00b7 changed by a rule", e.detail("X"))
        assertEquals("https://a.example/", e.address)
        assertEquals("http://a.example/", Exchange.parse("""{"id":3,"scheme":"http","host":"a.example","path":"/"}""").address)
        assertEquals("Blocked", e.copy(blocked = "upload").outcome)
        assertEquals("abc", String(Authority.parse("""{"info":{"subject":"s"},"der":"YWJj"}""").der))
        assertTrue(Record.parseList("""[{"intercepted":true}]""")[0].intercepted)
    }

    @Test
    fun readsWhatToDraw() {
        assertNull(Exchange.parse("""{"id":1,"resp_body":"x"}""").parsed)
        val p = Exchange.parse(
            """{"id":1,"parsed":{"query":[{"name":"q"}],"req_headers":[{"name":"Cookie","value":"a=1; b=2","parts":[{"name":"a","value":"1"},{"name":"b","value":"2"}]}],
            "req_body":{"kind":"form","fields":[{"name":"n","value":"v"}],"raw":["n=v"],"cut":true},
            "resp_body":{"kind":"text","format":"JSON","blocks":[[{"kind":"string","text":"\"x\"\n"}],[{"text":","}]],"raw":["\"x\","]}}}""",
        ).parsed!!
        assertEquals(listOf("q" to ""), p.query.map { it.name to it.value })
        assertEquals(listOf("a" to "1", "b" to "2"), p.requestHeaders[0].parts.map { it.name to it.value })
        val form = p.requestBody!!
        assertTrue(form.cut && form.kind == ParsedExchange.FORM && form.fields[0].value == "v")
        val b = p.answerBody!!
        assertEquals(listOf("string" to "\"x\"\n", "" to ","), b.blocks.flatten().map { it.kind to it.text })
        assertTrue(!b.cut && b.data.isEmpty() && b.raw.size == 1 && p.answerHeaders.isEmpty())
        val picture = Exchange.parse("""{"id":1,"parsed":{"resp_body":{"kind":"image","format":"PNG","data":"YWJj"}}}""").parsed!!.answerBody!!
        assertEquals("abc", String(picture.data))
    }

    @Test
    fun parsedOrRawOnlyForWhatWasKept() {
        fun raw(rest: String) = Exchange.parse("""{"id":1,"done":true,$rest}""").hasRaw
        assertFalse(raw(""""parsed":{"query":[{"name":"q","value":"1"}]}"""))
        assertFalse(raw(""""parsed":{"resp_body":{"kind":"left_out"}}"""))
        assertFalse(raw(""""resp_headers":["a: b"]"""))
        assertTrue(raw(""""resp_headers":["a: b"],"parsed":{"resp_body":{"kind":"left_out"}}"""))
        assertTrue(raw(""""parsed":{"resp_body":{"kind":"text","raw":["x"]}}"""))
        assertTrue(raw(""""messages":[{"n":1,"kind":"text","size":5}],"parsed":{}"""))
    }

    @Test
    fun linesOfFakes() {
        val text = "a.example\n fake:b.example;body:x \nFAKE[status=404]:c.example\n!fake.example\nfake.example\n\n"
        val all = fakeLines(text)
        assertEquals(listOf(FakeEntry(1, "fake:b.example;body:x"), FakeEntry(2, "FAKE[status=404]:c.example")), all)
        assertEquals("new", puttingFake("new", all[1], text).split("\n")[2])
        // The lines moved while the form was open, or the line is gone.
        assertEquals("new\nz.example", puttingFake("new", all[1], "FAKE[status=404]:c.example\nz.example"))
        assertEquals("z.example\nnew", puttingFake("new", all[0], "z.example\n\n"))
        assertEquals("new", puttingFake("new", null, ""))
    }

    @Test
    fun formOfAFake() {
        val fake = FakeResponse.from(
            JSONObject("""{"site":"a.example/x","methods":["GET"],"params":["id=1","x"],"req_headers":["X-A: 1"],"text":"t","part":"url","status":302,"headers":[{"name":"Location","value":"https://b.example/"}],"body":"a\nb","vars":true,"delay_ms":1500,"apps":["com.example.app"],"comment":"why"}"""),
        )
        val form = FakeForm.of(fake)
        assertTrue(form.delay == "1.5" && form.headers == "Location: https://b.example/" && form.apps == "app:com.example.app")
        assertEquals(fake to null, form.read())
        assertEquals(fake, FakeResponse.from(fake.toJson()))
        val read = form.copy(fake = fake.copy(text = ""), params = " q=a b \n\n", methods = "get,  post", delay = "0,25").read().first!!
        assertEquals(listOf("GET", "POST"), read.methods)
        assertEquals(listOf("q=a b"), read.params)
        assertTrue(read.delayMs == 250L && !read.toJson().has("part"))
        for (bad in listOf("", "0", "x")) assertNotNull(form.copy(status = bad).read().second)
        for (bad in listOf("61", "-1", "x", "NaN")) assertNotNull(form.copy(delay = bad).read().second)
        assertNotNull(form.copy(headers = "no colon").read().second)
    }

    @Test
    fun rulesThatWaitForAYes() {
        val p = Policy(id = 1, name = "Sites", mitm = listOf("a.example"), mitmHeld = true)
        val c = Config(policies = listOf(p, Policy(id = 2, name = "Rules", content = listOf(ContentRule(pattern = "x")), mitmHeld = true), p.copy(name = "Only a note", mitm = listOf("# why")), p.copy(name = "Used", mitmHeld = false)))
        assertEquals(listOf("Sites", "Rules"), c.waitingForYes.map { it.name })
    }

    /** The names are the core's (sitelist.Make, tryrule). */
    @Test
    fun aRuleFromARequest() {
        val f = RuleForm(kind = RuleForm.CHANGE, what = RuleForm.FIELD, direction = CONTENT_UPLOAD, method = "GET")
        val said = f.toJson()
        assertEquals(listOf("change", "field", "upload", "GET"), listOf("do", "what", "in", "method").map(said::getString))
        assertTrue(f.isIncomplete && !f.copy(find = "a").isIncomplete && f.copy(what = RuleForm.HEADER, find = "a").isIncomplete && !RuleForm().isIncomplete)
        val made = MadeRule.parse("""{"line":"drop:a.example","wider":true,"fake":{"site":"a.example","status":404}}""")
        assertTrue(made.line == "drop:a.example" && made.wider && made.fake?.status == 404)

        val c = Config(policies = listOf(Policy(id = 1, name = "A", mitm = listOf("a.example"), mitmHeld = true), Policy(id = 2, name = "B")))
        val new = c.addingRule("drop:b.example", 1)!!
        assertTrue(new.policies[0].mitm == listOf("a.example", "drop:b.example") && new.policies[0].mitmHeld && new.policies[1] == c.policies[1])
        assertEquals(null, c.addingRule("x", 3))
        // The first fake: line that fits answers.
        assertEquals(listOf("fake:b.example", "a.example"), addingRule("fake:b.example", listOf("a.example")))
    }

    @Test
    fun whatRulesWouldHaveDone() {
        val t = RuleTrial.parse(
            """{"opened":true,"no_answer":true,"lines":[{"state":"opens"},{"state":"matched","count":2},{"state":"other"},{"state":"wrong","error":"no"},{"state":"untried"}],
              "changes":[{"of":"request","part":"headers","cut":true,"lines":[{"kind":"old","pieces":[{"text":"a"},{"text":"b","changed":true}]},{"kind":"skip","n":3}]}]}""",
        )
        assertEquals("This would change:", t.outcome)
        assertEquals("Matches 2 times", t.lines[1].words)
        assertTrue(t.lines[0].counts && !t.lines[2].counts && t.lines[3].isWrong && t.notes.size == 2)
        val change = t.changes.single()
        assertTrue(change.title == "Request headers" && change.cut && change.lines[1].n == 3)
        assertEquals(listOf(false, true), change.lines[0].pieces.map { it.changed })
        assertEquals("The answer would be blocked.", RuleTrial(opened = true, blocked = "download").outcome)
        assertEquals("Snake would not open this site: no rule here lists it.", RuleTrial().outcome)
    }
}
