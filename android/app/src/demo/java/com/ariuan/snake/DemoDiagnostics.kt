package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant

/** The demo's /v1/logs and /v1/lookup. */
object DemoDiagnostics {
    private val said = listOf(
        "routing started through tun0 in 41ms (interface and routes 22ms); tunnels connect in the background",
        "tunnel tokyo: ready after 312ms", "connected mode: home", "network changed: refreshing 2 tunnel(s)",
    )

    fun logs(path: String): ApiResult {
        val after = path.substringAfter("after=", "0").toLongOrNull() ?: 0
        val now = Instant.now()
        val lines = said.mapIndexed { i, text -> JSONObject().put("seq", i + 1L).put("time", now.plusSeconds((i - 4) * 75L).toString()).put("text", text) }
        return ApiResult(200, JSONArray(lines.filter { it.getLong("seq") > after }).toString())
    }

    fun lookup(body: String): ApiResult {
        val q = JSONObject(body)
        val name = q.optString("name")
        val via = q.optString("via").ifEmpty { "direct" }
        val a = JSONObject().put("name", name).put("type", q.optString("type")).put("via", via).put("rcode", "NOERROR").put("took_ms", 18)
            .put("server", q.optString("server").ifEmpty { if (via == "direct") "192.168.50.1:53" else "10.0.0.1:53" })
        if (q.optString("type") == "A") a.put("records", JSONArray().put(JSONObject().put("section", "answer").put("name", name).put("type", "A").put("ttl", 300).put("data", "203.0.113.7")))
        return ApiResult(200, a.toString())
    }
}
