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

    private val ca get() = JSONObject().put("subject", "Snake CA 3F2A").put("fingerprint", (if (made % 2 == 0) "3F:2A" else "9C:41") + ":7B:10:55:E8:0D:C4").put("not_after", "2036-11-28T10:00:00Z")

    fun call(method: String, path: String, body: JSONObject, settings: Interception): ApiResult {
        val what = path.substringBefore('?')
        val out = when {
            what == "" || what == "/passed" -> {
                if (method == "DELETE") asked = true
                val bank = JSONObject().put("app", JSONObject().put("id", "com.example.bank")).put("name", "api.example.com")
                    .put("reason", "the app does not accept Snake's certificate").put("blocked", settings.blockRefused)
                JSONObject().put("on", settings.on).put("ca", ca).put("list", JSONArray(if (asked) emptyList() else listOf(bank)))
            }
            what == "/ca" -> {
                if (method == "POST") made++
                JSONObject().put("info", ca).put("der", "c2FtcGxl")
            }
            what == "/live" -> {
                if (method == "PUT") content = body.optBoolean("content")
                if (method == "DELETE") cleared = true
                val events = if (cleared || path.endsWith("after=3")) emptyList() else (1..3).map { exchange(it, false) }
                JSONObject().put("events", JSONArray(events)).put("seq", 3).put("content", content)
            }
            else -> exchange(what.substringAfterLast('/').toIntOrNull() ?: 1, content)
        }
        return ApiResult(200, out.toString())
    }

    private fun exchange(id: Int, content: Boolean): JSONObject {
        val e = JSONObject().put("id", id).put("time", Instant.now().toString()).put("app", JSONObject().put("id", "com.android.chrome")).put("sent", 0).put("done", true)
        fun matched(rule: String, count: Int) = e.put("matches", JSONArray().put(JSONObject().put("rule", rule).put("count", count)))
        when (id) {
            1 -> matched("No ads", 2).put("host", "news.example").put("method", "GET").put("path", "/api/front?page=1").put("status", 200).put("received", 18240).put("edited", true)
            2 -> e.put("host", "example.com").put("method", "GET").put("path", "/").put("status", 200).put("received", 1256)
            else -> matched("No tracking", 1).put("host", "example.com").put("method", "POST").put("path", "/track?id=7").put("blocked", "upload")
        }
        if (content) e.put("req_headers", JSONArray().put("accept: application/json")).put("resp_headers", JSONArray().put("content-type: application/json")).put("resp_body", """{"title":"Hello","ads":false}""")
        return e
    }

    companion object {
        const val SAMPLE = """{"on":true,"domains":["example.com","news.example","!bank.example.com"],"rules":[
          {"name":"No ads","sites":["news.example/api"],"direction":"download","where":"body","pattern":"\"ads\":true","action":"replace","replace":"\"ads\":false"},
          {"name":"No tracking","direction":"upload","where":"url","pattern":"/track?","action":"block"}]}"""
    }
}
