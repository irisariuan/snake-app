package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject
import java.net.URLDecoder

/** /v1/extensions of the demo core: nothing runs, the answers are samples. */
internal class DemoExtensions {
    /** What was allowed: the second sample has changed since. */
    private val allowed = hashMapOf("work-hours" to WORK_HOURS, "block-list" to BLOCK_LIST, "clean-up" to CLEAN_UP.replace("  if (r.url.includes(\"/ads\")) return \"block\";\n", ""))
    private var open = setOf("storage", "download list")
    private val watching = hashSetOf<String>()
    private var stored = STORED
    private var cleared = false

    @Synchronized
    fun call(method: String, path: String, body: JSONObject, saved: List<ExtensionCode>): ApiResult {
        val parts = path.substringBefore('?').split('/').filter { it.isNotEmpty() }
        val what = parts.lastOrNull().orEmpty()
        val name = URLDecoder.decode(parts.firstOrNull().orEmpty(), "UTF-8").lowercase()
        val code = body.optString("code")
        val asked = saved.firstOrNull { it.name.lowercase() == name }
        when ("$method $what") {
            "POST check" -> return ok(JSONObject().put("info", JSONObject().put("functions", JSONArray(listOf("connection", "request", "answer", "websocket", "timer").filter { "function $it(" in code }))))
            "POST try" -> return ok(trial(body.optJSONObject("record")))
            "GET lines" -> return ok(JSONObject().put("code", asked?.code.orEmpty()).put("lines", lines(asked?.code.orEmpty(), allowed[name])).put("watch", name in watching).also {
                if (name == "block-list") it.put("wishes", wishes()).put("knows", JSONArray(listOf(ExtensionMark("sites", name).toJson()))).put("say", JSONArray(listOf("the sites you visit")))
            })
            "GET storage" -> return ApiResult(200, if (name == "block-list") stored else "[]")
            "DELETE storage" -> {
                val area = path.substringAfter("area=")
                stored = JSONArray(JSONObject("{\"l\":$stored}").objects("l").map { if (it.optString("area") == area) JSONObject().put("area", area).put("name", it.optString("name")) else it }).toString()
                return ApiResult(200, stored)
            }
            "POST allow" -> {
                if (asked?.code != code) return ApiResult(409, JSONObject().put("error", "the code of the extension changed meanwhile: look at it again").toString())
                allowed[name] = code
                if (body.optBoolean("watch")) watching += name else watching -= name
                if (name == "block-list") open = body.strings("open").toSet()
            }
            "DELETE allow" -> allowed.remove(name)
            "GET log" -> return ApiResult(200, if (cleared || name != "work-hours") "[]" else """[{"time":"2026-12-12T09:40:08Z","text":"It is 10 o\u2019clock."}]""")
            "DELETE log" -> cleared = true
        }
        return ApiResult(200, JSONArray(saved.map { x ->
            val was = allowed[x.name.lowercase()]
            JSONObject().put("name", x.name).put("allowed", was == x.code).put("code", x.code).put("watch", x.name.lowercase() in watching).also {
                if (was != null && was != x.code) it.put("before", was)
                if (x.name == "block-list") it.put("wishes", wishes())
            }
        }).toString())
    }

    private fun wishes() = JSONArray(WISHES.map { (door, kind, text) -> JSONObject().put("door", door).put("kind", kind).put("text", text).put("open", door in open) })

    private fun ok(o: JSONObject) = ApiResult(200, o.toString())

    private fun line(number: Int, text: String, kind: String = "") = JSONObject().put("text", text).put("parts", parts(text)).also {
        if (number > 0) it.put("number", number)
        if (kind.isNotEmpty()) it.put("kind", kind)
    }

