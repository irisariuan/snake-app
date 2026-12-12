package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject

// The data the core's local API speaks (snake-core: config.Config,
// daemon.Status, engine.Record), the same JSON as the Mac app's helper.
// Go writes an empty list as null, so every list reads null as empty.

const val MODE_ISOLATED = "isolated"
const val MODE_CONNECTED = "connected"

const val ACTION_TUNNEL = "tunnel"
const val ACTION_DIRECT = "direct"
const val ACTION_BLOCK = "block"

const val TYPE_WIREGUARD = "wireguard"
const val TYPE_OPENVPN = "openvpn"

data class Tunnel(
    val id: String,
    val name: String,
    val type: String,
    val enabled: Boolean = true,
    val conf: String = "",
    val username: String = "",
    val password: String = "",
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("name", name)
        put("type", type)
        put("enabled", enabled)
        put("conf", conf)
        if (username.isNotEmpty()) put("username", username)
        if (password.isNotEmpty()) put("password", password)
    }

    companion object {
        fun from(o: JSONObject) = Tunnel(
            id = o.optString("id"),
            name = o.optString("name"),
            type = o.optString("type"),
            enabled = o.optBoolean("enabled"),
            conf = o.optString("conf"),
            username = o.optString("username"),
            password = o.optString("password"),
        )
    }
}

data class Policy(
    val id: Int,
    val name: String,
    val enabled: Boolean = true,
    /** "" means tunnel. */
    val action: String = "",
    val tunnels: List<String> = emptyList(),
    /** Name of the home router's policy used at home (connected mode). */
    val routerPolicy: String = "",
    /**
     * Group of saved routers -> the router's policy used at that
     * group's routers, instead of routerPolicy. "" there: the router
     * decides by itself.
     */
    val groupPolicies: Map<String, String> = emptyMap(),
    val killSwitch: Boolean = false,
    val apps: List<String> = emptyList(),
    val excludeApps: List<String> = emptyList(),
    val domains: List<String> = emptyList(),
    val asns: List<Int> = emptyList(),
    val cidrs: List<String> = emptyList(),
    val lists: List<String> = emptyList(),
) {
    val effectiveAction: String get() = action.ifEmpty { ACTION_TUNNEL }

    /** The router's policy this policy uses at a router of the group. */
    fun routerPolicyFor(group: String): String = groupPolicies[group] ?: routerPolicy

    /** Every router policy this policy names anywhere. */
    val routerPolicyNames: Set<String> get() = (groupPolicies.values + routerPolicy).filter { it.isNotEmpty() }.toSet()

    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("name", name)
        put("enabled", enabled)
        if (action.isNotEmpty()) put("action", action)
        if (tunnels.isNotEmpty()) put("tunnels", JSONArray(tunnels))
        if (routerPolicy.isNotEmpty()) put("router_policy", routerPolicy)
        if (groupPolicies.isNotEmpty()) {
            put("router_policies", JSONObject().also { m -> groupPolicies.forEach { (g, n) -> m.put(g, n) } })
        }
        if (killSwitch) put("kill_switch", true)
        if (apps.isNotEmpty()) put("apps", JSONArray(apps))
        if (excludeApps.isNotEmpty()) put("exclude_apps", JSONArray(excludeApps))
        if (domains.isNotEmpty()) put("domains", JSONArray(domains))
        if (asns.isNotEmpty()) put("asns", JSONArray(asns))
        if (cidrs.isNotEmpty()) put("cidrs", JSONArray(cidrs))
        if (lists.isNotEmpty()) put("lists", JSONArray(lists))
    }

    companion object {
        fun from(o: JSONObject) = Policy(
            id = o.optInt("id"),
            name = o.optString("name"),
            enabled = o.optBoolean("enabled"),
            action = o.optString("action"),
            tunnels = o.strings("tunnels"),
            routerPolicy = o.optString("router_policy"),
            groupPolicies = o.optJSONObject("router_policies")?.let { m -> m.keys().asSequence().associateWith { m.optString(it) } } ?: emptyMap(),
            killSwitch = o.optBoolean("kill_switch"),
            apps = o.strings("apps"),
            excludeApps = o.strings("exclude_apps"),
            domains = o.strings("domains"),
            asns = o.ints("asns"),
            cidrs = o.strings("cidrs"),
            lists = o.strings("lists"),
        )
    }
}

/** A saved router of connected mode. Nothing secret: only its public key. */
data class RouterLink(
    val key: String,
    val name: String = "",
    val port: Int = 0,
    /** The router's one group (Home, Office, ...): policies can pick a router policy per group. */
    val group: String = "",
    val tags: List<String> = emptyList(),
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("key", key)
        if (name.isNotEmpty()) put("name", name)
        if (port != 0) put("port", port)
        if (group.isNotEmpty()) put("group", group)
        if (tags.isNotEmpty()) put("tags", JSONArray(tags))
    }

    companion object {
        fun from(o: JSONObject) = RouterLink(o.optString("key"), o.optString("name"), o.optInt("port"), o.optString("group"), o.strings("tags"))
    }
}

