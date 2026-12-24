package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject

/** The sample router lets this device follow it a few seconds after it asks. */
internal class DemoFollow {
    private class Followed(val name: String, val asked: Long, var profile: Int = 0, var choices: Map<String, String> = emptyMap()) {
        /** The router's policies that the person made their own, by its numbers. */
        val own = sortedMapOf<Int, Policy>()
    }

    private val follows = LinkedHashMap<String, Followed>()

    /** For pictures: followed from the start, or (waiting) only asked. */
    fun sample(router: String, waiting: Boolean) {
        follows[router] = Followed("Pixel", if (waiting) Long.MAX_VALUE else 0)
    }

    /** The configuration once the router's owner decided. */
    fun allowed(config: Config): Config {
        var c = config
        for ((key, f) in follows) {
            if (f.profile != 0 || f.asked == Long.MAX_VALUE || System.currentTimeMillis() - f.asked < 4_000) continue
            val first = (c.policies.maxOfOrNull { it.id } ?: 0) + 1
            val list = RuleList("Router's Video Sites", domains = listOf("**.video.example"), from = Origin(key, name = "Video Sites"))
            val script = ExtensionCode("after-work", AFTER_WORK, Origin(key, name = "after-work"))
            // As the core sets it: every option.
            val leak = Leak(
                dnsServer = DNS_ANNOUNCED, blockDot = true, blockDoh = true, blockQuic = false, ipv6 = LEAK_IPV6_TUNNEL,
                ownDot = true, ownDoh = true, webRtc = true,
            )
            val base = Policy(first, "Tokyo Apps", enabled = false, killSwitch = true, leak = leak, folder = "Flat", atRouters = mapOf(key to Place(PLACE_ROUTER_DECIDES)))
            val new = listOf(
                base.copy(domains = listOf("news.example", "shop.example", "extension:after-work"), tunnels = listOf("tokyo"), lists = listOf(list.name), from = Origin(key, 4)),
                base.copy(id = first + 1, name = "Work", domains = listOf("intranet.example"), action = ACTION_VIA, via = key, viaFallback = FALLBACK_BLOCK, from = Origin(key, 6)),
            )
            val (with, made) = c.withNewProfile(c.savedRouter(key)?.label ?: "Router")
            f.profile = made.id
            c = with.replaceProfile(made.copy(policies = new.map { it.id }, from = Origin(key)))
            c = c.copy(
                policies = c.policies + new,
                ruleLists = c.ruleLists.filter { it.name != list.name } + list,
                extensions = c.extensions.filter { it.name != script.name } + script,
                folders = c.folders.filter { it.name != "Flat" } + Folder("Flat", from = Origin(key)),
            )
        }
        return c
    }

    fun status(): JSONArray = JSONArray().also { a ->
        for ((key, f) in follows) {
            val o = JSONObject().put("router", key).put("state", if (f.profile == 0) FollowStatus.WAITING else FollowStatus.OK)
            if (f.profile != 0) o.put("profile", f.profile).put("may_edit", true).put("checked", "2026-12-12T09:40:00Z").put("changed", "2026-12-11T18:05:00Z")
            a.put(o)
        }
    }

    /** Answers a call; save takes the configuration it made. */
    fun call(method: String, path: String, body: JSONObject, config: Config, save: (Config) -> Unit, status: () -> String): ApiResult {
        val key = body.optString("router")
        when (path) {
            "" -> if (method == "GET") return ApiResult(200, info(config)) else follows[key] = Followed(body.optString("name"), System.currentTimeMillis(), follows[key]?.profile ?: 0)
            "/stop" -> {
                follows.remove(key)
                save(config.stopFollowing(key, body.optBoolean("remove")))
            }
            "/tunnels" -> {
                val t = body.optJSONObject("tunnels") ?: JSONObject()
                follows[key]?.choices = t.keys().asSequence().associateWith { t.optString(it) }
            }
            "/own" -> {
                val p = config.policies.firstOrNull { it.id == body.optInt("id") }
                val from = p?.from ?: return ApiResult(400, """{"error":"this device does not follow that router"}""")
                val keep = body.optBoolean("keep")
                if (!keep) follows[from.router]?.own?.put(from.id, p)
                save(config.makeOwn(p.id, keep))
            }
            "/back" -> {
                val f = follows[key]
                f?.own?.remove(body.optInt("id"))?.let { p ->
                    val id = config.newPolicy().id
                    save(
                        config.copy(
                            policies = config.policies + p.copy(id = id),
                            profiles = config.profiles.map { if (it.id == f.profile) it.copy(policies = it.policies + id) else it },
                        ),
                    )
                }
            }
            "/edit" -> {
                val base = Policy.from(body.getJSONObject("base"))
                val new = Policy.from(body.getJSONObject("policy"))
                val has = config.policies.firstOrNull { it.id == new.id && it.from != null }
                    ?: return ApiResult(400, """{"error":"the router does not have this policy any more"}""")
                if (!has.sameOnRouter(base)) {
                    return ApiResult(400, """{"error":"the policy was changed on the router meanwhile: look at it again and redo the change"}""")
                }
                save(config.copy(policies = config.policies.map { if (it.id == new.id) new.keepingOwn(it) else it }))
            }
            else -> return ApiResult(404, """{"error":"not in the demo"}""")
        }
        return ApiResult(200, status())
    }

    private fun info(config: Config): String {
        val list = JSONArray()
        for ((key, f) in follows) {
            val tunnels = JSONArray()
            for ((id, name) in listOf("wgc1" to "Tokyo", "wgc2" to "Company")) {
                val choice = f.choices[id] ?: ""
                val now = choice.ifEmpty { config.tunnels.firstOrNull { it.name == name }?.id ?: FollowDetail.VIA }
                tunnels.put(JSONObject().put("id", id).put("name", name).put("choice", choice).put("now", now))
            }
            val notes = JSONArray()
            config.policiesFrom(key).filter { it.tunnels.isEmpty() }.forEach {
                notes.put(
                    JSONObject().put("id", it.id).put("kill_forced", true)
                        .put("notes", JSONArray().put("None of its tunnels is on this device: away from the router, its connections go through the router.")),
                )
            }
            val o = JSONObject().put("router", key).put("others", 2)
            if (f.profile != 0) o.put("tunnels", tunnels).put("policies", notes)
            o.put("own", JSONArray().also { a -> f.own.forEach { (id, p) -> a.put(JSONObject().put("id", id).put("name", p.name)) } })
            list.put(o)
        }
        return JSONObject().put("name", follows.values.firstOrNull()?.name ?: "Pixel").put("code", "4F7K-92QD").put("follows", list).toString()
    }
}

private val AFTER_WORK = """
    // Rule: extension:after-work
    function connection(c) {
      return c.hour >= 18 && c.names.some(n => n.endsWith("video.example"));
    }

""".trimIndent()