    private fun trial(record: JSONObject?): JSONObject {
        if (record != null) {
            val told = listOf("{", "  \"names\": [", "    \"${record.optString("name")}\"", "  ],", "  \"port\": 443,", "  \"hour\": 10,", "  \"weekday\": 4", "}")
            return JSONObject().put("verdict", JSONObject().put("yes", true)).put("lines", JSONArray(told.mapIndexed { i, t -> line(i + 1, t) }))
        }
        val message = listOf(line(1, "GET https://news.example/api/front?page=1&lang=en"), line(2, "accept: application/json"), line(0, "x-tracking: 7f3a", "-"))
        return JSONObject().put("change", JSONObject()).put("lines", JSONArray(message))
    }

    /** Not as good as the core: all between the first and the last change. */
    private fun lines(code: String, before: String?): JSONArray {
        val now = code.split('\n')
        val was = before?.split('\n') ?: now
        val start = now.zip(was).takeWhile { (a, b) -> a == b }.size
        val end = now.reversed().zip(was.reversed()).takeWhile { (a, b) -> a == b }.size.coerceAtMost(minOf(now.size, was.size) - start)
        val out = JSONArray()
        for (i in 0 until start) out.put(line(i + 1, now[i]))
        for (i in start until was.size - end) out.put(line(0, was[i], "-"))
        for (i in start until now.size) out.put(line(i + 1, now[i], if (i < now.size - end) "+" else ""))
        return out
    }

    companion object {
        // Roughly what the core says of JavaScript and JSON.
        private val CODE = Regex("""(//.*)|("(?:\\.|[^"\\\n])*")|\b(function|return|if|const|let|true|false|null|delete|new)\b|\b(\w+)(?=\()|\b(\d+)\b""")
        private val KINDS = listOf("comment", "string", "word", "call", "number")

        private fun parts(text: String) = JSONArray(CODE.findAll(text).map { m ->
            JSONObject().put("start", m.range.first).put("len", m.value.length).put("kind", KINDS[KINDS.indices.first { m.groups[it + 1] != null }])
        }.toList())

        fun colours(asked: JSONObject): String =
            JSONObject().put("parts", if (asked.optString("type").isEmpty()) JSONArray() else parts(asked.optString("text"))).toString()

        private val WORK_HOURS = """
            // Rule: extension:work-hours
            function connection(c) {
              return c.weekday > 0 && c.weekday < 6 && c.hour >= 9 && c.hour < 17;
            }

        """.trimIndent()
        private val CLEAN_UP = """
            // MITM rule: extension:news.example;run:clean-up
            function request(r) {
              delete r.headers["x-tracking"];
              if (r.url.includes("/ads")) return "block";
            }

        """.trimIndent()
        private val BLOCK_LIST = """
            // Rule: extension:block-list
            // @storage
            // @shared seen
            // @download list https://lists.example/block.txt every 6h
            // @network api.example.com
            // @network !private.example.com
            function downloaded(d) { storage.set("list", d.body); }
            function connection(c) {
              return c.names.some(n => (storage.get("list") ?? "").split("\n").includes(n));
            }

        """.trimIndent()

        /** What it asks for: door, kind and text. */
        private val WISHES = listOf(
            Triple("storage", "storage", "Keep its own values on this device"),
            Triple("shared seen", "shared", "Read and write the shared storage “seen” on this device"),
            Triple("download list", "download", "Have Snake fetch https://lists.example/block.txt every 6 hours"),
            Triple("network api.example.com", "network", "Send anything it knows to api.example.com and everything below it"),
            Triple("network !private.example.com", "except", "Never to private.example.com and everything below it"),
        )
        private const val STORED = """[{"area":"own","size":2300,"count":2,"values":[{"name":"list","value":"ads.example\ntracker.example","cut":true},{"name":"read","value":"2026-12-24"}]},
            {"area":"shared","name":"seen","size":40,"count":1,"values":[{"name":"last","value":"news.example"}],"holds":["the sites you visit"]}]"""
        val SAMPLES: String = JSONArray(listOf(ExtensionCode("work-hours", WORK_HOURS), ExtensionCode("clean-up", CLEAN_UP), ExtensionCode("block-list", BLOCK_LIST)).map { it.toJson() }).toString()
    }
}
