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
/** A record's verdict: the policy hands the connection to the router's policy (at a saved router). */
const val ACTION_ROUTER = "router"

const val TYPE_WIREGUARD = "wireguard"
const val TYPE_OPENVPN = "openvpn"
const val TYPE_SNAKEY = "snakey"

data class Tunnel(
    val id: String,
    val name: String,
    val type: String,
    val enabled: Boolean = true,
    val conf: String = "",
    val username: String = "",
    val password: String = "",
    /** Connects straight to the furthest snakey server behind this one that allows it. */
    val fastHop: Boolean = false,
    val rest: Map<String, String> = emptyMap(),
) {
    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        put("id", id)
        put("name", name)
        put("type", type)
        put("enabled", enabled)
        put("conf", conf)
        if (username.isNotEmpty()) put("username", username)
        if (password.isNotEmpty()) put("password", password)
        if (fastHop) put("fast_hop", true)
    }

    companion object {
        private val known = setOf("id", "name", "type", "enabled", "conf", "username", "password", "fast_hop")

        fun from(o: JSONObject) = Tunnel(
            id = o.optString("id"),
            name = o.optString("name"),
            type = o.optString("type"),
            enabled = o.optBoolean("enabled"),
            conf = o.optString("conf"),
            username = o.optString("username"),
            password = o.optString("password"),
            fastHop = o.optBoolean("fast_hop"),
            rest = o.rest(known),
        )
    }
}

const val ACTION_VIA = "via"
const val PLACE_ROUTER_POLICY = "router_policy"
const val PLACE_ROUTER_DECIDES = "router_decides"
const val FALLBACK_TUNNELS = "tunnels"
const val FALLBACK_BLOCK = "block"
const val LEAK_IPV6_TUNNEL = "tunnel"
const val LEAK_IPV6_BLOCK = "block"
const val DNS_ANNOUNCED = "announced"
const val BLOCK_POLICY = "policy"
const val BLOCK_ALWAYS = "always"
const val BLOCK_NEVER = "never"

// What the core writes and this app does not know yet is kept as it
// came (key -> JSON text) and written back, so a newer core's settings
// survive being saved by this app.
internal fun JSONObject.rest(known: Set<String>): Map<String, String> =
    keys().asSequence().filter { it !in known }.associateWith { k -> JSONObject().put("v", get(k)).toString() }

internal fun JSONObject.putRest(rest: Map<String, String>) {
    rest.forEach { (k, v) -> put(k, JSONObject(v).get("v")) }
}

/** A switch that may be left unset (null: the level above decides). */
private fun JSONObject.optBool(key: String): Boolean? = if (has(key) && !isNull(key)) optBoolean(key) else null

/**
 * What a policy does at one place (the core's config.Place). At a saved
 * router the action may also be PLACE_ROUTER_POLICY (that router's
 * policy routerPolicy carries the connections, over its tunnel
 * routerTunnel when one was picked) or PLACE_ROUTER_DECIDES;
 * "" there means: as the policy says for other known routers.
 */
data class Place(
    val action: String = "",
    val via: String = "",
    val routerPolicy: String = "",
    val routerTunnel: String = "",
    val rest: Map<String, String> = emptyMap(),
) {
    val isSet: Boolean get() = action.isNotEmpty()

    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        if (action.isNotEmpty()) put("action", action)
        if (action == ACTION_VIA && via.isNotEmpty()) put("via", via)
        if (action == PLACE_ROUTER_POLICY && routerPolicy.isNotEmpty()) put("router_policy", routerPolicy)
        if (action == PLACE_ROUTER_POLICY && routerTunnel.isNotEmpty()) put("router_tunnel", routerTunnel)
    }

    companion object {
        private val known = setOf("action", "via", "router_policy", "router_tunnel")

        fun from(o: JSONObject?): Place {
            if (o == null) return Place()
            val action = o.optString("action")
            return Place(
                action,
                if (action == ACTION_VIA) o.optString("via") else "",
                if (action == PLACE_ROUTER_POLICY) o.optString("router_policy") else "",
                if (action == PLACE_ROUTER_POLICY) o.optString("router_tunnel") else "",
                o.rest(known),
            )
        }
    }
}

/**
 * Leak protection (the core's config.Leak). Every field may be unset:
 * a policy's unset field takes its folder's, then the global one.
 */
data class Leak(
    /** An address, DNS_ANNOUNCED (the tunnel's own resolver, said explicitly) or "" (unset). */
    val dnsServer: String = "",
    val blockDot: Boolean? = null,
    val blockDoh: Boolean? = null,
    val blockQuic: Boolean? = null,
    /** LEAK_IPV6_TUNNEL, LEAK_IPV6_BLOCK or "" (unset). */
    val ipv6: String = "",
    /**
     * blockDot / blockDoh was chosen for this policy or folder, so it wins over the device-wide mode
     * too. Without it "block for all" and "allow for all" win over the value.
     */
    val ownDot: Boolean = false,
    val ownDoh: Boolean = false,
    /** Whether browsers are asked to use ordinary DNS, for this policy's lookups; null: as the level above. */
    val dohCanary: Boolean? = null,
    /**
     * How dnsServer is asked: DnsChoice.TLS, DnsChoice.HTTPS or "" (not encrypted), the name on its
     * certificate and the path of DNS over HTTPS ("": the usual ones). They belong to dnsServer: they
     * are set beside it only. See DnsChoice.
     */
    val dnsProtocol: String = "",
    val dnsTlsName: String = "",
    val dnsDohPath: String = "",
    /** Calls (WebRTC) an app begins while it uses the policy's sites go the policy's way too. */
    val webRtc: Boolean? = null,
    val rest: Map<String, String> = emptyMap(),
) {
    val isEmpty: Boolean get() = this == Leak()

    /** The person's choice for this policy or folder: it wins over the device-wide setting. */
    fun choosingDot(on: Boolean?) = copy(blockDot = on, ownDot = on != null)

    fun choosingDoh(on: Boolean?) = copy(blockDoh = on, ownDoh = on != null)

    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        if (dnsServer.isNotEmpty()) put("dns_server", dnsServer)
        blockDot?.let { put("block_dot", it) }
        blockDoh?.let { put("block_doh", it) }
        blockQuic?.let { put("block_quic", it) }
        if (ipv6.isNotEmpty()) put("ipv6", ipv6)
        if (ownDot) put("own_dot", true)
        if (ownDoh) put("own_doh", true)
        dohCanary?.let { put("doh_canary", it) }
        if (dnsProtocol.isNotEmpty()) put("dns_protocol", dnsProtocol)
        if (dnsTlsName.isNotEmpty()) put("dns_tls_name", dnsTlsName)
        if (dnsDohPath.isNotEmpty()) put("dns_doh_path", dnsDohPath)
        webRtc?.let { put("webrtc", it) }
    }

    /** This on top of base: the set fields win (the core's Leak.Over). */
    fun over(base: Leak) = Leak(
        dnsServer.ifEmpty { base.dnsServer },
        blockDot ?: base.blockDot,
        blockDoh ?: base.blockDoh,
        blockQuic ?: base.blockQuic,
        ipv6.ifEmpty { base.ipv6 },
        ownDot = if (blockDot != null) ownDot else base.ownDot,
        ownDoh = if (blockDoh != null) ownDoh else base.ownDoh,
        dohCanary = dohCanary ?: base.dohCanary,
        dnsProtocol = if (dnsServer.isNotEmpty()) dnsProtocol else base.dnsProtocol,
        dnsTlsName = if (dnsServer.isNotEmpty()) dnsTlsName else base.dnsTlsName,
        dnsDohPath = if (dnsServer.isNotEmpty()) dnsDohPath else base.dnsDohPath,
        webRtc = webRtc ?: base.webRtc,
    )

    companion object {
        private val known = setOf(
            "dns_server", "block_dot", "block_doh", "block_quic", "ipv6", "own_dot", "own_doh", "doh_canary",
            "dns_protocol", "dns_tls_name", "dns_doh_path", "webrtc",
        )

        fun from(o: JSONObject?) = if (o == null) Leak() else Leak(
            o.optString("dns_server"), o.optBool("block_dot"), o.optBool("block_doh"), o.optBool("block_quic"), o.optString("ipv6"),
            o.optBoolean("own_dot"), o.optBoolean("own_doh"), o.optBool("doh_canary"),
            o.optString("dns_protocol"), o.optString("dns_tls_name"), o.optString("dns_doh_path"), o.optBool("webrtc"), o.rest(known),
        )
    }
}

/** What the global settings and a folder give the policies under them (config.Settings). */
data class Settings(
    val tunnels: List<String> = emptyList(),
    val killSwitch: Boolean? = null,
    val leak: Leak = Leak(),
    val rest: Map<String, String> = emptyMap(),
) {
    fun writeTo(o: JSONObject) {
        o.putRest(rest)
        if (tunnels.isNotEmpty()) o.put("tunnels", JSONArray(tunnels))
        killSwitch?.let { o.put("kill_switch", it) }
        if (!leak.isEmpty) o.put("leak", leak.toJson())
    }

    val isEmpty: Boolean get() = this == Settings()

    companion object {
        private val known = setOf("tunnels", "kill_switch", "leak")

        /** others: what else o holds that is known. */
        fun from(o: JSONObject?, others: Set<String> = emptySet()) =
            if (o == null) Settings() else Settings(o.strings("tunnels"), o.optBool("kill_switch"), Leak.from(o.optJSONObject("leak")), o.rest(known + others))
    }
}

/** A folder of the policy list: settings for its policies, and one switch to turn them all off. */
data class Folder(
    val name: String,
    val off: Boolean = false,
    val settings: Settings = Settings(),
    /** The folder this one is in ("": the top level). */
    val parent: String = "",
    /** For a folder with no policies at any depth: how many policies come before it in the list. */
    val at: Int? = null,
    /** The folder of the policies that follow a router: it holds those and nothing else (Follow.kt). */
    val from: Origin? = null,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        settings.writeTo(this)
        put("name", name)
        if (off) put("off", true)
        if (parent.isNotEmpty()) put("parent", parent)
        at?.let { put("at", it) }
        from?.let { put("from", it.toJson()) }
    }

    companion object {
        private val known = setOf("name", "off", "parent", "at", "from")

        fun from(o: JSONObject) = Folder(
            o.optString("name"), o.optBoolean("off"), Settings.from(o, known),
            parent = if (o.isNull("parent")) "" else o.optString("parent"),
            at = if (o.has("at") && !o.isNull("at")) o.optInt("at") else null,
            from = Origin.of(o),
        )
    }
}

