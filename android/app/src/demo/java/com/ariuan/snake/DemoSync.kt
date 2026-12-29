package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant

/** A sample sync through a computer at home. */
internal class DemoSync {
    private var view = off()
    private var asked = 0L

    /** What is only on this phone, and the answer that is still to be asked for. */
    private val items = listOf(
        Triple("folder", "Office", "Office"), Triple("policy", "1", "Work"), Triple("policy", "2", "Streaming"), Triple("policy", "3", "Bank"),
        Triple("exit", "e1", "Work VPN"), Triple("list", "Ads", "Ads"),
    ).map { (kind, id, name) -> JSONObject().put("kind", kind).put("id", id).put("name", name) }.onEach { if (it.optString("name") == "Bank") it.put("here", true).put("there", true) }

    private fun off() = JSONObject().put("home", "").put("on", false).put("busy", false).put("has_key", false).put("notes", JSONArray())

    private fun on() = JSONObject().put("home", "Home PC").put("addr", "192.168.50.20:7447").put("on", true).put("busy", false).put("has_key", true)
        .put("last", Instant.now().minusSeconds(240).toString()).put("notes", JSONArray())
        .put("tunnels", JSONObject().put("on", true).put("saved", JSONArray(listOf("tokyo"))).put("shares", JSONObject().put("demo-e1", "all")))

    /** For pictures: on, or key (it does not have the key yet). Anything else: not paired. */
    fun sample(state: String) {
        view = when (state) {
            "on" -> on().put(
                "notes",
                JSONArray().put(JSONObject().put("id", "1").put("at", Instant.now().minusSeconds(3600).toString()).put("kind", "policy_twice").put("name", "Work").put("copy", "Work (Pixel)")),
            )
            "key" -> on().put("has_key", false).put("problem", "this device does not have the key for what your devices share").put("needs", "key").put("key_from", "Surface").also { it.remove("last") }
            else -> off()
        }
    }

    @Synchronized
    fun call(method: String, path: String, body: JSONObject): ApiResult {
        val parts = path.trim('/').split('/').filter { it.isNotEmpty() }
        when {
            method == "GET" && path == "/nearby" -> {
                Thread.sleep(600)
                return ApiResult(200, """[{"name":"Home PC","addr":"192.168.50.20:7447"}]""")
            }
            parts == listOf("pair") || parts == listOf("key", "take") -> {
                Thread.sleep(500)
                return ApiResult(200, """{"id":"demo","enter":true}""")
            }
            path.startsWith("/key/give") -> {
                if (method == "POST" && parts.size == 2) asked = System.currentTimeMillis()
                val icons = JSONArray()
                listOf(Triple(5, "Tunnel", 0), Triple(27, "Key", 3), Triple(41, "Boat", 1), Triple(21, "Globe", 4), Triple(56, "Cup", 2)).forEach { (n, name, color) ->
                    icons.put(JSONObject().put("n", n).put("name", name).put("color", color))
                }
                val state = JSONObject().put("id", "give-$asked").put("state", "waiting").put("enter", icons)
                if (System.currentTimeMillis() - asked > 20_000) state.put("state", "done").put("device", "Surface")
                return ApiResult(200, state.toString())
            }
            path.endsWith("/answer") -> {
                Thread.sleep(800)
                // Any five icons are right.
                if (!body.has("entered")) return ApiResult(200, """{"error":"stopped"}""")
                view = on()
            }
            path == "/items" -> {
                if (method == "GET") {
                    val waits = if (items.any { it.optString("kind") == "list" && it.optBoolean("here") }) {
                        """[{"kind":"policy","id":"2","name":"Streaming","why":[{"kind":"uses","item":{"kind":"list","id":"Ads"},"name":"Ads"}]}]"""
                    } else {
                        "[]"
                    }
                    return ApiResult(200, JSONObject().put("items", JSONArray(items)).put("waits", JSONArray(waits)).toString())
                }
                val item = items.firstOrNull { it.optString("kind") == body.optString("kind") && it.optString("id") == body.optString("id") } ?: return ApiResult(400, """{"error":"gone"}""")
                if (body.optString("answer").isEmpty() && item.optString("kind") != "list") {
                    val asks = if (body.optBoolean("here")) JSONObject().put("asks", "keep") else JSONObject().put("asks", "which").put("both", item.optString("kind") == "policy")
                    return ApiResult(200, JSONObject(view.toString()).put("ask", asks).toString())
                }
                item.put("here", body.optBoolean("here")).put("there", body.optBoolean("here") && body.optString("answer") == "keep")
            }
            path == "/switches" -> {
                val own = body.optBoolean("own")
                if (!own && view.optBoolean("own_switches") && (body.optJSONArray("agreed")?.length() ?: 0) == 0) {
                    val changes = """[{"name":"Streaming","on":false,"id":"0/2"},{"name":"Bank","profile":"Travel","on":true,"id":"1/3"}]"""
                    return ApiResult(200, JSONObject(view.toString()).put("changes", JSONArray(changes)).toString())
                }
                view.put("own_switches", own)
            }
            path == "/dns" -> {
                val own = body.optBoolean("own")
                if (!own && view.optBoolean("own_dns") && body.optString("which").isEmpty()) return ApiResult(200, JSONObject(view.toString()).put("differs", true).toString())
                view.put("own_dns", own)
            }
            parts.firstOrNull() == "tunnels" -> {
                val t = view.optJSONObject("tunnels") ?: JSONObject().also { view.put("tunnels", it) }
                val ids = body.optJSONArray(if (path == "/tunnels/share") "save" else "tunnels") ?: JSONArray()
                val on = body.optBoolean("on", true)
                if (path == "/tunnels") {
                    t.put("on", on)
                    if (body.optBoolean("remove")) t.put("saved", JSONArray())
                } else if (ids.length() > 0) {
                    if (on) t.put("on", true)
                    val named = (0 until ids.length()).map { ids.getString(it) }.toSet()
                    val saved = t.strings("saved") - named
                    t.put("saved", JSONArray(if (on) saved + named else saved))
                }
                if (path == "/tunnels/share") t.put("shares", (t.optJSONObject("shares") ?: JSONObject()).put(body.optString("exit"), body.optString("share")))
            }
            method == "DELETE" -> view = off()
            method == "PUT" -> {
                if (body.has("on")) view.put("on", body.optBoolean("on"))
                if (body.has("addr")) view.put("addr", body.optString("addr"))
            }
            path == "/now" -> {
                Thread.sleep(700)
                if (!view.has("needs")) view.put("last", Instant.now().toString())
            }
            path == "/anew" -> view = on()
            path == "/notes/clear" -> view.put("notes", JSONArray())
        }
        return ApiResult(200, view.toString())
    }
}
