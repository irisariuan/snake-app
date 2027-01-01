package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant

/** The demo's settings of HTTPS interception and its /v1/mitm. */
class DemoInterception {
    @Volatile private var asked = false
    @Volatile private var made = 0
    @Volatile private var content = false
    @Volatile private var cleared = false
    @Volatile private var hold = JSONArray()
    @Volatile private var holdWhat = LiveTraffic.REQUESTS
    @Volatile private var held = "" // the sample request that waits
    @Volatile private var heldAnswer = "" // and the answer
    @Volatile private var again = false
    @Volatile private var changes = 0

    private val ca get() = JSONObject().put("subject", "Snake CA 3F2A").put("fingerprint", (if (made % 2 == 0) "3F:2A" else "9C:41") + ":7B:10:55:E8:0D:C4").put("not_after", "2036-11-28T10:00:00Z")

    /** Only for plain names. */
    fun needs(p: Policy, c: Config): ApiResult = ApiResult(
        200,
        JSONArray(
            c.redirects(p).map { rule ->
                val site = rule.substringAfter(':').substringBefore(';')
                val state = when {
                    "!$site" in p.mitm -> "left_out"
                    site !in p.mitm && !p.mitmAuto -> "needed"
                    p.mitmHeld -> "held"
                    !c.intercepts.on -> "off"
                    else -> if (site in p.mitm) "listed" else "auto"
                }
                JSONObject().put("rule", rule).put("site", site).put("state", state)
            },
        ).toString(),
    )

    fun call(method: String, path: String, body: JSONObject, settings: Interception): ApiResult {
        val what = path.substringBefore('?')
        val out = when {
            what == "" || what == "/passed" -> {
                if (method == "DELETE") asked = true
                val bank = JSONObject().put("app", JSONObject().put("id", "com.example.bank")).put("name", "api.example.com")
                    .put("reason", "the app does not accept Snake's certificate").put("blocked", settings.blockRefused)
                JSONObject().put("on", settings.on).put("ca", ca).put("list", JSONArray(if (asked) emptyList() else listOf(bank)))
            }
            what == "/lists/read" -> DemoLists.mitm(body)
            what == "/ca" -> {
                if (method == "POST") made++
                JSONObject().put("info", ca).put("der", "c2FtcGxl")
            }
            what == "/live" -> {
                if (method == "PUT") content = body.optBoolean("content")
                if (method == "DELETE") cleared = true
                if (!content) hold = JSONArray()
                live(path)
            }
            what == "/hold" -> {
                hold = body.optJSONArray("sites") ?: JSONArray()
                holdWhat = body.optString("what")
                fun now(was: String, waits: Boolean) = if (waits && hold.length() > 0) "waiting" else if (was == "waiting") "sent" else was
                held = now(held, holdWhat != LiveTraffic.ANSWERS)
                heldAnswer = now(heldAnswer, holdWhat != LiveTraffic.REQUESTS)
                changes++
                live(path)
            }
            what.endsWith("/go") -> {
                if (held != "waiting") return ApiResult(409, JSONObject().put("error", "this request is no longer waiting").toString())
                held = if (body.optBoolean("stop")) "stopped" else if (body.has("draft")) "changed" else "sent"
                changes++
                live(path)
            }
            what == "/live/7/answer" -> {
                if (heldAnswer != "waiting") return ApiResult(400, JSONObject().put("error", "this answer is no longer waiting").toString())
                if (method == "GET") {
                    JSONObject("""{"status":200,"headers":["content-type: application/json","x-cache: HIT"],"body":"{\"item\":7,\"price\":20}"}""")
                } else {
                    heldAnswer = if (body.optBoolean("stop")) "stopped" else if (body.has("answer")) "changed" else "sent"
                    changes++
                    live(path)
                }
            }
            what == "/send" -> {
                again = true
                changes++
                JSONObject().put("id", 6)
            }
            what == "/har" -> JSONObject("""{"log":{"version":"1.2","creator":{"name":"Snake","version":"demo"},"entries":[]}}""")
            what.endsWith("/curl") -> JSONObject().put("text", "curl --globoff --url 'https://news.example/api/front?page=1&lang=en' \\\n  -H 'accept: application/json'")
            what.endsWith("/request") -> if (what == "/live/5/request") JSONObject("""{"method":"POST","url":"https://example.com/cart","headers":["content-type: application/json","cookie: session=7f3a"],"body":"{\"item\":7,\"count\":1}","from":5}""")
            else JSONObject("""{"method":"GET","url":"https://news.example/api/front?page=1&lang=en","headers":["accept: application/json","cookie: session=7f3a; theme=dark"],"from":1}""")
            "/messages/" in what -> JSONObject(MESSAGES[(what.substringAfterLast('/').toIntOrNull() ?: 1).coerceIn(1, 4) - 1])
            what.endsWith("/body") -> JSONObject().put("data", "c2FtcGxl").put("size", 6)
            what == "/fake" -> fake(body)
            what == "/rule" -> rule(body.optLong("id"), body.getJSONObject("make"))
            what == "/try" -> trial(body.optLong("id"), body.getJSONArray("lines"), body.optJSONArray("content") ?: JSONArray())
            else -> exchange(what.substringAfterLast('/').toIntOrNull() ?: 1, content)
        }
        return ApiResult(200, out.toString())
    }