data class Policy(
    val id: Int,
    val name: String,
    val enabled: Boolean = true,
    /** Away from saved routers: "" (tunnel), ACTION_VIA, ACTION_DIRECT or ACTION_BLOCK. */
    val action: String = "",
    /** The saved router's key when action is ACTION_VIA. */
    val via: String = "",
    /** FALLBACK_TUNNELS ("" too) or FALLBACK_BLOCK: while the router's tunnel is not usable. */
    val viaFallback: String = "",
    /** On a saved router's network, by the router's key. */
    val atRouters: Map<String, Place> = emptyMap(),
    /** At saved routers not in atRouters (unset: the router decides for tunnel policies). */
    val otherRouters: Place = Place(),
    /** The device's own tunnels, in priority order (ids). Empty: the folder's, then the global list. */
    val tunnels: List<String> = emptyList(),
    /** Older form of atRouters; the core moves it once a router is saved. Kept as it came. */
    val routerPolicy: String = "",
    val groupPolicies: Map<String, String> = emptyMap(),
    /** null: as the folder, then the global settings say. */
    val killSwitch: Boolean? = null,
    val apps: List<String> = emptyList(),
    val excludeApps: List<String> = emptyList(),
    val domains: List<String> = emptyList(),
    /** Up to 32 bits without a sign (RFC 6793), so more than an Int holds. */
    val asns: List<Long> = emptyList(),
    val cidrs: List<String> = emptyList(),
    val lists: List<String> = emptyList(),
    val leak: Leak = Leak(),
    /** Every destination of its apps (of every app when it names none) but the networks the device is on. The policy's own rules are not used meanwhile. */
    val allTraffic: Boolean = false,
    val folder: String = "",
    /** What blocked connections see: "" or "reject" (refused at once) or "pretend" (opened, never answered). See pretends. */
    val dropMode: String = "",
    /** How it chooses among its tunnels: "" in their order, "latency" the one that answers fastest, "speed" the one with the fastest downloads, "balanced" by both. See ordered. */
    val selection: String = "",
    /** The country its tunnels must come out in, a code of two letters ("" any). */
    val country: String = "",
    /** With allTraffic, its rules are used all the same, but only to block sites or leave them out (a router's). */
    val allTrafficRules: Boolean = false,
    /** The router it follows (null: this device's own policy). */
    val from: Origin? = null,
    /** The rules of its MITM tab: what Snake opens of the connections it takes while HTTPS interception is on. Empty for one with one text (isOneText). */
    val mitm: List<String> = emptyList(),
    /** Its content rules, which that tab has too. */
    val content: List<ContentRule> = emptyList(),
    /** The MITM rule lists it uses, by name: their rules count like the ones above. */
    val mitmLists: List<String> = emptyList(),
    /** Snake also opens the sites of its other rules that need interception (NeededSite). */
    val mitmAuto: Boolean = false,
    /** All of these came from elsewhere: not used until the person says so. */
    val mitmHeld: Boolean = false,
    /** The exit it goes to (Exits.kt), where the running profile names no other. "": it goes by its own settings above. */
    val exit: String = "",
    val rest: Map<String, String> = emptyMap(),
) {
    /** What can be read of rules in version 2; null in version 1. Read once, because they can be long. */
    val hissLines: HissLines? by lazy { if (isHiss) HissLines(domains) else null }

    /** Blocked connections stay silent. */
    val pretends: Boolean get() = dropMode == "pretend"

    fun pretending(on: Boolean) = copy(dropMode = if (on) "pretend" else "")

    /** It goes by the order of its tunnels, not by what they measure. */
    val ordered: Boolean get() = selection.isEmpty() || selection == "priority"

    val effectiveAction: String get() = action.ifEmpty { ACTION_TUNNEL }

    /** The router's policy this policy uses at a router of the group (older form). */
    fun routerPolicyFor(group: String): String = groupPolicies[group] ?: routerPolicy

    /** Every router policy this policy names anywhere. */
    val routerPolicyNames: Set<String>
        get() = (groupPolicies.values + routerPolicy + otherRouters.routerPolicy + atRouters.values.map { it.routerPolicy })
            .filter { it.isNotEmpty() }.toSet()

    /** The router policy named for the router with this key, "" when none. */
    fun routerPolicyAt(key: String, group: String): String {
        val pl = atRouters[key]?.takeIf { it.isSet } ?: otherRouters
        return when {
            pl.action == PLACE_ROUTER_POLICY -> pl.routerPolicy
            pl.isSet -> ""
            else -> routerPolicyFor(group)
        }
    }

    /**
     * What the policy does on the network of the saved router with this
     * key (the core's Config.PlaceOf): its choice for that router, else
     * the one for other routers; unset, direct, block and via policies
     * do as away. Tunnel policies leave it to the router in connected mode
     * and keep the device's own tunnels alone (mode: Config.mode). Handing
     * connections to the router whose network it is: the router decides.
     */
    fun placeAt(key: String, mode: String): Place {
        var pl = atRouters[key] ?: Place()
        if (!pl.isSet) pl = otherRouters
        if (!pl.isSet && action.isNotEmpty() && action != ACTION_TUNNEL) pl = Place(action, via)
        if (!pl.isSet && mode != MODE_CONNECTED) return Place(ACTION_TUNNEL)
        if (!pl.isSet || (pl.action == ACTION_VIA && pl.via == key)) return Place(PLACE_ROUTER_DECIDES)
        return pl
    }

    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        put("id", id)
        put("name", name)
        put("enabled", enabled)
        if (action.isNotEmpty()) put("action", action)
        if (action == ACTION_VIA && via.isNotEmpty()) put("via", via)
        if (action == ACTION_VIA && viaFallback.isNotEmpty()) put("via_fallback", viaFallback)
        val at = atRouters.filterValues { it.isSet }
        if (at.isNotEmpty()) put("at_routers", JSONObject().also { m -> at.forEach { (k, pl) -> m.put(k, pl.toJson()) } })
        if (otherRouters.isSet) put("other_routers", otherRouters.toJson())
        if (tunnels.isNotEmpty()) put("tunnels", JSONArray(tunnels))
        if (routerPolicy.isNotEmpty()) put("router_policy", routerPolicy)
        if (groupPolicies.isNotEmpty()) {
            put("router_policies", JSONObject().also { m -> groupPolicies.forEach { (g, n) -> m.put(g, n) } })
        }
        killSwitch?.let { put("kill_switch", it) }
        if (apps.isNotEmpty()) put("apps", JSONArray(apps))
        if (excludeApps.isNotEmpty()) put("exclude_apps", JSONArray(excludeApps))
        if (domains.isNotEmpty()) put("domains", JSONArray(domains))
        if (asns.isNotEmpty()) put("asns", JSONArray(asns))
        if (cidrs.isNotEmpty()) put("cidrs", JSONArray(cidrs))
        if (lists.isNotEmpty()) put("lists", JSONArray(lists))
        if (!leak.isEmpty) put("leak", leak.toJson())
        if (allTraffic) put("all_traffic", true)
        if (folder.isNotEmpty()) put("folder", folder)
        if (dropMode.isNotEmpty()) put("drop_mode", dropMode)
        if (selection.isNotEmpty()) put("selection", selection)
        if (country.isNotEmpty()) put("expected_country", country)
        if (allTrafficRules) put("all_traffic_rules", true)
        from?.let { put("from", it.toJson()) }
        // Also when they are empty: without the field the core keeps the rules.
        put("mitm", JSONArray(mitm))
        put("content", JSONArray().also { a -> content.forEach { a.put(it.toJson()) } })
        put("mitm_lists", JSONArray(mitmLists))
        put("mitm_auto", mitmAuto)
        // A rule list can have MITM rules too, in version 2.1. Without any the core takes it away.
        if (mitmHeld && (hasMitm || mitm.isNotEmpty() || mitmAuto || isHiss && lists.isNotEmpty())) put("mitm_held", true)
        if (exit.isNotEmpty()) put("exit", exit)
    }

    companion object {
        private val known = setOf(
            "id", "name", "enabled", "action", "via", "via_fallback", "at_routers", "other_routers", "tunnels", "router_policy",
            "router_policies", "kill_switch", "apps", "exclude_apps", "domains", "asns", "cidrs", "lists", "leak", "all_traffic", "folder", "drop_mode", "selection",
            "expected_country", "all_traffic_rules", "from", "mitm", "content", "mitm_lists", "mitm_auto", "mitm_held", "exit",
        )

        fun from(o: JSONObject) = Policy(
            id = o.optInt("id"),
            name = o.optString("name"),
            enabled = o.optBoolean("enabled"),
            action = o.optString("action"),
            via = o.optString("via"),
            viaFallback = o.optString("via_fallback"),
            atRouters = o.optJSONObject("at_routers")?.let { m -> m.keys().asSequence().associateWith { Place.from(m.optJSONObject(it)) } } ?: emptyMap(),
            otherRouters = Place.from(o.optJSONObject("other_routers")),
            tunnels = o.strings("tunnels"),
            routerPolicy = o.optString("router_policy"),
            groupPolicies = o.optJSONObject("router_policies")?.let { m -> m.keys().asSequence().associateWith { m.optString(it) } } ?: emptyMap(),
            killSwitch = o.optBool("kill_switch"),
            apps = o.strings("apps"),
            excludeApps = o.strings("exclude_apps"),
            domains = o.strings("domains"),
            asns = o.longs("asns"),
            cidrs = o.strings("cidrs"),
            lists = o.strings("lists"),
            leak = Leak.from(o.optJSONObject("leak")),
            allTraffic = o.optBoolean("all_traffic"),
            folder = o.optString("folder"),
            dropMode = o.optString("drop_mode"),
            selection = o.optString("selection"),
            country = o.optString("expected_country"),
            allTrafficRules = o.optBoolean("all_traffic_rules"),
            from = Origin.of(o),
            mitm = o.strings("mitm"),
            content = o.objects("content").map(ContentRule::from),
            mitmLists = o.strings("mitm_lists"),
            mitmAuto = o.optBoolean("mitm_auto"),
            mitmHeld = o.optBoolean("mitm_held"),
            exit = o.optString("exit"),
            rest = o.rest(known),
        )
    }
}

/** The kinds of rule a policy's one rule list holds. */
enum class RuleKind(private val words: String) {
    App(mark("App")),
    ExcludedApp(mark("Excluded app")),
    Site(mark("Site")),
    Asn(mark("Network (AS number)")),
    Range(mark("Address range")),
    RuleList(mark("Rule list"));

    val label: String get() = tr(words)
}

/** One row of a policy's rule list: an app rule, a name, an AS number, a range or a rule list's name. */
data class Rule(val kind: RuleKind, val value: String)

/** Everything a policy matches by, as one list: apps first, as the core checks them first. */
val Policy.rules: List<Rule>
    get() = apps.map { Rule(RuleKind.App, it) } +
        excludeApps.map { Rule(RuleKind.ExcludedApp, it) } +
        (if (isHiss) hissRules(domains) else domains).map { Rule(RuleKind.Site, it) } +
        asns.map { Rule(RuleKind.Asn, it.toString()) } +
        cidrs.map { Rule(RuleKind.Range, it) } +
        lists.map { Rule(RuleKind.RuleList, it) }

/** The policy with one more rule; a rule it has already changes nothing. */
fun Policy.with(r: Rule): Policy = when (r.kind) {
    RuleKind.App -> copy(apps = (apps + r.value).distinct(), excludeApps = excludeApps - r.value)
    RuleKind.ExcludedApp -> copy(excludeApps = (excludeApps + r.value).distinct(), apps = apps - r.value)
    RuleKind.Site -> if (r.value in domains) this else copy(domains = domains + r.value)
    RuleKind.Asn -> networkNumber(r.value)?.let { copy(asns = (asns + it).distinct()) } ?: this
    RuleKind.Range -> copy(cidrs = (cidrs + r.value).distinct())
    RuleKind.RuleList -> copy(lists = (lists + r.value).distinct())
}

fun Policy.without(r: Rule): Policy = when (r.kind) {
    RuleKind.App -> copy(apps = apps - r.value)
    RuleKind.ExcludedApp -> copy(excludeApps = excludeApps - r.value)
    RuleKind.Site -> copy(domains = domains - r.value)
    RuleKind.Asn -> copy(asns = asns.filter { it.toString() != r.value })
    RuleKind.Range -> copy(cidrs = cidrs - r.value)
    RuleKind.RuleList -> copy(lists = lists - r.value)
}