/** The group a router saved by an older version gets (the core's config.OldRouterGroup). */
const val OLD_ROUTER_GROUP = "Home"

data class Config(
    val version: Int = 1,
    val mode: String = MODE_ISOLATED,
    val tunnels: List<Tunnel> = emptyList(),
    val policies: List<Policy> = emptyList(),
    /** Rule lists are kept as they came: this app does not edit them yet. */
    val ruleLists: String = "[]",
    /** The saved routers of connected mode. */
    val routers: List<RouterLink> = emptyList(),
    /** Where a router that is not saved yet is looked for (0: the default port). */
    val routerPort: Int = 0,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("version", version)
        put("mode", mode)
        put("tunnels", JSONArray().also { a -> tunnels.forEach { a.put(it.toJson()) } })
        put("policies", JSONArray().also { a -> policies.forEach { a.put(it.toJson()) } })
        put("rule_lists", JSONArray(ruleLists))
        if (routers.isNotEmpty()) put("routers", JSONArray().also { a -> routers.forEach { a.put(it.toJson()) } })
        if (routerPort != 0) put("router_port", routerPort)
    }

    fun tunnel(id: String): Tunnel? = tunnels.firstOrNull { it.id == id }

    fun savedRouter(key: String): RouterLink? = routers.firstOrNull { it.key == key }

    /** The groups of the saved routers, in the order they were saved. */
    val routerGroups: List<String> get() = routers.map { it.group }.filter { it.isNotEmpty() }.distinct()

    /** A policy with the kill switch on, as new policies start. */
    fun newPolicy(): Policy = Policy(
        id = (policies.maxOfOrNull { it.id } ?: 0) + 1,
        name = "",
        killSwitch = true,
    )

    /** An id for a new tunnel, from its name: lower case letters, digits and dashes. */
    fun newTunnelId(name: String): String {
        val base = name.lowercase().map { if (it in 'a'..'z' || it in '0'..'9') it else '-' }
            .joinToString("").trim('-').replace(Regex("-+"), "-").take(24).ifEmpty { "tunnel" }
        if (tunnel(base) == null) return base
        var n = 2
        while (tunnel("$base-$n") != null) n++
        return "$base-$n"
    }

    companion object {
        fun parse(text: String): Config {
            val o = JSONObject(text)
            // "router" is the one saved router of older versions; the
            // core moves it into "routers" the same way.
            val old = o.optJSONObject("router")?.let(RouterLink::from)
            var routers = o.objects("routers").map(RouterLink::from)
            if (old != null && old.key.isNotEmpty() && routers.none { it.key == old.key }) {
                routers = routers + old.copy(group = old.group.ifEmpty { OLD_ROUTER_GROUP })
            }
            return Config(
                version = o.optInt("version", 1),
                mode = o.optString("mode", MODE_ISOLATED),
                tunnels = o.objects("tunnels").map(Tunnel::from),
                policies = o.objects("policies").map(Policy::from),
                ruleLists = (o.optJSONArray("rule_lists") ?: JSONArray()).toString(),
                routers = routers,
                routerPort = o.optInt("router_port").takeIf { it != 0 } ?: (old?.port ?: 0),
            )
        }
    }
}

data class TunnelStatus(
    val id: String,
    val name: String,
    val type: String,
    val running: Boolean,
    val error: String,
    val lastHandshake: String,
    val rx: Long,
    val tx: Long,
)

data class RouterPolicy(val id: Int, val name: String, val tag: Int, val tunnels: List<String>, val restricted: Boolean)

data class HomeStatus(
    val state: String = "off",
    val router: String = "",
    val key: String = "",
    /** The saved router's name and group, when this network's router is one. */
    val name: String = "",
    val group: String = "",
    val fingerprint: String = "",
    val version: String = "",
    val policies: List<RouterPolicy> = emptyList(),
    val marking: String = "",
    val missing: List<String> = emptyList(),
    val error: String = "",
)

data class Stats(val direct: Long = 0, val tunnel: Long = 0, val blocked: Long = 0, val failed: Long = 0, val dns: Long = 0)