    /** The requests are there without the switch too. */
    private fun live(path: String): JSONObject {
        val seq = 5 + changes
        val ids = listOfNotNull(1, 2, 3, 4, 5.takeIf { held.isNotEmpty() }, 6.takeIf { again }, 7.takeIf { heldAnswer.isNotEmpty() }, 8)
        val events = if (cleared || path.endsWith("after=$seq")) emptyList() else ids.map { exchange(it, false) }
        return JSONObject().put("events", JSONArray(events)).put("seq", seq).put("content", content).put("stay", true).put("hold", hold).put("hold_what", holdWhat)
    }

    // Only the site, status and body. The marks of JSON are among those that values of lines have.
    private fun fake(body: JSONObject): JSONObject {
        val said = JSONObject()
        body.optJSONObject("fake")?.let(FakeResponse::from)?.let { f ->
            return if (f.site.isEmpty()) {
                said.put("error", "write one site, with a path if you like, as in example.com/api")
            } else {
                said.put("line", "fake" + (if (f.status == 200) "" else "[status=${f.status}]") + ":" + f.site + if (f.body.isEmpty()) "" else ";body:" + JSONObject.quote(f.body))
            }
        }
        val m = Regex("""fake(?:\[status=(\d+)\])?:([^;]+)(?:;body:(".*"))?""").matchEntire(body.optString("line")) ?: return said
        val (status, site, quoted) = m.destructured
        return said.put(
            "fake",
            JSONObject().put("site", site).put("status", status.toIntOrNull() ?: 200).put("body", if (quoted.isEmpty()) "" else JSONArray("[$quoted]").getString(0)),
        )
    }

    // Not as fine as the core, which knows what a line can say.
    private fun rule(id: Long, make: JSONObject): JSONObject {
        val site = (if (id == 5L) "example.com/cart" else "news.example/api/front").let { if (make.optBoolean("whole")) it.substringBefore('/') else it }
        val kind = make.optString("do")
        val method = make.optString("method")
        val options = listOfNotNull(if (kind == "change") "in=" + make.optString("in") else null, if (method.isEmpty()) null else "method=$method")
        val head = (if (options.isEmpty()) "" else options.joinToString(";", "[", "]")) + ":" + site
        fun quoted(name: String) = make.optString(name).let { s -> if (s.all { it.isLetterOrDigit() || it == '-' }) s else JSONObject.quote(s) }
        val remove = make.optBoolean("remove")
        val out = JSONObject()
        return when {
            kind == "block" -> out.put("line", "drop$head")
            kind == "fake" -> out.put("fake", FakeResponse(site = site, methods = listOfNotNull(method.ifEmpty { null }), type = "application/json", body = "{\"title\":\"Hello\",\"ads\":false}").toJson())
            !remove && make.optString("to").isEmpty() -> out.put("error", "write what to put there, or choose to remove it")
            make.optString("what") == "header" -> out.put("line", "header$head" + if (remove) ";delete:" + quoted("name") else ";set:" + JSONObject.quote(make.optString("name") + ": " + make.optString("to")))
            else -> out.put("line", (if (remove) "remove" else "replace") + head + ";" + make.optString("what") + ":" + quoted("find") + if (remove) "" else ";to:" + quoted("to"))
        }
    }