/** The number of a network; null when it cannot be one. */
internal fun networkNumber(digits: String): Long? = digits.toLongOrNull()?.takeIf { it in 1..0xFFFFFFFFL }

private val asnForm = Regex("^(?:[Aa][Ss])?\\s*(\\d{1,10})$")
private val v4Form = Regex("^\\d{1,3}(\\.\\d{1,3}){3}(/\\d{1,2})?$")
private val v6Form = Regex("^[0-9a-fA-F:.]*:[0-9a-fA-F:.]*:[0-9a-fA-F:.]*(/\\d{1,3})?$")

/**
 * The rule a typed line means: "AS13335" or "13335" an AS number,
 * "203.0.113.0/24" or "2001:db8::/32" (or one address) a range, anything
 * else a name in the router's rule format. null for an empty line.
 */
fun typedRule(text: String): Rule? {
    val t = text.trim()
    if (t.isEmpty()) return null
    // Apps by where they are installed (the core's folder:, exact: and
    // where: app rules), and any app rule written out with app: in
    // front; "!" or "!app:" excludes those apps.
    val not = t.startsWith("!")
    val body = t.removePrefix("!").trim()
    val named = body.startsWith("app:", ignoreCase = true)
    val rule = if (named) body.substring(4).trim() else body
    if (named || locationOf(rule) != null) {
        return if (rule.isEmpty()) null else Rule(if (not) RuleKind.ExcludedApp else RuleKind.App, rule)
    }
    asnForm.matchEntire(t)?.let { m -> return networkNumber(m.groupValues[1])?.let { Rule(RuleKind.Asn, it.toString()) } }
    if (v4Form.matches(t) || v6Form.matches(t)) return Rule(RuleKind.Range, t)
    return Rule(RuleKind.Site, t)
}

/**
 * For an app rule by file location, how it reads the path: "folder"
 * (every app installed inside it), "exact" (that file) or "where" (a
 * pattern over the whole path). null for the other app rules.
 */
fun locationOf(appRule: String): String? {
    val r = appRule.trim().lowercase()
    return listOf("folder", "exact", "where").firstOrNull { r.startsWith("$it:") }
}

/**
 * What the service tells the core about a connection's app: the
 * package name, then a tab and the path of its base APK when the
 * system gives one. Rules by file location match that path.
 */
fun appAnswer(packageName: String, apkPath: String?): String =
    if (apkPath.isNullOrEmpty() || !apkPath.startsWith("/")) packageName else "$packageName\t$apkPath"

/**
 * Config without a saved router: the router, every policy's choice for it
 * and the profiles' links to it go. (The core refuses settings that name a
 * router not saved.)
 *
 * What went through the router uses the policy's tunnels now. Without any
 * it is blocked if it was not to leave without a tunnel, else it goes out
 * directly: as it did while the router could not be reached.
 */
fun Config.forgetRouter(key: String): Config = copy(
    routers = routers.filter { it.key != key },
    policies = policies.map { withoutRouter(it, key) },
    profiles = profiles.map { it.copy(routers = it.routers - key) },
).stopFollowing(key, remove = false).takeRouterFromExits(key)

private fun Config.withoutRouter(policy: Policy, key: String): Policy {
    val tunnels = tunnelsOf(policy).isNotEmpty()
    val strict = killSwitchOf(policy) || policy.viaFallback == FALLBACK_BLOCK
    val instead = if (tunnels) ACTION_TUNNEL else if (strict) ACTION_BLOCK else ACTION_DIRECT
    fun through(pl: Place) = pl.action == ACTION_VIA && pl.via == key
    val away = policy.action == ACTION_VIA && policy.via == key
    val changed = away || through(policy.otherRouters) || policy.atRouters.any { (k, pl) -> k != key && through(pl) }
    var p = policy.copy(
        action = if (!away) policy.action else if (tunnels) "" else instead,
        via = if (away) "" else policy.via,
        atRouters = policy.atRouters.filterKeys { it != key }.mapValues { (_, pl) -> if (through(pl)) Place(instead) else pl },
        otherRouters = when {
            through(policy.otherRouters) -> Place(instead)
            // It held at the other routers too, where a policy that uses
            // tunnels would leave it to them.
            away && tunnels && policy.otherRouters.action.isEmpty() -> Place(ACTION_TUNNEL)
            else -> policy.otherRouters
        },
        // "Block while the router cannot be reached" is the tunnels' kill switch now.
        killSwitch = if (changed && tunnels && policy.viaFallback == FALLBACK_BLOCK) true else policy.killSwitch,
    )
    val places = p.atRouters.values + p.otherRouters
    if (p.action != ACTION_VIA && places.none { it.action == ACTION_VIA }) p = p.copy(viaFallback = "")
    // The router's own policy was all that carried it, and the core
    // refuses a policy that has no way at all.
    if (p.effectiveAction == ACTION_TUNNEL && !tunnels && policy.atRouters[key]?.action == PLACE_ROUTER_POLICY &&
        places.none { it.action == PLACE_ROUTER_POLICY }
    ) {
        p = p.copy(action = instead, otherRouters = p.otherRouters.takeIf { it.action.isNotEmpty() } ?: Place(PLACE_ROUTER_DECIDES))
    }
    return p
}

/**
 * This config with what the router editor changes taken from draft: the
 * router's name, group, tags and tunnel.
 * Everything else stays as it is here, so a change made elsewhere while
 * the editor was open (a policy switched, a tunnel added, the profile
 * picked) is kept. A router forgotten meanwhile stays forgotten.
 */
fun Config.withRouterFrom(draft: Config, key: String): Config {
    val d = draft.savedRouter(key) ?: return this
    if (savedRouter(key) == null) return this
    return copy(
        routers = routers.map { if (it.key == key) it.copy(name = d.name, group = d.group, tags = d.tags, tunnel = d.tunnel) else it },
    )
}

/**
 * This config with what the settings editor changes taken from draft:
 * where other lookups go, and encrypted DNS.
 * Everything else stays as it is here, and so do those of them that are
 * the same in base, which draft was made from.
 */
fun Config.withSettingsFrom(draft: Config, base: Config): Config {
    fun <T> pick(of: (Config) -> T): T = if (of(draft) != of(base)) of(draft) else of(this)
    return copy(
        otherDns = pick { it.otherDns },
        blockDot = pick { it.blockDot },
        blockDoh = pick { it.blockDoh },
        dohCanary = pick { it.dohCanary },
        sniffSni = pick { it.sniffSni },
    )
}

/** Config without a folder: its policies stay, outside any folder. */
fun Config.removeFolder(name: String): Config {
    // What was in it moves up one level, into the folder it was in.
    val up = folder(name)?.parent ?: ""
    return copy(
        folders = folders.filter { it.name != name }.map { if (it.parent == name) it.copy(parent = up) else it },
        policies = policies.map { if (it.folder == name) it.copy(folder = up) else it },
    )
}

/** Config with a folder renamed or changed; its policies follow the new name. */
fun Config.replaceFolder(old: String, new: Folder): Config = copy(
    folders = if (folders.any { it.name == old }) folders.map { if (it.name == old) new else it } else folders + new,
    policies = policies.map { if (old.isNotEmpty() && it.folder == old) it.copy(folder = new.name) else it },
).let { c ->
    // Folders inside it follow the new name too.
    if (old.isEmpty() || old == new.name) c else c.copy(folders = c.folders.map { if (it.parent == old) it.copy(parent = new.name) else it })
}

/**
 * The policy list as the app shows it: policies outside folders and
 * folders, each where its first policy stands in the order that decides.
 * Folders without a policy come last.
 */
sealed interface ListEntry {
    data class One(val policy: Policy, val number: Int) : ListEntry
    data class InFolder(val folder: Folder, val policies: List<Pair<Policy, Int>>) : ListEntry
}

fun Config.listEntries(): List<ListEntry> {
    val out = ArrayList<ListEntry>()
    val seen = HashSet<String>()
    policies.forEachIndexed { i, p ->
        val f = folder(p.folder)
        if (f == null) {
            out += ListEntry.One(p, i + 1)
        } else if (seen.add(f.name)) {
            out += ListEntry.InFolder(f, policies.withIndex().filter { it.value.folder == f.name }.map { it.value to it.index + 1 })
        }
    }
    folders.filter { it.name !in seen }.forEach { out += ListEntry.InFolder(it, emptyList()) }
    return out
}

/** Accents and the like, once a letter is taken apart. */
private val marks = Regex("\\p{Mn}+")

/** A saved router. Nothing secret: only its public key. */
data class RouterLink(
    val key: String,
    val name: String = "",
    val port: Int = 0,
    /** The router's one group (Home, Office, ...): a label that changes no routing. */
    val group: String = "",
    val tags: List<String> = emptyList(),
    /** This device's tunnel that ends at the router, for policies that go "via" it away from its network. */
    val tunnel: String = "",
    /** The names of the policies the router offered when the app last saw it. */
    val offered: List<String> = emptyList(),
    val rest: Map<String, String> = emptyMap(),
) {
    val label: String get() = name.ifEmpty { tr("Router {0}", key.take(6)) }

    /**
     * Whether the search field's text finds it: in its name, its group or a
     * tag, in small or large letters, with or without accents. Nothing typed
     * finds all.
     */
    fun matches(search: String): Boolean {
        val q = plain(search.trim())
        return q.isEmpty() || (listOf(label, group) + tags).any { q in plain(it) }
    }

    private fun plain(text: String) =
        java.text.Normalizer.normalize(text, java.text.Normalizer.Form.NFD).replace(marks, "").lowercase()

    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        put("key", key)
        if (name.isNotEmpty()) put("name", name)
        if (port != 0) put("port", port)
        if (group.isNotEmpty()) put("group", group)
        if (tags.isNotEmpty()) put("tags", JSONArray(tags))
        if (tunnel.isNotEmpty()) put("tunnel", tunnel)
        if (offered.isNotEmpty()) put("offered", JSONArray(offered))
    }

    companion object {
        private val known = setOf("key", "name", "port", "group", "tags", "tunnel", "offered")

        fun from(o: JSONObject) = RouterLink(
            o.optString("key"), o.optString("name"), o.optInt("port"), o.optString("group"), o.strings("tags"),
            o.optString("tunnel"), o.strings("offered"), o.rest(known),
        )
    }
}

/** The group a router saved by an older version gets (the core's config.OldRouterGroup). */
const val OLD_ROUTER_GROUP = "Home"