data class Status(
    val version: String = "",
    val running: Boolean = false,
    val mode: String = MODE_ISOLATED,
    val iface: String = "",
    val tunnels: List<TunnelStatus> = emptyList(),
    val home: HomeStatus = HomeStatus(),
    val openvpn: Boolean = false,
    val stats: Stats = Stats(),
    val unsupported: List<String> = emptyList(),
) {
    companion object {
        fun parse(text: String): Status {
            val o = JSONObject(text)
            val h = o.optJSONObject("home") ?: JSONObject()
            val s = o.optJSONObject("stats") ?: JSONObject()
            return Status(
                version = o.optString("version"),
                // A helper from before "running" existed is always running.
                running = o.optBoolean("running", true),
                mode = o.optString("mode", MODE_ISOLATED),
                iface = o.optString("interface"),
                tunnels = o.objects("tunnels").map {
                    TunnelStatus(
                        id = it.optString("id"),
                        name = it.optString("name"),
                        type = it.optString("type"),
                        running = it.optBoolean("running"),
                        error = it.optString("error"),
                        lastHandshake = it.optString("last_handshake"),
                        rx = it.optLong("rx"),
                        tx = it.optLong("tx"),
                    )
                },
                home = HomeStatus(
                    state = h.optString("state", "off"),
                    router = h.optString("router"),
                    key = h.optString("key"),
                    name = h.optString("name"),
                    group = h.optString("group"),
                    fingerprint = h.optString("fingerprint"),
                    version = h.optString("version"),
                    policies = h.objects("policies").map {
                        RouterPolicy(it.optInt("id"), it.optString("name"), it.optInt("tag"), it.strings("tunnels"), it.optBoolean("restricted"))
                    },
                    marking = h.optString("marking"),
                    missing = h.strings("missing"),
                    error = h.optString("error"),
                ),
                openvpn = o.optBoolean("openvpn"),
                stats = Stats(s.optLong("Direct"), s.optLong("Tunnel"), s.optLong("Blocked"), s.optLong("Failed"), s.optLong("DNS")),
                unsupported = o.strings("unsupported"),
            )
        }
    }
}

data class Record(
    val time: String,
    val network: String,
    /** The app's package name, "" when the system could not tell. */
    val app: String,
    val dst: String,
    val name: String,
    val action: String,
    val policyName: String,
    val via: String,
    val error: String,
    /** What matched: "app", "domain", "cidr", "leak:quic", ... ("" when nothing did). */
    val rule: String = "",
    /** The policy's tunnels, in order (ids). */
    val tunnels: List<String> = emptyList(),
    val killSwitch: Boolean = false,
) {
    companion object {
        /** The newest first. The body is `null` when there are none. */
        fun parseList(text: String): List<Record> {
            val t = text.trim()
            if (t.isEmpty() || t == "null") return emptyList()
            val a = JSONArray(t)
            val out = ArrayList<Record>(a.length())
            for (i in 0 until a.length()) {
                val o = a.optJSONObject(i) ?: continue
                val app = o.optJSONObject("app") ?: JSONObject()
                val v = o.optJSONObject("verdict") ?: JSONObject()
                out += Record(
                    time = o.optString("time"),
                    network = o.optString("network"),
                    app = app.optString("id").ifEmpty { app.optString("path") },
                    dst = o.optString("dst"),
                    name = o.optString("name"),
                    action = v.optString("action"),
                    policyName = v.optString("policy_name"),
                    via = o.optString("via"),
                    error = o.optString("error"),
                    rule = v.optString("rule"),
                    tunnels = v.strings("tunnels"),
                    killSwitch = v.optBoolean("kill_switch"),
                )
            }
            return out
        }
    }
}

/** The message of an error answer ({"error": "..."}), or the text itself. */
fun apiError(body: String): String = try {
    JSONObject(body).optString("error").ifEmpty { body }
} catch (e: Exception) {
    body
}

// org.json: optString gives "null" for an explicit null only through
// opt(); isNull guards the lists Go writes as null.

internal fun JSONObject.strings(key: String): List<String> {
    val a = optJSONArray(key) ?: return emptyList()
    return List(a.length()) { a.optString(it) }
}

internal fun JSONObject.ints(key: String): List<Int> {
    val a = optJSONArray(key) ?: return emptyList()
    return List(a.length()) { a.optInt(it) }
}

internal fun JSONObject.objects(key: String): List<JSONObject> {
    val a = optJSONArray(key) ?: return emptyList()
    return (0 until a.length()).mapNotNull { a.optJSONObject(it) }
}

/** "wireguard" for a wg-quick file, "openvpn" for anything else. */
fun tunnelTypeOf(conf: String): String =
    if (Regex("(?im)^\\s*\\[Interface]").containsMatchIn(conf)) TYPE_WIREGUARD else TYPE_OPENVPN

/** An OpenVPN profile with a bare `auth-user-pass` asks for a user name and password. */
fun asksForSignIn(conf: String): Boolean =
    Regex("(?im)^\\s*auth-user-pass\\s*$").containsMatchIn(conf)

/** App rule for an Android app: the core's `id:` form. */
fun appRule(packageName: String): String = "id:$packageName"

/** The package name of an `id:` rule, null for the other forms. */
fun packageOfRule(rule: String): String? {
    val r = rule.trim()
    return if (r.startsWith("id:", ignoreCase = true)) r.substring(3).trim() else null
}

fun bytesText(n: Long): String = when {
    n >= 1L shl 30 -> String.format(java.util.Locale.US, "%.1f GB", n / (1L shl 30).toDouble())
    n >= 1L shl 20 -> String.format(java.util.Locale.US, "%.1f MB", n / (1L shl 20).toDouble())
    n >= 1L shl 10 -> String.format(java.util.Locale.US, "%.0f KB", n / (1L shl 10).toDouble())
    else -> "$n B"
}