    // Whether a line is for the sample request, by its site and path alone.
    private fun fits(line: String, id: Long): Boolean {
        val bare = line.trim().removePrefix("!")
        val from = bare.indexOf("]:").let { if (it >= 0) it + 2 else bare.indexOf(':') + 1 }
        val rule = bare.substring(from).substringBefore(';')
        val site = rule.substringBefore('/')
        val (host, path) = if (id == 5L) "example.com" to "cart" else "news.example" to "api/front"
        return site.isNotEmpty() && (site == "*" || host == site || host.endsWith(".$site")) && path.startsWith(rule.substringAfter('/', ""))
    }

    // The first line with a command for it changes the sample answer, always the same way.
    private fun trial(id: Long, lines: JSONArray, content: JSONArray): JSONObject {
        val given = (0 until lines.length()).map { lines.getString(it) }
        // In version 2 the command is behind the site; here it goes in front.
        val all = if (!isHiss(given)) given else given.map { l ->
            if (l.isBlank() || l.startsWith("#") || l.startsWith("@")) ""
            else if ("->" !in l) l.trim()
            else l.substringAfter("->").trim().takeWhile { it.isLetter() || it == '_' }.removePrefix("set_") + ":" + l.substringBefore("->").trim()
        }
        val commands = all.map { l -> l.takeWhile { it != ':' && it != '[' } }
        val first = all.indices.indexOfFirst { commands[it] in listOf("drop", "fake", "replace", "remove", "header") && fits(all[it], id) }
        val states = all.mapIndexed { i, l -> if (i == first) "matched" else if (l.isBlank()) "blank" else if (!fits(l, id)) "other" else if (l.startsWith("!")) "leaves" else if (':' in l) "unreached" else "opens" }
        val out = JSONObject().put("opened", all.any { it.isNotBlank() })
            .put("lines", JSONArray(states.map { JSONObject().put("state", it) }))
            .put("content", JSONArray(List(content.length()) { JSONObject().put("state", "none") }))
        when {
            first < 0 -> {}
            commands[first] == "drop" -> out.put("blocked", "upload")
            else -> out.put("changes", JSONArray(CHANGED)).put("faked", commands[first] == "fake")
        }
        return out
    }

    private fun exchange(id: Int, content: Boolean): JSONObject {
        val e = JSONObject().put("id", id).put("time", Instant.now().toString()).put("conn", if (id == 3) 2 else 1).put("app", JSONObject().put("id", "com.android.chrome")).put("sent", 0).put("done", id != 4 && id != 8 && (id != 5 || held != "waiting") && (id != 7 || heldAnswer != "waiting")).put("has_content", this.content)
        fun matched(rule: String, count: Int) = e.put("matches", JSONArray().put(JSONObject().put("rule", rule).put("count", count)))
        when (id) {
            1 -> matched("No ads", 2).put("host", "news.example").put("method", "GET").put("path", "/api/front?page=1&lang=en").put("status", 200).put("received", 95).put("edited", true)
            2 -> e.put("host", "news.example").put("method", "GET").put("path", "/logo.png").put("status", 200).put("received", 473)
            4 -> e.put("host", "chat.example").put("method", "GET").put("path", "/live").put("status", 101).put("received", 1108).put("websocket", true).put("msgs_sent", 2).put("msgs_received", 2).put("msgs_blocked", 1)
            5 -> e.put("host", "example.com").put("method", "POST").put("path", "/cart").put("held", held).put("status", if (held == "waiting" || held == "stopped") 0 else 200)
            6 -> e.put("host", "news.example").put("method", "GET").put("path", "/api/front?page=1&lang=en").put("status", 200).put("received", 95).put("again", true)
            7 -> e.put("host", "example.com").put("method", "GET").put("path", "/offer").put("status", 200).put("received", 21).put("held_answer", heldAnswer).put("blocked", if (heldAnswer == "stopped") "download" else "")
            8 -> e.put("host", "news.example").put("method", "POST").put("path", "/ask").put("status", 200).put("received", 73).put("stream", true)
            else -> matched("No tracking", 1).put("host", "example.com").put("method", "POST").put("path", "/track?id=7").put("blocked", "upload")
        }
        if (content) JSONObject(listOf(NEWS, PICTURE, BLOCKED, TALK, WAITING, NEWS, OFFER, STREAM)[id.coerceIn(1, 8) - 1]).let { more -> more.keys().forEach { e.put(it, more.get(it)) } }
        if (id == 1) e.optJSONObject("parsed")?.put("changes", JSONArray(CHANGED))
        return e
    }