data class Config(
    val version: Int = 1,
    val mode: String = MODE_ISOLATED,
    val tunnels: List<Tunnel> = emptyList(),
    val policies: List<Policy> = emptyList(),
    /** Named sets of site rules that several policies can use. */
    val ruleLists: List<RuleList> = emptyList(),
    /** The same for the MITM tab. Always sent, also empty: the core keeps them when an app leaves them out. */
    val mitmLists: List<MitmList> = emptyList(),
    /** Always sent, also empty: the core keeps them when an app leaves them out. */
    val extensions: List<ExtensionCode> = emptyList(),
    /** The saved routers. */
    val routers: List<RouterLink> = emptyList(),
    /** Where a router that is not saved yet is looked for (0: the default port). */
    val routerPort: Int = 0,
    /** Device-wide encrypted DNS: "" or BLOCK_POLICY (each policy decides), BLOCK_ALWAYS, BLOCK_NEVER. */
    val blockDot: String = "",
    val blockDoh: String = "",
    /** Answer the canary names so browsers turn their own encrypted DNS off. null: on. */
    val dohCanary: Boolean? = null,
    /** The lists that the two settings above go by. */
    val dnsLists: DnsLists = DnsLists(),
    /** Recognise sites by the server name a secure connection begins with. */
    val sniffSni: Boolean = false,
    /** HTTPS interception (null: never set; see intercepts). */
    val mitm: Interception? = null,
    /** Away from saved routers, name lookups no policy takes go through this tunnel (id); "": directly. */
    val otherDns: String = "",
    /** Fill in what folders and policies leave unset. */
    val global: Settings = Settings(),
    val folders: List<Folder> = emptyList(),
    /** Named sets of the policies; one runs at a time (see profileAt). */
    val profiles: List<Profile> = emptyList(),
    /** The profile that runs when no pick and no linked router says otherwise (0: none). */
    val defaultProfile: Int = 0,
    /** The profile picked by hand (0: chosen automatically). */
    val profilePick: Int = 0,
    /** true: a policy's on/off belongs to each profile (Profile.policies is the set on in it); see adoptProfileSwitches. */
    val profileSwitches: Boolean = false,
    /** Named ways out that policies share (Exits.kt). */
    val exits: List<Exit> = emptyList(),
    /** Every policy has an exit. The core makes them of the older settings when this is saved the first time. */
    val useExits: Boolean = false,
    val rest: Map<String, String> = emptyMap(),
    /** Which settings these are (see Revisions); null: a core that is stopped. Not a setting: never sent with them. */
    val revision: String? = null,
    /** A computer's settings hold something this app does not know and would remove. Not a setting either. */
    val newer: Boolean = false,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        put("version", version)
        put("mode", mode)
        put("tunnels", JSONArray().also { a -> tunnels.forEach { a.put(it.toJson()) } })
        put("policies", JSONArray().also { a -> policies.forEach { a.put(it.toJson()) } })
        put("rule_lists", JSONArray().also { a -> ruleLists.forEach { a.put(it.toJson()) } })
        put("mitm_lists", JSONArray().also { a -> mitmLists.forEach { a.put(it.toJson()) } })
        put("extensions", JSONArray().also { a -> extensions.forEach { a.put(it.toJson()) } })
        if (routers.isNotEmpty()) put("routers", JSONArray().also { a -> routers.forEach { a.put(it.toJson()) } })
        if (routerPort != 0) put("router_port", routerPort)
        if (blockDot.isNotEmpty()) put("block_dot", blockDot)
        if (blockDoh.isNotEmpty()) put("block_doh", blockDoh)
        dohCanary?.let { put("doh_canary", it) }
        if (!dnsLists.isEmpty) put("dns_lists", dnsLists.toJson())
        if (sniffSni) put("sniff_sni", true)
        mitm?.let { put("mitm", it.toJson()) }
        if (otherDns.isNotEmpty()) put("other_dns", otherDns)
        if (!global.isEmpty) put("global", JSONObject().also { global.writeTo(it) })
        if (folders.isNotEmpty()) put("folders", JSONArray().also { a -> folders.forEach { a.put(it.toJson()) } })
        if (profiles.isNotEmpty()) put("profiles", JSONArray().also { a -> profiles.forEach { a.put(it.toJson()) } })
        if (defaultProfile != 0) put("default_profile", defaultProfile)
        if (profilePick != 0) put("profile_pick", profilePick)
        if (profileSwitches) put("profile_switches", true)
        if (exits.isNotEmpty()) put("exits", JSONArray().also { a -> exits.forEach { a.put(it.toJson()) } })
        if (useExits) put("use_exits", true)
    }

    fun tunnel(id: String): Tunnel? = tunnels.firstOrNull { it.id == id }

    /** How a tunnel is shown and mentioned: "Name (Type)"; the id when it is gone. */
    fun tunnelName(id: String): String = tunnel(id)?.label ?: id

    /** A record's via, with a tunnel id written "Name (Type)"; "block", "direct" and "router: ..." stay. */
    fun viaName(via: String): String = tunnel(via)?.label ?: via

    /** Another tunnel of this type already has this name (case and surrounding spaces ignored). */
    fun tunnelNameTaken(name: String, type: String, exceptId: String? = null): Boolean {
        val k = name.trim().lowercase()
        return k.isNotEmpty() && tunnels.any { it.id != exceptId && it.type == type && it.name.trim().lowercase() == k }
    }

    /** name, or "name 2", "name 3"... : the first no tunnel of this type has (as the core numbers old duplicates). */
    fun freeTunnelName(name: String, type: String): String {
        val base = name.trim()
        if (!tunnelNameTaken(base, type)) return base
        var n = 2
        while (tunnelNameTaken("$base $n", type)) n++
        return "$base $n"
    }

    /**
     * Whether the device looks for its saved routers on each network, as the core decides it (WatchesRouters):
     * in connected mode, and alone as soon as a router is saved (its policies can be chosen only after they were seen),
     * a policy goes through a router or a profile is linked to one.
     */
    val watchesRouters: Boolean
        get() = mode == MODE_CONNECTED || routers.isNotEmpty() || policies.any { it.action == ACTION_VIA } || profiles.any { it.routers.isNotEmpty() }

    fun savedRouter(key: String): RouterLink? = routers.firstOrNull { it.key == key }

    fun folder(name: String): Folder? = folders.firstOrNull { it.name == name && name.isNotEmpty() }

    /** The groups of the saved routers, in the order they were saved. */
    val routerGroups: List<String> get() = routers.map { it.group }.filter { it.isNotEmpty() }.distinct()

    /** What a policy inherits: its folder's settings on top of the global ones (the core's Config.Effective). */
    fun inherited(p: Policy): Settings = folderChain(p.folder).asReversed().fold(
        // The global settings cannot win over the device-wide mode.
        global.copy(leak = chosen(global.leak.copy(ownDot = false, ownDoh = false, dohCanary = null))),
    ) { base, f ->
        // Outermost first, so the innermost folder has the last word (the core's Config.Effective).
        Settings(
            tunnels = f.settings.tunnels.ifEmpty { base.tunnels },
            killSwitch = f.settings.killSwitch ?: base.killSwitch,
            leak = chosen(f.settings.leak).over(base.leak),
        )
    }

    /**
     * leak without the encrypted DNS values that a device-wide "for all" wins over (the core's
     * Config.chosen): they count as not set.
     */
    fun chosen(leak: Leak): Leak {
        fun wins(mode: String) = mode == BLOCK_ALWAYS || mode == BLOCK_NEVER
        return leak.copy(
            blockDot = leak.blockDot.takeUnless { wins(blockDot) && !leak.ownDot },
            blockDoh = leak.blockDoh.takeUnless { wins(blockDoh) && !leak.ownDoh },
        )
    }

    /** above (from inherited) with what the encrypted DNS settings not set there come to. */
    fun withDeviceDns(above: Leak): Leak = above.copy(
        blockDot = above.blockDot ?: (blockDot == BLOCK_ALWAYS),
        blockDoh = above.blockDoh ?: (blockDoh == BLOCK_ALWAYS),
        dohCanary = above.dohCanary ?: dohCanary ?: true,
    )

    /** The folder named name and the folders it is in, innermost first. A loop or a missing folder ends it. */
    fun folderChain(name: String): List<Folder> {
        val chain = ArrayList<Folder>()
        val seen = HashSet<String>()
        var next = name
        while (next.isNotEmpty() && seen.add(next)) {
            val f = folder(next) ?: break
            chain += f
            next = f.parent
        }
        return chain
    }

    /** "Office › Team": a folder's name with the folders it is in. */
    fun folderPath(name: String): String = folderChain(name).asReversed().joinToString(" \u203a ") { it.name }.ifEmpty { name }

    /** The tunnels a policy uses: its own, else the inherited list. */
    fun tunnelsOf(p: Policy): List<String> = p.tunnels.ifEmpty { inherited(p).tunnels }

    /** Whether a policy's kill switch is on after inheriting. */
    fun killSwitchOf(p: Policy): Boolean = p.killSwitch ?: inherited(p).killSwitch ?: false

    /** Whether every folder a policy is in is on. */
    fun folderOn(p: Policy): Boolean = folderChain(p.folder).none { it.off }

    /** Whether a policy routes while this profile runs (null: none runs, so its own switch), folders included. */
    fun isOn(p: Policy, profileId: Int? = null): Boolean = folderOn(p) && switchOn(p.id, profileId)

    /** A policy's switch in a profile (null: its own switch), folders aside. */
    fun switchOn(policyId: Int, profileId: Int?): Boolean {
        val prof = profileId?.let { id -> profiles.firstOrNull { it.id == id } }
        return if (prof != null) policyId in prof.policies else policies.firstOrNull { it.id == policyId }?.enabled ?: false
    }

    /**
     * A new, empty policy. Its kill switch is on, DNS over TLS and known DNS over HTTPS are refused so
     * that apps fall back to plain DNS, and calls go its way. The same in every app and on the router.
     * intercepts: the sites that need interception are opened by themselves, which only the device itself may set.
     */
    fun newPolicy(intercepts: Boolean = false): Policy = Policy(
        id = (policies.maxOfOrNull { it.id } ?: 0) + 1,
        name = "",
        killSwitch = true,
        leak = usualLeak,
        mitmAuto = intercepts,
        exit = if (useExits) usualExit() else "",
    )

    /** An id for a new tunnel, from its name: lower case letters, digits and dashes. */
    fun newTunnelId(name: String): String {
        val base = name.lowercase().map { if (it in 'a'..'z' || it in '0'..'9') it else '-' }
            .joinToString("").trim('-').replace(Regex("-+"), "-").take(24).ifEmpty { "tunnel" }
        // The core reads these two as the way out without a tunnel and no way at all.
        if (tunnel(base) == null && base != ACTION_DIRECT && base != ACTION_BLOCK) return base
        var n = 2
        while (tunnel("$base-$n") != null) n++
        return "$base-$n"
    }

    companion object {
        private val known = setOf(
            "version", "mode", "tunnels", "policies", "rule_lists", "mitm_lists", "extensions", "routers", "router_port", "router", "block_dot", "block_doh",
            "doh_canary", "dns_lists", "sniff_sni", "mitm", "global", "folders", "other_dns", "profiles", "default_profile", "profile_pick", "profile_switches",
            "revision", "exits", "use_exits", "exits_known",
        )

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
                policies = o.objects("policies").map { Policy.from(it) },
                ruleLists = o.objects("rule_lists").map { RuleList.from(it) },
                mitmLists = o.objects("mitm_lists").map(MitmList::from),
                extensions = o.objects("extensions").map(ExtensionCode::from),
                routers = routers,
                routerPort = o.optInt("router_port").takeIf { it != 0 } ?: (old?.port ?: 0),
                blockDot = o.optString("block_dot"),
                blockDoh = o.optString("block_doh"),
                dohCanary = o.optBool("doh_canary"),
                dnsLists = DnsLists.from(o.optJSONObject("dns_lists")),
                sniffSni = o.optBoolean("sniff_sni"),
                mitm = o.optJSONObject("mitm")?.let(Interception::from),
                otherDns = o.optString("other_dns"),
                global = Settings.from(o.optJSONObject("global")),
                folders = o.objects("folders").map(Folder::from),
                profiles = o.objects("profiles").map { Profile.from(it) },
                defaultProfile = o.optInt("default_profile"),
                profilePick = o.optInt("profile_pick"),
                profileSwitches = o.optBoolean("profile_switches"),
                exits = o.objects("exits").map(Exit::from),
                useExits = o.optBoolean("use_exits"),
                revision = o.optString("revision").ifEmpty { null },
                rest = o.rest(known),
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
    /** The snake a connected snakey tunnel uses: Mamba, Viper or Boa ("" otherwise). */
    val protocol: String = "",
    /** What the last checks found; null before the first, and from an older core. */
    val health: TunnelHealth? = null,
) {
    /** The core reports "restarting" as the error while a restart runs (POST /v1/tunnels/{id}/restart). */
    val isRestarting: Boolean get() = error == "restarting"

    /** A tunnel no policy uses is not running: the core answers 409 to a restart then. */
    val canRestart: Boolean get() = running || error.isNotEmpty()

    /** What the tunnel is doing, as a list row says it (Snake on). */
    fun stateText(restarting: Boolean): String = when {
        restarting || isRestarting -> tr("Restarting\u2026")
        running && lastHandshake.isNotEmpty() -> "$connectedText \u00b7 \u2193 ${bytesText(rx)}  \u2191 ${bytesText(tx)}"
        running -> tr("Waiting for the server")
        error.isNotEmpty() -> capital(error)
        else -> tr("Not used by a policy")
    }

    /** "Connected", or "Connected over Mamba" for a snakey tunnel. */
    val connectedText: String
        get() = if (protocol.isEmpty()) tr("Connected") else tr("Connected over {0}", protocol)
}

