package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject

/** The demo's GET /v1/path: a router and two servers behind it, or the one server of another tunnel. */
object DemoPath {
    fun answer(query: String, config: Config, ways: JSONArray): ApiResult {
        val (what, id) = query.split("=", limit = 2).let { it[0] to java.net.URLDecoder.decode(it.getOrElse(1) { "" }, "UTF-8") }
        var text = ""
        val tunnel = if (what == "tunnel") config.tunnel(id) else if (what == "exit") {
            val exit = config.exit(id)
            if (exit?.kind == ExitKind.ROUTER) text = "Connected straight to the server of \u201cTokyo Apps\u201d"
            exit?.takeIf { it.kind == ExitKind.TUNNELS }?.tunnels?.firstOrNull()?.let { config.tunnel(it) }
        } else {
            val way = (0 until ways.length()).map { ways.getJSONObject(it) }.firstOrNull { it.optInt("id").toString() == id }
            text = way?.optString("text") ?: ""
            if (way == null || way.optString("state") in listOf("off", "paused", "block")) return ApiResult(200, JSONObject().put("text", text).put("hops", JSONArray()).toString())
            config.tunnel(way.optString("tunnel"))
        }
        if (tunnel != null && text.isEmpty()) text = "Connected to tunnel \u201c${tunnel.name}\u201d"
        val hops = JSONArray()
        fun hop(kind: String, name: String, state: String, note: String? = null, ms: Int? = null) = JSONObject()
            .put("kind", kind).put("name", name).put("state", state)
            .also { if (ms != null) it.put("ms", ms) }
            .also { if (note != null) it.put("notes", JSONArray().put(note)) }
            .also { hops.put(it) }
        if (tunnel != null && tunnel.type != TYPE_SNAKEY) {
            hop(tunnel.type, tunnel.name, "passed", "This kind of tunnel does not say what comes after its server.", 23)
        } else {
            val fast = tunnel == null || tunnel.fastHop
            if (fast) hop("router", tunnel?.name ?: "Flat", "skipped")
            else hop("router", tunnel!!.name, "passed", "Fast hop can skip it. It is off for this tunnel.", 12).put("protocol", "Mamba").put("can_skip", true)
            hop("server", "Tokyo", if (fast) "straight" else "passed", ms = if (fast) 41 else null).also { if (fast) it.put("protocol", "Mamba") }
            hop("server", "Osaka", "passed", "This device cannot connect straight to it: passes are off here for \u201cTokyo\u201d.")
        }
        return ApiResult(200, JSONObject().put("text", text).put("hops", hops).toString())
    }
}
