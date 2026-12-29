package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant

/** A sample sync through a computer at home. */
internal class DemoSync {
    private var view = off()
    private var asked = 0L

    private fun off() = JSONObject().put("home", "").put("on", false).put("busy", false).put("has_key", false).put("notes", JSONArray())

    private fun on() = JSONObject().put("home", "Home PC").put("addr", "192.168.50.20:7447").put("on", true).put("busy", false).put("has_key", true)
        .put("last", Instant.now().minusSeconds(240).toString()).put("notes", JSONArray())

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