/** A tunnel of a router's policy that a device may pick for its own connections. */
data class RouterChoice(
    val tunnel: String,
    val name: String,
    /** The router uses it for those who picked it; false while it cannot. */
    val usable: Boolean = true,
)

data class RouterPolicy(
    val id: Int,
    val name: String,
    val tag: Int,
    val tunnels: List<String>,
    val restricted: Boolean,
    /** None from an older router. */
    val choices: List<RouterChoice> = emptyList(),
)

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

/**
 * How one policy's connections go right now (snake-core daemon.PolicyWay).
 * The core words text in the one set of phrases every app shows:
 * "Connected to tunnel “Home WG”", "Connected through router “Home” to
 * “Snakey Tunnel”", "Connected straight to the server of “Snakey Tunnel”",
 * "Connecting to tunnel “Home WG”", "Not tunnelled", "Blocked", "Paused", "Off".
 */
data class PolicyWay(val id: Int, val state: String, val text: String)

/**
 * The live way shown under a policy, or null when the core does not say.
 * A switch just turned off shows "Off" at once; one just turned on shows
 * "Connecting" until the core's next word (instant results).
 */
fun policyWayLine(p: Policy, config: Config, status: Status, shown: Int?): String? {
    if (!config.folderOn(p)) return tr("Off: its folder is off")
    if (!config.switchOn(p.id, shown)) return tr("Off")
    if (!status.running) return null
    if (status.paused != null) return tr("Paused")
    val way = status.way(p.id) ?: return null
    return if (way.state == "off") tr("Connecting") else said(way.text)
}

data class Stats(val direct: Long = 0, val tunnel: Long = 0, val blocked: Long = 0, val failed: Long = 0, val dns: Long = 0)

data class Status(
    val version: String = "",
    val running: Boolean = false,
    val mode: String = MODE_ISOLATED,
    val iface: String = "",
    val tunnels: List<TunnelStatus> = emptyList(),
    val home: HomeStatus = HomeStatus(),
    /** The names of the policies each saved router offers, by its key, as last seen; one not seen yet is absent. */
    val routerPolicies: Map<String, List<String>> = emptyMap(),
    val openvpn: Boolean = false,
    /** The core can run snakey tunnels on this device. */
    val snakey: Boolean = false,
    /** The profile that runs and why; null: every policy runs. */
    val profile: ProfileStatus? = null,
    /** Routing paused: everything goes out directly; null: not paused. */
    val paused: Paused? = null,
    val stats: Stats = Stats(),
    val unsupported: List<String> = emptyList(),
    /** How each policy's connections go right now, in the core's words (empty: an older core). */
    val policies: List<PolicyWay> = emptyList(),
    /**
     * Of a computer: the revision of its settings (see Revisions). null: it
     * is stopped, or has an older Snake that lets others see less of it.
     */
    val configRevision: String? = null,
    /** The answer to a save: the revision it made. */
    val revision: String? = null,
    /** The settings it knows that older ones drop without a word. */
    val features: List<String> = emptyList(),
    /** The routers it follows, or asked to. */
    val follows: List<FollowStatus> = emptyList(),
    /** It is a router: others only watch it and switch its policies. */
    val router: Boolean = false,
    /** An extension failed several times in a row and rests. */
    val extensionPaused: Boolean = false,
) {
    /** Whether it keeps and applies a setting (snake-core daemon.features). Before its first answer nothing is held against it. */
    fun knows(feature: String): Boolean = version.isEmpty() || feature in features

    /** The names of the policies a saved router offers: live on its network, else as last seen. null: never seen, so not known. */
    fun offered(r: RouterLink): List<String>? =
        if (home.key.isNotEmpty() && home.key == r.key) home.policies.map { it.name }
        else routerPolicies[r.key] ?: r.offered.ifEmpty { null }

    /** The live way of a policy, when the core says. */
    fun way(id: Int): PolicyWay? = policies.firstOrNull { it.id == id }

    companion object {
        fun parse(text: String): Status {
            val o = JSONObject(text)
            val h = o.optJSONObject("home") ?: JSONObject()
            val s = o.optJSONObject("stats") ?: JSONObject()
            return Status(
                version = o.optString("version"),
                configRevision = o.optString("config_revision").ifEmpty { null },
                revision = o.optString("revision").ifEmpty { null },
                features = o.strings("features"),
                follows = o.objects("follows").map(FollowStatus::from),
                router = o.optBoolean("router"),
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
                        protocol = it.optString("protocol"),
                        health = it.optJSONObject("health")?.let(TunnelHealth::from),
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
                        RouterPolicy(it.optInt("id"), it.optString("name"), it.optInt("tag"), it.strings("tunnels"), it.optBoolean("restricted"),
                            it.objects("choices").map { c ->
                                val t = c.optString("tunnel")
                                RouterChoice(t, c.optString("name").ifEmpty { t }, c.optString("active") == t)
                            })
                    },
                    marking = h.optString("marking"),
                    missing = h.strings("missing"),
                    error = h.optString("error"),
                ),
                routerPolicies = o.optJSONObject("router_policies")?.let { m -> m.keys().asSequence().associateWith { m.strings(it) } }.orEmpty(),
                openvpn = o.optBoolean("openvpn"),
                snakey = o.optBoolean("snakey"),
                extensionPaused = o.objects("extensions").any { it.has("paused") && !it.isNull("paused") },
                paused = o.optJSONObject("paused")?.let { Paused(it.optString("until")) },
                profile = o.optJSONObject("profile")?.let { ProfileStatus(it.optInt("id"), it.optString("name"), it.optString("why")) },
                stats = Stats(s.optLong("Direct"), s.optLong("Tunnel"), s.optLong("Blocked"), s.optLong("Failed"), s.optLong("DNS")),
                unsupported = o.strings("unsupported"),
                policies = o.objects("policies").map { PolicyWay(it.optInt("id"), it.optString("state"), it.optString("text")) },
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
    /** A name lookup (DNS) Snake answered, not a connection: dst is the server asked. */
    val lookup: Boolean = false,
    /** The addresses in a lookup's answer. */
    val answers: List<String> = emptyList(),
    /** The app gave up on this attempt (it connected another way): not a failure. */
    val abandoned: Boolean = false,
    /** The connection opened and the app sent something, but nothing has come back for a while. */
    val noAnswer: Boolean = false,
    /** The router's policy that carries the app's connections (action "router"), "" when not named. */
    val routerPolicy: String = "",
    /** The way it went, in the phrases of PolicyWay.text ("" for a lookup or an older core). */
    val way: String = "",
    /** It went on this device's own session with the router policy's server, not through the router. */
    val straight: Boolean = false,
    /** On a computer: the path of the program ("" when unknown)... */
    val program: String = "",
    /** ...and the paths of the apps it works for (Safari, for WebKit's network process). */
    val owners: List<String> = emptyList(),
    /** How long the core took to answer the app, in milliseconds; null when not known. */
    val tookMs: Long? = null,
    /** Snake opened the connection (HTTPS interception). */
    val intercepted: Boolean = false,
    /** The reverse DNS name of an address no lookup named, when a rule with matchReverseDNS had it looked up. */
    val reverseName: String = "",
    /** What the requests in an opened connection name it by (Exchange.conn); 0: none. */
    val conn: Long = 0,
    /** A policy, or a setting for all apps, decided about it. */
    val matched: Boolean = false,
    /** The policy's id; null: none, or a setting for all apps. */
    val policy: Int? = null,
    /** A rule that says something else than rule, so it was blocked: nothing tells which of them counts. */
    val against: String = "",
) {
    /** "120 ms" or "2.3 s"; null when not known. */
    val took: String? get() = tookMs?.let { if (it < 1000) tr("{0} ms", it) else tr("{0} s", String.format(java.util.Locale.ROOT, "%.1f", it / 1000.0)) }

    /**
     * The rules that take this connection, to copy into a policy: what each
     * is about, and its text. label: the app's name.
     */
    fun rules(label: String): List<Pair<String, String>> = buildList {
        if (program.isNotEmpty()) {
            // The app it was made for, not a service of the system working for it.
            val made = owners.firstOrNull { nameOfProgram(it) == programName } ?: program
            // A Mac app is its bundle.
            add(label to "app:" + if (".app/" in made) made.substringBefore(".app/") + ".app" else made)
        } else if (app.isNotEmpty()) {
            add(label to "app:id:$app")
        }
        // "printer" would be a whole top-level domain: policies refuse that.
        if ('.' in name.trim('.')) add(name to name)
        // A lookup's address is the DNS server's.
        val address = dst.substringBeforeLast(':', "").removeSurrounding("[", "]")
        if (!lookup && address.isNotEmpty()) add(address to "cidr:$address/" + if (':' in address) 128 else 32)
    }

    /** On a computer: the app's name, "Safari" for /Applications/Safari.app/Contents/MacOS/Safari. */
    val programName: String
        get() {
            val own = nameOfProgram(program).ifEmpty { app }
            return owners.map(::nameOfProgram).firstOrNull { it.isNotEmpty() && it != own } ?: own
        }

    /** The line saying how it went (the core's phrase), or "" for a lookup, a failure or an older core. */
    val went: String
        get() = if (lookup || error.isNotEmpty() || abandoned) "" else way

    /**
     * The traffic is protected: it went through a tunnel or the router,
     * or (a lookup asked directly) the app's connections go through the
     * router's policy. Shown with a lock.
     */
    val locked: Boolean
        get() = !abandoned && via != "block" && via != "direct" && via.isNotEmpty() ||
            lookup && action == ACTION_ROUTER && via != "block"

    /** For a lookup, how it was answered, as the Activity page says it. */
    val asked: String
        get() = askedVia(via)

    /** The same, with tunnels named "Name (Type)". */
    fun asked(config: Config): String = askedVia(config.viaName(via))

    private fun askedVia(v: String) = when {
        v == "block" -> tr("Answered no such name")
        (v == "direct" || v == "") && action == ACTION_ROUTER ->
            tr("Asked directly \u00b7 App protected by ") + (if (routerPolicy.isEmpty()) tr("the router") else tr("the router\u2019s \u201c{0}\u201d", routerPolicy))
        (v == "direct" || v == "") && action == ACTION_BLOCK -> tr("Asked directly, connections blocked")
        v == "direct" || v == "" -> tr("Asked directly")
        else -> tr("Asked through {0}", v)
    }

    companion object {
        /**
         * A key for each record's row, named by what the record is and never
         * by its place: the core drops the oldest records as new ones come
         * in. Records alike in every named part are told apart by a count;
         * their times are the same, so they keep the core's order (oldest
         * first) in a list sorted by time, and a new one takes the next
         * number. The Mac's rule (ActivityRow).
         */
        fun rowKeys(records: List<Record>): List<String> {
            val seen = HashMap<String, Int>()
            return records.map { r ->
                val key = listOf(r.time, r.network, r.app, r.program, r.dst, r.name, if (r.lookup) "l" else "c").joinToString("|")
                val n = seen[key] ?: 0
                seen[key] = n + 1
                if (n == 0) key else "$key|$n"
            }
        }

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
                    lookup = o.optBoolean("lookup"),
                    answers = o.strings("answers"),
                    abandoned = o.optBoolean("abandoned"),
                    noAnswer = o.optBoolean("no_answer"),
                    routerPolicy = v.optString("router_policy"),
                    way = o.optString("way"),
                    straight = o.optBoolean("straight"),
                    program = app.optString("path"),
                    owners = app.strings("owners"),
                    tookMs = if (o.has("took_ms")) o.optLong("took_ms") else null,
                    intercepted = o.optBoolean("intercepted"),
                    // Whoever owns the address wrote it.
                    reverseName = o.optString("reverse_name").controlsShown(),
                    conn = o.optLong("conn"),
                    matched = v.optBoolean("matched"),
                    policy = v.optInt("policy").takeIf { it != 0 },
                    against = v.optString("against"),
                )
            }
            return out
        }
    }
}