    companion object {
        // A WebSocket's messages.
        private const val TALK = """{"req_headers":["upgrade: websocket"],"resp_headers":["upgrade: websocket"],"parsed":{"req_headers":[{"name":"Upgrade","value":"websocket"}],"resp_headers":[{"name":"Upgrade","value":"websocket"}]},"messages":[
          {"n":1,"time":"2026-12-24T10:00:00Z","sent":true,"kind":"text","size":25,"text":"{\"type\":\"hello\",\"user\":7}"},
          {"n":2,"time":"2026-12-24T10:00:01Z","kind":"text","size":36,"text":"{\"type\":\"text\",\"text\":\"Hi Ada!\"}","edited":true},
          {"n":3,"time":"2026-12-24T10:00:04Z","sent":true,"kind":"text","size":17,"text":"{\"type\":\"typing\"}","blocked":true},
          {"n":4,"time":"2026-12-24T10:00:09Z","kind":"binary","size":1072}]}"""
        private val MESSAGES = listOf(
            """{"parsed":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"type\""},{"text":": "},{"kind":"string","text":"\"hello\""},{"text":",\n  "},{"kind":"key","text":"\"user\""},{"text":": "},{"kind":"number","text":"7\n"},{"text":"}"}]],"raw":["{\"type\":\"hello\",\"user\":7}"]}}""",
            """{"parsed":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"type\""},{"text":": "},{"kind":"string","text":"\"text\""},{"text":",\n  "},{"kind":"key","text":"\"text\""},{"text":": "},{"kind":"string","text":"\"Hi Ada!\"\n"},{"text":"}"}]],"raw":["{\"type\":\"text\",\"text\":\"Hi Ada!\"}"]}}""",
            """{"parsed":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"type\""},{"text":": "},{"kind":"string","text":"\"typing\"\n"},{"text":"}"}]],"raw":["{\"type\":\"typing\"}"]}}""",
            """{"parsed":{"kind":"text","blocks":[[{"text":"00000000  0a 05 53 6e 61 6b 65 10  2a 1a 03 01 02 03 00 ff  |..Snake.*.......|\n"}]],"raw":["00000000  0a 05 53 6e 61 6b 65 10  2a 1a 03 01 02 03 00 ff  |..Snake.*.......|\n"],"cut":true}}""",
        )

        // What the rule "No ads" did.
        private const val CHANGED = """[{"of":"answer","part":"body","lines":[{"pieces":[{"text":"{"}]},{"pieces":[{"text":"  \"title\": \"Hello\","}]},{"kind":"old","pieces":[{"text":"  \"ads\": "},{"text":"true","changed":true},{"text":","}]},{"kind":"new","pieces":[{"text":"  \"ads\": "},{"text":"false","changed":true},{"text":","}]},{"pieces":[{"text":"  \"stories\": ["}]},{"pieces":[{"text":"    {"}]},{"kind":"skip","n":9}]}]"""

        // Two answers as the core gives them.
        private const val NEWS = """{"req_headers":["accept: application/json","cookie: session=7f3a; theme=dark"],"resp_headers":["cache-control: private, max-age=60","content-type: application/json"],"resp_whole":{"size":2411724},"resp_body":"{\"title\":\"Hello\",\"ads\":false,\"stories\":[{\"id\":1,\"score\":4.5,\"by\":\"Ada\"},{\"id\":2,\"score\":null}]}","parsed":{"query":[{"name":"page","value":"1"},{"name":"lang","value":"en"}],"req_headers":[{"name":"Accept","value":"application/json"},{"name":"Cookie","value":"session=7f3a; theme=dark","parts":[{"name":"session","value":"7f3a"},{"name":"theme","value":"dark"}]}],"resp_headers":[{"name":"Cache-Control","value":"private, max-age=60","parts":[{"name":"private"},{"name":"max-age","value":"60"}]},{"name":"Content-Type","value":"application/json"}],"resp_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"title\""},{"text":": "},{"kind":"string","text":"\"Hello\""},{"text":",\n  "},{"kind":"key","text":"\"ads\""},{"text":": "},{"kind":"word","text":"false"},{"text":",\n  "},{"kind":"key","text":"\"stories\""},{"text":": [\n    {\n      "},{"kind":"key","text":"\"id\""},{"text":": "},{"kind":"number","text":"1"},{"text":",\n      "},{"kind":"key","text":"\"score\""},{"text":": "},{"kind":"number","text":"4.5"},{"text":",\n      "},{"kind":"key","text":"\"by\""},{"text":": "},{"kind":"string","text":"\"Ada\"\n    "},{"text":"},\n    {\n      "},{"kind":"key","text":"\"id\""},{"text":": "},{"kind":"number","text":"2"},{"text":",\n      "},{"kind":"key","text":"\"score\""},{"text":": "},{"kind":"word","text":"null\n    "},{"text":"}\n  ]\n}"}]],"raw":["{\"title\":\"Hello\",\"ads\":false,\"stories\":[{\"id\":1,\"score\":4.5,\"by\":\"Ada\"},{\"id\":2,\"score\":null}]}"]}}}"""
        private const val BLOCKED = """{"req_headers":["content-type: application/json"],"req_body":"{\"page\":\"front\",\"seconds\":42}","parsed":{"query":[{"name":"id","value":"7"}],"req_headers":[{"name":"Content-Type","value":"application/json"}],"req_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"page\""},{"text":": "},{"kind":"string","text":"\"front\""},{"text":",\n  "},{"kind":"key","text":"\"seconds\""},{"text":": "},{"kind":"number","text":"42\n"},{"text":"}"}]],"raw":["{\"page\":\"front\",\"seconds\":42}"]}}}"""
        private const val WAITING = """{"req_headers":["content-type: application/json"],"req_body":"{\"item\":7,\"count\":1}","parsed":{"req_headers":[{"name":"Content-Type","value":"application/json"}],"req_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"item\""},{"text":": "},{"kind":"number","text":"7"},{"text":",\n  "},{"kind":"key","text":"\"count\""},{"text":": "},{"kind":"number","text":"1\n"},{"text":"}"}]],"raw":["{\"item\":7,\"count\":1}"]}}}"""
        private const val OFFER = """{"req_headers":["accept: application/json"],"resp_headers":["content-type: application/json","x-cache: HIT"],"resp_body":"{\"item\":7,\"price\":20}","parsed":{"req_headers":[{"name":"Accept","value":"application/json"}],"resp_headers":[{"name":"Content-Type","value":"application/json"},{"name":"X-Cache","value":"HIT"}],"resp_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"item\""},{"text":": "},{"kind":"number","text":"7"},{"text":",\n  "},{"kind":"key","text":"\"price\""},{"text":": "},{"kind":"number","text":"20\n"},{"text":"}"}]],"raw":["{\"item\":7,\"price\":20}"]}}}"""
        private const val STREAM = """{"parsed":{"req_headers":[{"name":"Accept","value":"text/event-stream"},{"name":"Content-Type","value":"application/json"}],"resp_headers":[{"name":"Content-Type","value":"text/event-stream"}],"req_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"ask\""},{"text":": "},{"kind":"string","text":"\"Say hello\""},{"text":",\n  "},{"kind":"key","text":"\"stream\""},{"text":": "},{"kind":"word","text":"true\n"},{"text":"}"}]],"raw":["{\"ask\":\"Say hello\",\"stream\":true}"]},"resp_body":{"kind":"text","format":"SSE","blocks":[[{"kind":"key","text":"event"},{"text":": word\n"},{"kind":"key","text":"data"},{"text":": {"},{"kind":"key","text":"\"text\""},{"text":":"},{"kind":"string","text":"\"Hello\""},{"text":"}\n\n"},{"kind":"key","text":"event"},{"text":": word\n"},{"kind":"key","text":"data"},{"text":": {"},{"kind":"key","text":"\"text\""},{"text":":"},{"kind":"string","text":"\" there\""},{"text":"}\n\n"}]],"raw":["event: word\ndata: {\"text\":\"Hello\"}\n\nevent: word\ndata: {\"text\":\" there\"}\n\n"]}},"req_body":"{\"ask\":\"Say hello\",\"stream\":true}","req_headers":["accept: text/event-stream","content-type: application/json"],"resp_body":"event: word\ndata: {\"text\":\"Hello\"}\n\nevent: word\ndata: {\"text\":\" there\"}\n\n","resp_headers":["content-type: text/event-stream"]}"""
        private const val PICTURE = """{"req_headers":["accept: image/*"],"resp_headers":["content-type: image/png"],"parsed":{"req_headers":[{"name":"Accept","value":"image/*"}],"resp_headers":[{"name":"Content-Type","value":"image/png"}],"resp_body":{"kind":"image","format":"PNG","data":"iVBORw0KGgoAAAANSUhEUgAAAEAAAABAAgMAAADXB5lNAAAADFBMVEUAAAAufTKBx4T///+bL6pVAAAAAXRSTlMAQObYZgAAAXtJREFUeNp0lCFy60AMhpXM5IE8HNIbNKS8oMkRAvwHBBX7PuYlnrF/gxzBOY9RsIHV2ZVsx97pgszkm9W32pVk+WPtgMvq/5IAALDa8LoFWG7xDfOWAwAAQLaKGGM2mNZ5qRglk2KUAEvJi8IkrriydImDnLUDd5IszHrwCLI0AADAjYwxE8gn4Key0Z7x3I0rWh2C9eyn3qiqXQlcRtCoal/PIL+r6sAZsJ3Auzl14F1ZIJOjKzo2wZrJsTAFybavAygB8D6Q4SeAOqbVk2yURSafjGl1BspMvlggb5S14UxOtOjCAis5ddHPeNYQQNDFa4RsAhhoKcV8u0o+lJZ0BH0l/7VjO3C84o/s1V/CbvCUfetvZdan7MPTsPSX1adsG7XnNclDtlQrAOKtHyJstasxlktEaFX1aojI0eoOALhWIvJGEuMK4J9VGQCAbxHZzQrgIiKbfFJ4567bMm3cpLWT5k/GIx2gZMSSIUzHNBnkdNSTj8HL+h0AAS9v7U8slUAAAAAASUVORK5CYII=","raw":["00000000  89 50 4e 47 0d 0a 1a 0a  00 00 00 0d 49 48 44 52  |.PNG........IHDR|\n00000010  00 00 00 40 00 00 00 40  02 03 00 00 00 d7 07 99  |...@...@........|\n00000020  4d 00 00 00 0c 50 4c 54  45 00 00 00 2e 7d 32 81  |M....PLTE....}2.|\n00000030  c7 84 ff ff ff 9b 2f aa  55 00 00 00 01 74 52 4e  |....../.U....tRN|\n00000040  53 00 40 e6 d8 66 00 00  01 7b 49 44 41 54 78 da  |S.@..f...{IDATx.|\n00000050  74 94 21 72 eb 40 0c 86  95 cc e4 81 3c 1c d2 1b  |t.!r.@......<...|\n"]}}}"""

        const val SAMPLE = """{"on":true}"""

        /** The content rules of the first policy. */
        const val CONTENT = """[
          {"name":"No ads","sites":["news.example/api"],"direction":"download","where":"body","pattern":"\"ads\":true","action":"replace","replace":"\"ads\":false"},
          {"name":"No tracking","direction":"upload","where":"url","pattern":"/track?","action":"block"}]"""
    }
}