/** Where a connection would go, as the core answers a test (POST /v1/test). */
data class Verdict(
    val action: String,
    val policyName: String = "",
    val tunnels: List<String> = emptyList(),
    val killSwitch: Boolean = false,
    val rule: String = "",
    val matched: Boolean = false,
    val routerPolicy: String = "",
    /** The saved router it is handed to, by name. */
    val via: String = "",
    /** "away", or the name of the saved router the device is at. */
    val place: String = "",
    /** As in Record. */
    val against: String = "",
) {
    /** The answer in words. */
    fun describe(config: Config): String {
        if (!matched) return tr("No policy matches it. It goes out directly.")
        // The policy and what took the connection: "Policy “Work” (all traffic)".
        val who = (if (policyName.isEmpty()) tr("A policy") else tr("Policy \u201c{0}\u201d", policyName)) + when (rule) {
            "" -> ""
            "app" -> tr(" (the app itself)")
            "all" -> tr(" (all traffic)")
            else -> tr(" (rule {0})", rule)
        }
        // For a saved router, the policy's own tunnels can follow the
        // router's: they do not lead to it.
        val names = tunnels.joinToString(tr(", then ")) { config.tunnelName(it) }
        val fallback = if (killSwitch) tr(" When no tunnel works, it is blocked.") else tr(" When no tunnel works, it goes out directly.")
        val what = when {
            action == ACTION_BLOCK -> tr("{0} blocks it.", who)
            action == ACTION_DIRECT -> tr("{0} sends it out directly.", who)
            action == ACTION_ROUTER && routerPolicy.isEmpty() -> tr("{0} leaves it to the router.", who)
            action == ACTION_ROUTER -> tr("{0} hands it to the router\u2019s policy \u201c{1}\u201d.", who, routerPolicy)
            tunnels.isEmpty() && via.isEmpty() -> tr("{0} has no tunnel to send it through.", who)
            tunnels.isEmpty() -> tr("{0} is for the router \u201c{1}\u201d, but has no tunnel to it.", who, via)
            via.isEmpty() -> tr("{0} sends it through {1}.", who, names) + fallback
            else -> tr("{0} is for the router \u201c{1}\u201d and tries {2}.", who, via, names) + fallback
        }
        return what + (if (against.isEmpty()) "" else "\n" + rulesDisagree(rule, against)) + if (place.isEmpty() || place == "away") "" else "\n" + tr("Decided for the network of \u201c{0}\u201d.", place)
    }

    companion object {
        fun parse(text: String): Verdict {
            val v = JSONObject(text)
            return Verdict(
                action = v.optString("action"),
                policyName = v.optString("policy_name"),
                tunnels = v.strings("tunnels"),
                killSwitch = v.optBoolean("kill_switch"),
                rule = v.optString("rule"),
                matched = v.optBoolean("matched"),
                routerPolicy = v.optString("router_policy"),
                via = v.optString("via"),
                place = v.optString("place"),
                against = v.optString("against"),
            )
        }
    }
}

/** Why a connection is blocked that two rules are for (Verdict.Against in snake-core). */
fun rulesDisagree(rule: String, against: String): String =
    tr("Two rules say different things about it, and nothing tells which one counts: \u201c{0}\u201d and \u201c{1}\u201d. One of them is from a rule list. Take one out, or write a line with prioritize(...) in the policy.", rule.take(200).controlsShown(), against.take(200).controlsShown())

/** The name people know a program on a computer by, from its path (Windows' too). */
fun nameOfProgram(path: String): String {
    val parts = path.split('/', '\\').filter { it.isNotEmpty() }
    val bundle = parts.firstOrNull { it.endsWith(".app") }
    return bundle?.removeSuffix(".app") ?: parts.lastOrNull()?.removeSuffix(".exe") ?: ""
}

/** Something that could not be done: a title and why. */
data class Problem(
    val title: String,
    val text: String,
    /** A refused editor's save: "Edit again" reopens that editor... */
    val edit: Editing? = null,
    /** ...with what was typed in it (Drafts.copy). */
    val typed: Map<String, Any?> = emptyMap(),
    /** A refused save on a computer's page: opens that page with what was typed. */
    val again: (() -> Unit)? = null,
    /** Whether again can still do that: its computer may have been removed. */
    val canAgain: () -> Boolean = { true },
)

/** The text, the core's too, as a sentence in the reader's language: capital first letter, full stop at the end. */
fun sentence(text: String): String {
    val t = capital(text.trim())
    return if (t.isEmpty() || t.last() in ".!?\u3002\uff01\uff1f") t else tr("{0}.", t)
}

/** The core's words with a capital first letter, in the reader's language. */
fun capital(text: String): String = said(text).replaceFirstChar { it.uppercase() }

/**
 * The policies that keep a tunnel from being deleted: those that name it,
 * and those left without any tunnel that is on, at some place, when it
 * goes. Their traffic would leave unprotected (or be blocked) without a
 * word: the core takes the tunnel out of a router by itself.
 */
fun Config.tunnelUsers(id: String): List<Policy> {
    val on = tunnels.filter { it.enabled && it.id != id }.map { it.id }.toSet()
    // Those with an exit: exitsKeeping.
    return policies.filter { p ->
        val ways = if (p.exit.isNotEmpty()) emptyList() else waysOf(p).filter { id in it }
        ways.isNotEmpty() && (id in p.tunnels || ways.any { way -> way.none { it in on } })
    }
}

/** The tunnels a policy goes through, for each place where it uses some. */
private fun Config.waysOf(p: Policy): List<List<String>> {
    val own = tunnelsOf(p)
    // Via the router whose network the device is on is the router's own way.
    val there = p.atRouters.filter { (key, pl) -> pl.via != key }.values
    return (there + p.otherRouters + Place(p.effectiveAction, via = p.via)).mapNotNull { pl ->
        when (pl.action) {
            ACTION_TUNNEL -> own
            ACTION_VIA -> listOfNotNull(savedRouter(pl.via)?.tunnel?.ifEmpty { null }) +
                (if (p.viaFallback == FALLBACK_BLOCK) emptyList() else own)
            else -> null
        }
    }
}

/**
 * Why a tunnel cannot be deleted, or null when nothing uses it. Matches
 * the Mac app: a tunnel in use is taken out of its policies first.
 */
fun Config.deleteProblem(id: String): Problem? {
    val kept = exitsKeeping(id)
    if (kept.isNotEmpty()) {
        val names = kept.joinToString(", ") { "\u201c" + it.name + "\u201d" }
        return Problem(
            tr("Could not delete \u201c{0}\u201d", tunnelName(id)),
            if (kept.all { id in it.tunnels }) tr("These exits still go through it: {0}. Take it out of them first.", names)
            else tr("These exits still go through it, some by way of a saved router: {0}. Give them another way first.", names),
        )
    }
    val users = tunnelUsers(id)
    if (users.isEmpty()) return null
    val names = users.joinToString(", ") { "\u201c" + it.name.ifEmpty { tr("Policy {0}", it.id) } + "\u201d" }
    val which = if (users.size == 1) tr("that policy") else tr("those policies")
    return Problem(
        tr("Could not delete \u201c{0}\u201d", tunnelName(id)),
        (if (users.all { id in it.tunnels } && routers.none { it.tunnel == id }) {
            tr("This tunnel is still in use by {0}. Take it out of {1} first.", names, which)
        } else {
            tr("This tunnel is still in use by {0}, also through a saved router, a folder or the Default page. Choose another way for {1} first.", names, which)
        }) + if (users.any { it.from != null }) " " + tr("For a policy that follows a router, choose another tunnel on that router's page.") else "",
    )
}

/** One text as a part of a path. */
internal fun pathPart(text: String): String = java.net.URLEncoder.encode(text, "UTF-8").replace("+", "%20")

/** The core's route that restarts one tunnel (drops its connection and connects again). */
fun restartPath(id: String): String = "/v1/tunnels/${pathPart(id)}/restart"

/** The core's path that checks a tunnel now. */
fun checkPath(id: String): String = "/v1/tunnels/${pathPart(id)}/check"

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

internal fun JSONObject.longs(key: String): List<Long> {
    val a = optJSONArray(key) ?: return emptyList()
    return List(a.length()) { a.optLong(it) }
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

/** The package name of an `id:` rule, with or without options, null for the other forms. */
fun packageOfRule(rule: String): String? {
    val t = rule.trim()
    val r = t.substring(RuleText.optionsEnd(t)).trim()
    return if (r.startsWith("id:", ignoreCase = true)) r.substring(3).trim() else null
}

fun bytesText(n: Long): String = when {
    n >= 1L shl 30 -> String.format(java.util.Locale.US, "%.1f GB", n / (1L shl 30).toDouble())
    n >= 1L shl 20 -> String.format(java.util.Locale.US, "%.1f MB", n / (1L shl 20).toDouble())
    n >= 1L shl 10 -> String.format(java.util.Locale.US, "%.0f KB", n / (1L shl 10).toDouble())
    else -> "$n B"
}

// Snakey tunnels. The conf is the JSON of snake-core's snakey.Conf: the
// device's key pair, the server pin and one object per protocol the
// server offers ("mamba", "krait", "cobra", "quic" = Viper, "ws" = Boa). "transports" with
// one entry pins the tunnel to that protocol; no "transports" tries every
// one, Mamba first.

/** The snake family of snakey protocols, by their config names. */
enum class SnakeyProtocol(val key: String, val title: String, private val words: String) {
    MAMBA("mamba", "Mamba", mark("plain UDP, smallest overhead")),
    KRAIT("krait", "Krait", mark("a direct path to a server with no open port, as WebRTC finds it")),
    COBRA("cobra", "Cobra", mark("several TCP connections, for networks that block UDP")),
    VIPER("quic", "Viper", mark("HTTP/3 over UDP")),
    BOA("ws", "Boa", mark("WebSocket over TLS, works through a CDN"));

    val summary: String get() = tr(words)

    companion object {
        /** A config name or a snake name ("viper" is quic, "boa" is ws). */
        fun of(name: String): SnakeyProtocol? = when (name.trim().lowercase()) {
            "mamba" -> MAMBA
            "krait" -> KRAIT
            "cobra" -> COBRA
            "quic", "viper" -> VIPER
            "ws", "boa" -> BOA
            else -> null
        }
    }
}

const val SNAKEY_INVITE_PREFIX = "snakey-invite:"

/** What the passthrough switch does, as people read it. */
fun passthroughNote(device: String): String =
    tr("Passthrough: off by default. Mamba, Krait and Cobra then encrypt only the headers of traffic that is already encrypted (HTTPS, HTTP/3), which saves battery and CPU. The tunnel no longer hides or checks those payloads: someone on the path sees the inner encrypted records and could change them without the tunnel noticing. It changes only what {0} sends.", device)

/** The same for the server on a computer, under a switch of that name. */
fun passthroughServerNote(): String =
    tr("Off by default. Mamba, Krait and Cobra then encrypt only the headers of traffic that is already encrypted (HTTPS, HTTP/3), which saves CPU. The tunnel no longer hides or checks those payloads: someone on the path sees the inner encrypted records and could change them without the tunnel noticing. It changes only what the computer sends.")

/**
 * The invite in a pasted text: spaces and line breaks around and inside it
 * (a mail program may break the line) are dropped. null when there is none.
 */
fun snakeyInvite(text: String): String? {
    val start = text.indexOf(SNAKEY_INVITE_PREFIX)
    if (start < 0) return null
    val body = StringBuilder()
    for (ch in text.substring(start + SNAKEY_INVITE_PREFIX.length)) {
        if (ch.isWhitespace()) continue
        if (ch in 'a'..'z' || ch in 'A'..'Z' || ch in '0'..'9' || ch == '-' || ch == '_') body.append(ch) else break
    }
    return if (body.isEmpty()) null else SNAKEY_INVITE_PREFIX + body
}

/** What a server's QR code and "snakey device pair" show. */
const val SNAKEY_PAIR_PREFIX = "snakey-pair:"

/**
 * The address to give the core from typed, pasted or scanned text: a
 * "snakey-pair:" line as it is, else host or host:port. null: nothing that
 * could be an address (same rule as the Mac app's Snakey.pairTarget).
 */
fun snakeyPairTarget(text: String): String? = pairTarget(text, SNAKEY_PAIR_PREFIX)

/** The same for any prefix. */
internal fun pairTarget(text: String, prefix: String): String? {
    val t = text.trim()
    val at = t.indexOf(prefix)
    if (at >= 0) {
        val rest = t.substring(at + prefix.length).takeWhile { !it.isWhitespace() }
        return if (rest.isEmpty()) null else prefix + rest
    }
    if (t.isEmpty() || t.any { it.isWhitespace() || it == '/' }) return null
    return t
}

/** A pairing that is connected and waits for the person's answer (POST /v1/snakey/pair/join). */
data class PairJoin(
    val id: String,
    val icons: List<Icon>,
    /**
     * The person enters the icons the server shows. Otherwise the server or
     * the helper is older, and the person compares icons.
     */
    val enter: Boolean = false,
) {
    /** color: the number of its colour (PAIR_COLORS), null for an icon to compare. name: for screen readers. */
    data class Icon(val n: Int, val name: String, val color: Int? = null) {
        companion object {
            fun from(o: JSONObject) = Icon(o.optInt("n"), o.optString("name"), if (o.has("color")) o.optInt("color") else null)
        }
    }

    companion object {
        fun parse(text: String): PairJoin {
            val o = JSONObject(text)
            val a = o.optJSONArray("icons") ?: JSONArray()
            return PairJoin(o.optString("id"), (0 until a.length()).map { Icon.from(a.getJSONObject(it)) }, o.optBoolean("enter"))
        }

        /**
         * What starts a pairing on this device. "colors" says that this
         * app can take icons in colours; an older helper ignores it, and the
         * icons are compared.
         */
        fun request(where: String, deviceName: String): JSONObject = JSONObject().put("where", where).put("name", deviceName).put("colors", true)
    }
}

/** The person's answer to a pairing. */
sealed interface PairAnswer {
    /** The compared icons match. */
    data object Match : PairAnswer

    /** They differ, or the person stopped: nothing is shared. */
    data object Stop : PairAnswer

    /** The icons entered (PairJoin.enter). */
    data class Entered(val picks: List<PairPick>) : PairAnswer

    fun json(): JSONObject = when (this) {
        Match -> JSONObject().put("match", true)
        Stop -> JSONObject().put("match", false)
        is Entered -> JSONObject().put("entered", JSONArray(picks.map { JSONObject().put("n", it.n).put("color", it.color) }))
    }
}

/** An icon the person has tapped, in the colour chosen for it (null: icons without colours are asked for). */
data class PairPick(val n: Int, val color: Int? = null)

/**
 * The icons the person has tapped so far, in order; the same icon may come
 * more than once. color: what the next one gets; it stays until another is
 * chosen, and is null when the icons have no colours.
 */
data class PairEntry(val picks: List<PairPick> = emptyList(), val count: Int, val color: Int? = null) {
    val numbers: List<Int> get() = picks.map { it.n }
    val isFull: Boolean get() = picks.size == count

    fun add(n: Int): PairEntry = if (isFull) this else copy(picks = picks + PairPick(n, color))

    fun undo(): PairEntry = copy(picks = picks.dropLast(1))

    companion object {
        /** The icons a server or computer to pair with shows (snakey-protocol pair.EntryCount). */
        fun ofServer() = PairEntry(count = 5, color = 0)
    }
}

/**
 * What a router lets this device copy: the names of its policies, or how
 * many icons it asks for first (enter, 0: none). problem: what was wrong
 * with the icons just entered. id names policies got with icons: the
 * router gives them once.
 */
data class RouterCopies(val names: List<String> = emptyList(), val enter: Int = 0, val problem: String = "", val id: String = "") {
    companion object {
        fun parse(text: String): RouterCopies {
            val o = JSONObject(text)
            return RouterCopies(o.objects("policies").map { it.optString("name") }, o.optInt("enter"), o.optString("problem"), o.optString("id"))
        }
    }
}

/** What POST /v1/snakey/import answers. */
data class SnakeyImport(val conf: String, val pin: String, val mambaKey: String = "") {
    companion object {
        fun parse(text: String): SnakeyImport {
            val o = JSONObject(text)
            return SnakeyImport(o.optString("conf"), o.optString("pin"), o.optString("mamba_key"))
        }
    }
}

private val Tunnel.snakeyRoot: JSONObject?
    get() = if (type != TYPE_SNAKEY) null else try {
        JSONObject(conf)
    } catch (e: Exception) {
        null
    }

private fun Tunnel.withSnakeyRoot(root: JSONObject): Tunnel = copy(conf = root.toString(2) + "\n")

/** A tunnel type as people read it. */
fun typeLabel(type: String): String = when (type) {
    TYPE_OPENVPN -> "OpenVPN"
    TYPE_SNAKEY -> "Snakey"
    TYPE_WIREGUARD -> "WireGuard"
    else -> type
}

/** The kind of tunnel, as shown to people. */
val Tunnel.kindName: String
    get() = typeLabel(type)

/** How a tunnel is shown and mentioned: "Name (Type)" (snake-core config.Tunnel.Label). */
val Tunnel.label: String
    get() = "${name.ifEmpty { id }} (${typeLabel(type)})"

/**
 * The same for a tunnel of a router, whose id tells its type: wgc and ovpnc
 * are the firmware's VPN clients; wgx, ovx and skx are run by Snake.
 */
fun routerTunnelLabel(id: String, name: String = ""): String {
    val type = when (id.takeWhile { it !in '0'..'9' }) {
        "wgc", "wgx" -> TYPE_WIREGUARD
        "ovpnc", "ovx" -> TYPE_OPENVPN
        "skx" -> TYPE_SNAKEY
        else -> return name.ifEmpty { id }
    }
    return "${name.ifEmpty { id }} (${typeLabel(type)})"
}

val TunnelStatus.label: String
    get() = "${name.ifEmpty { id }} (${typeLabel(type)})"

/** The device name and pin in a snakey tunnel's settings; null when it has none. */
val Tunnel.snakeyDevice: Pair<String, String>?
    get() {
        val r = snakeyRoot ?: return null
        val pin = r.optString("pin")
        return if (pin.isEmpty()) null else r.optString("name") to pin
    }

/** The certificate the server of a snakey tunnel is known by; "" when it says none. */
val Tunnel.snakeyServerPin: String get() = snakeyRoot?.optString("server_pin").orEmpty()

/** The protocols that use the Mamba key, and that know passthrough. */
private val WITH_MAMBA_KEY = listOf("mamba", "krait", "cobra")

/**
 * This device's Mamba public key, which the server's owner adds beside the
 * pin; "" without Mamba, Krait or Cobra (they use the same key).
 */
val Tunnel.snakeyMambaKey: String
    get() {
        val r = snakeyRoot ?: return ""
        return WITH_MAMBA_KEY.firstNotNullOfOrNull { r.optJSONObject(it)?.optString("pub")?.ifEmpty { null } }.orEmpty()
    }

/**
 * Whether Mamba, Krait and Cobra encrypt only the headers of packets that
 * already carry TLS or QUIC ("passthrough"); null without all three.
 */
val Tunnel.snakeyPassthrough: Boolean?
    get() {
        val r = snakeyRoot ?: return null
        return if (WITH_MAMBA_KEY.all { r.optJSONObject(it) == null }) null else r.optBoolean("passthrough")
    }

fun Tunnel.withSnakeyPassthrough(on: Boolean): Tunnel {
    val r = snakeyRoot ?: return this
    if (WITH_MAMBA_KEY.all { r.optJSONObject(it) == null }) return this
    if (on) r.put("passthrough", true) else r.remove("passthrough")
    return withSnakeyRoot(r)
}

/** The protocols the tunnel's server offers, Mamba, Krait, Cobra, Viper, Boa order. */
val Tunnel.snakeyProtocols: List<SnakeyProtocol>
    get() {
        val r = snakeyRoot ?: return emptyList()
        return SnakeyProtocol.entries.filter { r.optJSONObject(it.key) != null }
    }

/** The one protocol the tunnel is pinned to; null tries them all. */
val Tunnel.snakeyProtocol: SnakeyProtocol?
    get() {
        val list = snakeyRoot?.optJSONArray("transports") ?: return null
        return if (list.length() == 1) SnakeyProtocol.of(list.optString(0)) else null
    }

/** Pins the tunnel to one protocol, or (null) lets it try all. Everything else is kept. */
fun Tunnel.withSnakeyProtocol(p: SnakeyProtocol?): Tunnel {
    val r = snakeyRoot ?: return this
    if (p == null) r.remove("transports") else r.put("transports", JSONArray().put(p.key))
    return withSnakeyRoot(r)
}

/** Whether Viper paces what this device sends with BBR; null without Viper. */
val Tunnel.snakeyUsesBbr: Boolean?
    get() = snakeyRoot?.optJSONObject("quic")?.let { it.optString("congestion") == "bbr" }

fun Tunnel.withSnakeyBbr(on: Boolean): Tunnel {
    val r = snakeyRoot ?: return this
    val q = r.optJSONObject("quic") ?: return this
    if (on) q.put("congestion", "bbr") else q.remove("congestion")
    return withSnakeyRoot(r)
}

/**
 * Whether Mamba lets the kernel join datagrams (UDP GSO/GRO, Linux and so
 * Android only); null without Mamba. Stored inverted, as "no_offload".
 */
val Tunnel.snakeyOffload: Boolean?
    get() = snakeyRoot?.optJSONObject("mamba")?.let { !it.optBoolean("no_offload") }

fun Tunnel.withSnakeyOffload(on: Boolean): Tunnel {
    val r = snakeyRoot ?: return this
    val m = r.optJSONObject("mamba") ?: return this
    if (on) m.remove("no_offload") else m.put("no_offload", true)
    return withSnakeyRoot(r)
}

/** A new snakey tunnel from what the core made of an invite. */
fun Config.withSnakey(name: String, made: SnakeyImport): Pair<Config, Tunnel> {
    // Another may have taken the name since a form checked it.
    val free = freeTunnelName(name, TYPE_SNAKEY)
    val t = Tunnel(id = newTunnelId(free), name = free, type = TYPE_SNAKEY, conf = made.conf)
    return copy(tunnels = tunnels + t) to t
}

// Profiles: named sets of the shared policies. One runs at a time: the one
// picked by hand, else the one linked to this network's saved router, else
// the default; with none of those every policy runs (snake-core
// config.ProfileAt). A router is linked to one profile at most.

const val PROFILE_PICKED = "picked"
const val PROFILE_BY_ROUTER = "router"
const val PROFILE_DEFAULT = "default"

data class Profile(
    val id: Int,
    val name: String,
    /** Keys of the saved routers that switch to this profile. */
    val routers: List<String> = emptyList(),
    /** Ids of the policies that are on in this profile. */
    val policies: List<Int> = emptyList(),
    /** The router whose policies it has (null: this device's own profile). */
    val from: Origin? = null,
    /** The exits of policies (by their ids) that have another in this profile. */
    val exits: Map<Int, String> = emptyMap(),
    val rest: Map<String, String> = emptyMap(),
) {
    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        put("id", id)
        put("name", name)
        if (routers.isNotEmpty()) put("routers", JSONArray(routers))
        put("policies", JSONArray(policies))
        if (exits.isNotEmpty()) put("exits", JSONObject().also { m -> exits.forEach { (p, e) -> m.put(p.toString(), e) } })
        from?.let { put("from", it.toJson()) }
    }

    companion object {
        private val known = setOf("id", "name", "routers", "policies", "from", "exits")
        fun from(o: JSONObject) = Profile(o.optInt("id"), o.optString("name"), o.strings("routers"), o.ints("policies"), Origin.of(o),
            o.optJSONObject("exits")?.let { m -> m.keys().asSequence().mapNotNull { k -> k.toIntOrNull()?.let { it to m.optString(k) } }.toMap() } ?: emptyMap(), o.rest(known))
    }
}

/** What the core says about the running profile. why: PROFILE_PICKED, PROFILE_BY_ROUTER or PROFILE_DEFAULT. */
data class ProfileStatus(val id: Int, val name: String, val why: String)

fun Config.profile(id: Int): Profile? = profiles.firstOrNull { it.id == id }

/** Adds a profile with a free id. */
fun Config.withNewProfile(name: String): Pair<Config, Profile> {
    val p = Profile(id = (profiles.maxOfOrNull { it.id } ?: 0) + 1, name = name)
    return copy(profiles = profiles + p) to p
}

/** Removes a profile; a default or pick that named it is cleared. */
fun Config.withoutProfile(id: Int): Config = copy(
    profiles = profiles.filter { it.id != id },
    defaultProfile = if (defaultProfile == id) 0 else defaultProfile,
    profilePick = if (profilePick == id) 0 else profilePick,
)

fun Config.replaceProfile(p: Profile): Config = copy(profiles = profiles.map { if (it.id == p.id) p else it })

/**
 * A policy's on/off belongs to each profile. An older app's config ran a
 * policy only when its own switch was on and its profile used it: the
 * policies switched off leave every profile once, so what runs stays the
 * same (as the core does, config.validateProfiles).
 */
fun Config.adoptProfileSwitches(): Config {
    if (profileSwitches) return this
    val off = policies.filter { !it.enabled }.map { it.id }.toSet()
    return copy(profiles = profiles.map { p -> p.copy(policies = p.policies.filter { it !in off }) }, profileSwitches = true)
}

/** The saved router whose network this device is on (null: away). */
fun Status.homeRouterKey(): String? = home.key.takeIf { home.state == "home" && it.isNotEmpty() }

/** The profile whose switches the policy list shows and changes: the one running now (null: none runs). */
fun Config.shownProfile(status: Status): Int? =
    (status.profile?.id ?: profileAt(status.homeRouterKey())?.id)?.takeIf { profile(it) != null }

/** Turns a policy on or off in a profile (null: its own switch). */
fun Config.withSwitch(policyId: Int, on: Boolean, profileId: Int?): Config {
    val prof = profileId?.let { profile(it) }
    if (prof == null) return copy(policies = policies.map { if (it.id == policyId) it.copy(enabled = on) else it })
    val has = policyId in prof.policies
    return when {
        on && !has -> replaceProfile(prof.copy(policies = prof.policies + policyId))
        !on && has -> replaceProfile(prof.copy(policies = prof.policies - policyId))
        else -> this
    }
}

/** The profiles that hold a policy. */
fun Config.profilesUsing(policyId: Int): Set<Int> = profiles.filter { policyId in it.policies }.map { it.id }.toSet()

/** Puts a policy in exactly these profiles. */
fun Config.withPolicyIn(policyId: Int, ids: Set<Int>): Config = copy(
    profiles = profiles.map { p ->
        val has = policyId in p.policies
        when {
            p.id in ids && !has -> p.copy(policies = p.policies + policyId)
            p.id !in ids && has -> p.copy(policies = p.policies - policyId)
            else -> p
        }
    },
)

/** Links a router to a profile (0: to none); it leaves any other. */
fun Config.withRouterLinked(key: String, profileId: Int): Config = copy(
    profiles = profiles.map { p ->
        val others = p.routers - key
        if (p.id == profileId) p.copy(routers = others + key) else p.copy(routers = others)
    },
)

fun Config.profileLinkedTo(key: String): Profile? = profiles.firstOrNull { key in it.routers }

/** The profile that runs at a saved router (null key: elsewhere), as the core decides; null: every policy runs. */
fun Config.profileAt(key: String?): Profile? {
    if (profiles.isEmpty()) return null
    profile(profilePick)?.let { return it }
    if (key != null) profileLinkedTo(key)?.let { return it }
    return profile(defaultProfile)
}

/** The profiles a new policy joins: the running one, else the default; none when there are no profiles. */
fun Config.profilesForNewPolicy(running: ProfileStatus?): Set<Int> =
    listOfNotNull(running?.id?.takeIf { profile(it) != null }, defaultProfile.takeIf { profile(it) != null }).take(1).toSet()

/**
 * A pause: every connection and lookup goes out directly, as if Snake
 * were off (no policies, no kill switch), while the tunnels stay up.
 * until is RFC 3339, "" for a pause that lasts until resumed.
 */
data class Paused(val until: String = "") {
    /** When it ends; null until resumed (or unreadable). */
    val ends: java.time.Instant?
        get() = if (until.isEmpty()) null else try {
            java.time.OffsetDateTime.parse(until).toInstant()
        } catch (e: Exception) {
            null
        }

    /** "Paused until 14:05" in this device's time, or "Paused until resumed". */
    fun text(zone: java.time.ZoneId = java.time.ZoneId.systemDefault(), locale: java.util.Locale = java.util.Locale.getDefault()): String =
        clock(zone, locale)?.let { tr("Paused until {0}", it) } ?: tr("Paused until resumed")

    /** The same where "Paused" is said already: "Until 14:05". */
    fun untilText(zone: java.time.ZoneId = java.time.ZoneId.systemDefault(), locale: java.util.Locale = java.util.Locale.getDefault()): String =
        clock(zone, locale)?.let { tr("Until {0}", it) } ?: tr("Until resumed")

    private fun clock(zone: java.time.ZoneId, locale: java.util.Locale): String? =
        ends?.atZone(zone)?.format(java.time.format.DateTimeFormatter.ofLocalizedTime(java.time.format.FormatStyle.SHORT).withLocale(locale))
}

/** The pause lengths offered, in minutes (0: until resumed). */
val PAUSE_CHOICES get() = listOf(5 to tr("For 5 minutes"), 30 to tr("For 30 minutes"), 60 to tr("For 1 hour"), 0 to tr("Until I resume"))

/** What a pause does, in one line. */
val PAUSE_MEANS get() = tr("Everything goes out directly, kill switches too")

fun pauseBody(minutes: Int): String = JSONObject().put("minutes", minutes).toString()

/**
 * What the notification and the Quick Settings tile show, as the Mac's
 * menu bar icon does (SnakeKit MenuSummary.State). Android has no
 * separate helper, so there is no "helper not running" state, and "off"
 * means the VPN is not running.
 */
enum class SnakeState(val dimmed: Boolean) {
    /** Policies apply and every tunnel in use is connected. */
    ROUTING(false),
    /** Connected mode at home: the router carries the traffic. */
    AT_HOME(false),
    /** A tunnel is restarting or has not heard from its server yet. */
    CONNECTING(false),
    /** A tunnel reports an error. */
    TROUBLE(false),
    /** Paused: everything goes out directly for a while. */
    PAUSED(true),
    OFF(true),
}

/** The state, and one line that says it (the notification's title). */
data class StateSummary(val state: SnakeState, val title: String, val text: String)

fun Status.summary(routing: Boolean): StateSummary {
    if (!routing) return StateSummary(SnakeState.OFF, tr("Snake is off"), "")
    paused?.let { return StateSummary(SnakeState.PAUSED, it.text(), tr("{0}. Tunnels stay connected.", PAUSE_MEANS)) }
    // In connected mode the router carries the traffic at home, so a resting
    // tunnel of this device is no trouble there. Tunnels no policy uses are not running:
    // no trouble either (on the Mac every listed tunnel is in use).
    val atHome = mode == MODE_CONNECTED && home.state == "home"
    val broken = if (atHome) emptyList() else tunnels.filter { !it.isRestarting && it.error.isNotEmpty() }
    val waiting = if (atHome) emptyList() else tunnels.filter { it.isRestarting || (it.running && it.lastHandshake.isEmpty()) }
    return when {
        broken.isNotEmpty() -> StateSummary(
            SnakeState.TROUBLE,
            if (broken.size == 1) tr("{0} has a problem", broken[0].label) else tr("{0} tunnels have a problem", broken.size),
            capital(broken[0].error),
        )
        atHome -> StateSummary(SnakeState.AT_HOME, tr("Snake is routing, at home"), if (extensionPaused) tr("An extension is paused") else tr("The router carries the traffic"))
        waiting.isNotEmpty() -> StateSummary(
            SnakeState.CONNECTING,
            if (waiting.any { it.isRestarting }) tr("Restarting {0}", waiting.first { it.isRestarting }.label) else tr("Connecting {0}", waiting[0].label),
            tr("Tap to see what goes where"),
        )
        else -> StateSummary(SnakeState.ROUTING, tr("Snake is routing"), if (extensionPaused) tr("An extension is paused") else tr("Tap to see what goes where"))
    }
}
