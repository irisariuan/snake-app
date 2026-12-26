package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject

// Named ways out that policies share (snake-core config.Exit), the same as
// mac/Sources/SnakeKit/Exits.swift. A policy says what it catches, its exit
// where that goes, and a profile which exit a policy has while it runs.

enum class ExitKind(val word: String) { TUNNELS(""), ROUTER("router"), DIRECT("direct"), BLOCK("block") }

/** What an exit brought from another device names and this one lacks (config.Missing). */
data class Missing(val kind: String, val name: String = "", val type: String = "", val rest: Map<String, String> = emptyMap()) {
    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        put("kind", kind)
        if (name.isNotEmpty()) put("name", name)
        if (type.isNotEmpty()) put("type", type)
    }

    /** Another device uses its own tunnel here, and this one has none (SyncOwn.swift). */
    val isElsewhere: Boolean get() = kind == TUNNEL && type == "own"

    companion object {
        const val TUNNEL = "tunnel"
        const val ROUTER = "router"
        const val CHOICE = "choice"
        fun from(o: JSONObject) = Missing(o.optString("kind"), o.optString("name"), o.optString("type"), o.rest(setOf("kind", "name", "type")))
    }
}

/**
 * A policy with an exit takes nothing of its own older settings (action to
 * otherRouters, tunnels, killSwitch, country, selection, leak), nor of its
 * folder's or the Default page's. The core writes those itself, for older
 * programs.
 */
data class Exit(
    val id: String,
    val name: String,
    val kind: ExitKind = ExitKind.TUNNELS,
    /** With a router they are used while its tunnel cannot be. */
    val tunnels: List<String> = emptyList(),
    /** As Policy.selection and Policy.country. */
    val selection: String = "",
    val country: String = "",
    /** Blocks instead of going out directly. */
    val killSwitch: Boolean = false,
    val leak: Leak = Leak(),
    /** The saved router's key, its policy ("": its own rules decide) and the tunnel picked in that. */
    val router: String = "",
    val routerPolicy: String = "",
    val routerTunnel: String = "",
    /** FALLBACK_BLOCK: not the tunnels while the router cannot be reached. */
    val fallback: String = "",
    val missing: List<Missing> = emptyList(),
    val rest: Map<String, String> = emptyMap(),
) {
    val isBuiltIn: Boolean get() = id == DIRECT_ID || id == BLOCK_ID

    /**
     * Nothing leaves without its way, by its settings. "Block" while the
     * router cannot be reached means the kill switch too: on the router's own
     * network only that counts.
     */
    val blocksOtherwise: Boolean get() = killSwitch || kind == ExitKind.ROUTER && fallback == FALLBACK_BLOCK

    /** The same, or as something it names is not on this device. */
    val holds: Boolean get() = blocksOtherwise || missing.isNotEmpty()

    /** It goes by the order of its tunnels, not by what they measure. */
    val ordered: Boolean get() = selection.isEmpty() || selection == "priority"

    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        put("id", id)
        put("name", name)
        if (kind != ExitKind.TUNNELS) put("kind", kind.word)
        if (tunnels.isNotEmpty()) put("tunnels", JSONArray(tunnels))
        if (selection.isNotEmpty()) put("selection", selection)
        if (country.isNotEmpty()) put("expected_country", country)
        if (killSwitch) put("kill_switch", true)
        if (!leak.isEmpty) put("leak", leak.toJson())
        if (router.isNotEmpty()) put("router", router)
        if (routerPolicy.isNotEmpty()) put("router_policy", routerPolicy)
        if (routerTunnel.isNotEmpty()) put("router_tunnel", routerTunnel)
        if (fallback.isNotEmpty()) put("fallback", fallback)
        if (missing.isNotEmpty()) put("missing", JSONArray().also { a -> missing.forEach { a.put(it.toJson()) } })
    }

    /** The policy as this exit has it route. */
    fun give(p: Policy): Policy = p.withoutOlder().copy(
        tunnels = tunnels, selection = selection, country = country, leak = leak,
        killSwitch = holds || kind == ExitKind.DIRECT,
        action = when (kind) {
            ExitKind.TUNNELS -> ""
            ExitKind.ROUTER -> ACTION_VIA
            ExitKind.DIRECT -> ACTION_DIRECT
            ExitKind.BLOCK -> ACTION_BLOCK
        },
        via = if (kind == ExitKind.ROUTER) router else "",
        viaFallback = if (kind == ExitKind.ROUTER) fallback else "",
        atRouters = when {
            kind != ExitKind.ROUTER || router.isEmpty() -> emptyMap()
            routerPolicy.isEmpty() -> mapOf(router to Place(PLACE_ROUTER_DECIDES))
            else -> mapOf(router to Place(PLACE_ROUTER_POLICY, routerPolicy = routerPolicy, routerTunnel = routerTunnel))
        },
        otherRouters = when (kind) {
            ExitKind.TUNNELS -> Place(ACTION_TUNNEL)
            ExitKind.ROUTER -> Place(ACTION_VIA, via = router)
            ExitKind.DIRECT -> Place(ACTION_DIRECT)
            ExitKind.BLOCK -> Place(ACTION_BLOCK)
        },
    )

    companion object {
        /** The two that are always there and not in the settings. */
        const val DIRECT_ID = "direct"
        const val BLOCK_ID = "block"
        val direct: Exit get() = Exit(DIRECT_ID, tr("Direct"), ExitKind.DIRECT)
        val block: Exit get() = Exit(BLOCK_ID, tr("Block"), ExitKind.BLOCK)

        // In the place of an exit's id, until the settings are saved
        // (Config.settleExits): one that is only this tunnel or router.
        fun onlyTunnel(id: String) = "tunnel:$id"
        fun onlyRouter(key: String) = "router:$key"

        private val known = setOf(
            "id", "name", "kind", "tunnels", "selection", "expected_country", "kill_switch", "leak", "router", "router_policy",
            "router_tunnel", "fallback", "missing",
        )

        fun from(o: JSONObject): Exit {
            val kind = o.optString("kind")
            return Exit(
                id = o.optString("id"),
                name = o.optString("name"),
                kind = ExitKind.entries.firstOrNull { it.word == kind } ?: ExitKind.TUNNELS,
                tunnels = o.strings("tunnels"),
                selection = o.optString("selection"),
                country = o.optString("expected_country"),
                killSwitch = o.optBoolean("kill_switch"),
                leak = Leak.from(o.optJSONObject("leak")),
                router = o.optString("router"),
                routerPolicy = o.optString("router_policy"),
                routerTunnel = o.optString("router_tunnel"),
                fallback = o.optString("fallback"),
                missing = o.objects("missing").map(Missing::from),
                rest = o.rest(known),
            )
        }
    }
}

/** Without the settings that its exit replaces. */
fun Policy.withoutOlder(): Policy = copy(
    action = "", via = "", viaFallback = "", atRouters = emptyMap(), otherRouters = Place(), tunnels = emptyList(), routerPolicy = "",
    groupPolicies = emptyMap(), killSwitch = null, leak = Leak(), selection = "", country = "", rest = rest - "missing",
)

/** Where a new exit and a new policy start: encrypted DNS that would get around the tunnel is refused, and calls go the way of their site. */
internal val usualLeak = Leak(blockDot = true, blockDoh = true, webRtc = true)

/**
 * These as they are sent. Whoever sends exits it knows says so, or the core
 * takes it for an older program and goes by the older settings.
 */
fun Config.sent(): JSONObject = toJson().also { if (useExits) it.put("exits_known", true) }

// Reading

/** The exit with this id, also the two built in ones, and one that is made only when the settings are saved. */
fun Config.exit(id: String?): Exit? = when {
    id.isNullOrEmpty() -> null
    id == Exit.DIRECT_ID -> Exit.direct
    id == Exit.BLOCK_ID -> Exit.block
    else -> exits.firstOrNull { it.id == id } ?: exitToMake(id)
}

/**
 * The exit a policy has while a profile runs (null: none does). "": it goes
 * by its own settings, as one followed from a router does.
 */
fun Config.exitOf(p: Policy, profileId: Int?): String {
    if (p.from != null) return ""
    return profileId?.let { profile(it) }?.exits?.get(p.id)?.ifEmpty { null } ?: p.exit
}

/** The policy as it routes while a profile runs. */
fun Config.effective(p: Policy, profileId: Int?): Policy {
    val e = exit(exitOf(p, profileId))
    if (e != null) return e.give(p).let { it.copy(leak = chosen(it.leak)) }
    val above = inherited(p)
    return p.copy(tunnels = tunnelsOf(p), killSwitch = killSwitchOf(p), leak = chosen(p.leak).over(above.leak))
}

/** The policies that have this exit somewhere, on or not. */
fun Config.policiesWithExit(id: String): List<Policy> =
    policies.filter { p -> p.from == null && (p.exit == id || profiles.any { it.exits[p.id] == id }) }

/** Where an exit leads, in a few words. here: AppModel.here. */
fun Config.summary(e: Exit, here: String): String {
    val named = e.tunnels.mapNotNull { tunnel(it)?.name } +
        e.missing.filter { it.kind == Missing.TUNNEL }.map { tr("{0} (not on {1})", it.name, here) }
    val list = named.joinToString(if (e.ordered) tr(", then ") else ", ")
    return when (e.kind) {
        ExitKind.DIRECT -> tr("Out as it is, without a tunnel")
        ExitKind.BLOCK -> if (e.killSwitch) tr("Refused, also while Snake is paused") else tr("Refused")
        ExitKind.TUNNELS -> list.ifEmpty { tr("No tunnel chosen yet") }
        ExitKind.ROUTER -> {
            val name = savedRouter(e.router)?.label ?: e.missing.firstOrNull { it.kind == Missing.ROUTER }?.name ?: tr("a router not saved here")
            val what = if (e.routerPolicy.isEmpty()) tr("{0}, by its own rules", name) else tr("{0}, by its policy “{1}”", name, e.routerPolicy)
            what + when {
                e.fallback == FALLBACK_BLOCK -> tr(", else blocked")
                list.isEmpty() -> ""
                else -> tr(", else ") + list
            }
        }
    }
}

/** The same, with what happens while that cannot be used. */
fun Config.detail(e: Exit, here: String): String = buildList {
    add(summary(e, here))
    if (e.country.isNotEmpty()) add(tr("only in {0}", countryName(e.country)))
    if (e.kind == ExitKind.TUNNELS || e.kind == ExitKind.ROUTER) add(if (e.holds) tr("else blocked") else tr("else out directly"))
}.joinToString(" · ")

// Choosing

/** The saved tunnels and routers that no exit is about alone. */
val Config.tunnelsWithoutExit: List<Tunnel>
    get() = tunnels.filter { t -> exits.none { it.kind == ExitKind.TUNNELS && it.tunnels == listOf(t.id) } }
val Config.routersWithoutExit: List<RouterLink>
    get() = routers.filter { r -> exits.none { it.kind == ExitKind.ROUTER && it.router == r.key } }

/** The ways out to choose from: their ids, and what they are called. */
fun Config.exitChoices(chosen: String): List<Pair<String, String>> = buildList {
    if (chosen.isNotEmpty() && exit(chosen) == null) add(chosen to tr("An exit that is gone"))
    exits.forEach { add(it.id to it.name) }
    add(Exit.DIRECT_ID to tr("Direct"))
    add(Exit.BLOCK_ID to tr("Block"))
    tunnelsWithoutExit.forEach { add(Exit.onlyTunnel(it.id) to tr("Tunnel {0}", it.label)) }
    routersWithoutExit.forEach { add(Exit.onlyRouter(it.key) to tr("Router {0}", it.label)) }
}

private fun Config.exitToMake(id: String): Exit? {
    tunnels.firstOrNull { Exit.onlyTunnel(it.id) == id }?.let { return newExit(it.name).copy(id = id, tunnels = listOf(it.id)) }
    routers.firstOrNull { Exit.onlyRouter(it.key) == id }?.let { return newExit(it.label).copy(id = id, kind = ExitKind.ROUTER, router = it.key) }
    return null
}

/** Makes the exits that were chosen by a tunnel or router alone. */
fun Config.settleExits(): Config {
    var c = this
    for (tag in (policies.map { it.exit } + profiles.flatMap { it.exits.values }).distinct().sorted()) {
        val e = c.exits.none { it.id == tag }.let { if (it) c.exitToMake(tag) else null } ?: continue
        val same = c.exits.firstOrNull {
            it.kind == e.kind && it.tunnels == e.tunnels && it.router == e.router && it.killSwitch == e.killSwitch &&
                (e.kind == ExitKind.TUNNELS || it.routerPolicy.isEmpty())
        }
        val id = same?.id ?: c.nextExitId()
        if (same == null) c = c.copy(exits = c.exits + e.copy(id = id))
        c = c.replaceExit(tag, id)
    }
    return c
}

private fun Config.replaceExit(old: String, new: String): Config = copy(
    policies = policies.map { if (it.exit == old) it.copy(exit = new) else it },
    profiles = profiles.map { p -> if (old in p.exits.values) p.copy(exits = p.exits.mapValues { if (it.value == old) new else it.value }) else p },
)

private fun Config.nextExitId(): String = generateSequence(1) { it + 1 }.map { "e$it" }.first { id -> exits.none { it.id == id } }

/** Whether another exit has this name: the core refuses two alike. */
fun Config.exitNameTaken(name: String, except: String? = null): Boolean {
    val k = name.trim().lowercase()
    return k.isNotEmpty() && exits.any { it.id != except && it.name.trim().lowercase() == k }
}

/** A new exit, not saved yet. Nothing leaves without its tunnel. */
fun Config.newExit(name: String = ""): Exit {
    val free = if (!exitNameTaken(name)) name else generateSequence(2) { it + 1 }.map { "$name $it" }.first { !exitNameTaken(it) }
    return Exit(nextExitId(), free, killSwitch = true, leak = usualLeak)
}

/**
 * The exit a new policy starts with: the person's first one that lets
 * nothing out without its tunnel, else a tunnel without an exit, else what
 * there is. "": there is none to choose yet.
 */
internal fun Config.usualExit(): String {
    val own = exits.filter { it.kind == ExitKind.TUNNELS && it.tunnels.isNotEmpty() }
    return own.firstOrNull { it.holds }?.id
        ?: tunnelsWithoutExit.firstOrNull { it.enabled }?.let { Exit.onlyTunnel(it.id) }
        ?: own.firstOrNull()?.id
        ?: exits.firstOrNull { it.kind == ExitKind.ROUTER }?.id
        ?: routers.firstOrNull()?.let { Exit.onlyRouter(it.key) }
        ?: ""
}

// Changing

/** With an exit, new or changed. */
fun Config.withExit(exit: Exit): Config {
    var e = exit.copy(name = exit.name.trim())
    e = e.copy(killSwitch = e.blocksOtherwise)
    if (e.kind != ExitKind.ROUTER) e = e.copy(router = "", routerPolicy = "", routerTunnel = "", fallback = "", missing = e.missing.filter { it.kind != Missing.ROUTER })
    if (e.kind == ExitKind.DIRECT || e.kind == ExitKind.BLOCK) e = e.copy(tunnels = emptyList(), selection = "", country = "", missing = emptyList())
    // What another device uses here was settled by choosing.
    if (e.tunnels.isNotEmpty()) e = e.copy(missing = e.missing.filter { !it.isElsewhere })
    // It was blocked for want of a way: until it has one.
    val ends = tunnel(savedRouter(e.router)?.tunnel ?: "") != null
    if (e.tunnels.isNotEmpty() || e.kind == ExitKind.ROUTER && (ends || e.fallback == FALLBACK_BLOCK)) e = e.copy(missing = e.missing.filter { it.kind != Missing.CHOICE })
    return copy(exits = if (exits.any { it.id == e.id }) exits.map { if (it.id == e.id) e else it } else exits + e)
}

/** Without an exit; the policies that had it get another. */
fun Config.withoutExit(id: String, other: String): Config {
    val c = replaceExit(id, other).copy(exits = exits.filter { it.id != id })
    val own = c.policies.associate { it.id to it.exit }
    return c.copy(profiles = c.profiles.map { p -> p.copy(exits = p.exits.filter { (policy, exit) -> own[policy] != exit }) })
}

/** Without a policy, and what the profiles say about it: the next new one may get its number. */
fun Config.withoutPolicy(id: Int): Config = copy(
    policies = policies.filter { it.id != id },
    profiles = profiles.map { p -> p.copy(policies = p.policies - id, exits = p.exits - id) },
)

/** The tunnels an exit goes through: those tried for one connection. */
private fun Config.wayOf(e: Exit): List<String> = when (e.kind) {
    ExitKind.TUNNELS -> e.tunnels
    ExitKind.ROUTER -> listOfNotNull(savedRouter(e.router)?.tunnel?.ifEmpty { null }) + if (e.fallback == FALLBACK_BLOCK) emptyList() else e.tunnels
    else -> emptyList()
}

/**
 * The exits that keep a tunnel from being deleted: those that name it, and
 * those left without any tunnel that is on when it goes. An exit that is
 * only this tunnel and that no policy has goes with it.
 */
fun Config.exitsKeeping(tunnel: String): List<Exit> {
    val on = tunnels.filter { it.enabled && it.id != tunnel }.map { it.id }.toSet()
    return exits.filter { e ->
        val way = wayOf(e)
        tunnel in way && !goesWith(e, tunnel) && (tunnel in e.tunnels || way.none { it in on })
    }
}

private fun Config.goesWith(e: Exit, tunnel: String): Boolean =
    e.kind == ExitKind.TUNNELS && e.tunnels == listOf(tunnel) && policiesWithExit(e.id).isEmpty()

/** Without a tunnel that nothing keeps (deleteProblem). */
fun Config.withoutTunnel(id: String): Config = copy(
    exits = exits.filter { !goesWith(it, id) }.map { if (id in it.tunnels) it.copy(tunnels = it.tunnels - id) else it },
    tunnels = tunnels.filter { it.id != id },
)

/**
 * What went to the router uses the exit's tunnels now; without any it is
 * blocked if it was not to leave without one, else it goes out directly, as
 * it did while the router could not be reached.
 */
internal fun Config.takeRouterFromExits(key: String): Config = exits.filter { it.kind == ExitKind.ROUTER && it.router == key }.fold(this) { c, e ->
    // One that waits for something is blocked now, and stays so.
    val strict = e.holds
    if (e.tunnels.isEmpty() && e.missing.none { it.kind == Missing.TUNNEL } || c.policiesWithExit(e.id).isEmpty()) {
        c.withoutExit(e.id, if (strict) Exit.BLOCK_ID else Exit.DIRECT_ID)
    } else {
        val missing = e.missing.filter { it.kind != Missing.ROUTER }
        val left = e.copy(
            // What is still missing blocks already, only here.
            kind = ExitKind.TUNNELS, killSwitch = e.blocksOtherwise || strict && missing.isEmpty(), router = "", routerPolicy = "", routerTunnel = "", fallback = "",
            missing = missing,
        )
        c.copy(exits = c.exits.map { if (it.id == e.id) left else it })
    }
}

/** What a policy does in the profile. null: off; "": on, through the exit it had. */
fun Profile.withWay(exit: String?, p: Policy): Profile = when {
    exit == null -> copy(policies = policies - p.id)
    else -> copy(
        policies = if (p.id in policies) policies else policies + p.id,
        exits = if (exit.isEmpty()) exits else if (exit == p.exit) exits - p.id else exits + (p.id to exit),
    )
}

/**
 * Where a policy is on, and which exit it has there, while its editor is
 * open: Policy.enabled and Policy.exit are for while no profile runs.
 */
data class PolicyExits(
    /** The profiles it is in. */
    val profiles: Set<Int>,
    /** Those where it has another exit than its own. */
    val other: Map<Int, String> = emptyMap(),
    /** The profiles there were when this was read (meeting). null: all. */
    val known: Set<Int>? = null,
) {
    /**
     * With what came since: the profiles, and the exits that were made of the
     * policy's settings while it had none here.
     */
    fun meeting(c: Config, p: Policy): Pair<Policy, PolicyExits> {
        val new = known?.let { k -> c.profiles.filter { it.id !in k } } ?: emptyList()
        if (new.isEmpty() && p.exit.isNotEmpty()) return p to this
        val now = c.policies.firstOrNull { it.id == p.id }
        // Exits still to be made: its own in the new profiles come with them.
        val waits = c.useExits && now != null && now.from == null && now.exit.isEmpty()
        val met = if (waits) this else copy(known = known?.plus(new.map { it.id }))
        if (now == null) return p to met
        val way = met.copy(profiles = profiles + new.filter { p.id in it.policies }.map { it.id })
        if (p.from != null || now.exit.isEmpty()) return p to way
        val unread = p.exit.isEmpty()
        val own = if (unread) now.exit else p.exit
        // On by its own exit, it goes on that way.
        val more = (if (unread) c.profiles else new).associate { it.id to (it.exits[p.id]?.ifEmpty { null } ?: now.exit.takeIf { _ -> p.id in it.policies }) }
        val exits = other.filterKeys { it !in more } + more.mapNotNull { (id, exit) -> exit?.let { id to it } }
        return p.copy(exit = own) to way.copy(other = exits.filterValues { it != own })
    }

    fun isOn(p: Policy, profile: Int?): Boolean = if (profile == null) p.enabled else profile in profiles

    fun exit(p: Policy, profile: Int?): String = profile?.let { other[it] } ?: p.exit

    /** The one exit it has wherever it is on; "": several, or none yet. */
    fun single(p: Policy): String =
        (profiles.map { exit(p, it) } + if (p.enabled || profiles.isEmpty()) listOf(p.exit) else emptyList()).toSet().singleOrNull() ?: ""

    // Chosen here, whenever the profile came.
    fun switched(on: Boolean, p: Policy, profile: Int?): Pair<Policy, PolicyExits> =
        if (profile == null) p.copy(enabled = on) to this
        else p to copy(profiles = if (on) profiles + profile else profiles - profile, known = known?.plus(profile))

    /** On, through this exit. */
    fun choosing(id: String, p: Policy, profile: Int?): Pair<Policy, PolicyExits> {
        val (on, way) = switched(true, p, profile)
        if (profile != null && p.exit.isNotEmpty()) return on to way.copy(other = if (id == p.exit) other - profile else other + (profile to id))
        // What the profiles do stays as it was.
        val kept = if (p.exit.isEmpty()) emptyMap() else way.profiles.filter { it !in other }.associateWith { p.exit }
        return on.copy(exit = id) to way.copy(other = (other + kept).filterValues { it != id })
    }

    /** The same everywhere. */
    fun choosingAll(id: String, p: Policy): Pair<Policy, PolicyExits> = p.copy(exit = id) to copy(other = emptyMap(), known = known?.plus(profiles))
}

fun Config.waysOf(policy: Int): PolicyExits =
    PolicyExits(profilesUsing(policy), profiles.filter { !it.exits[policy].isNullOrEmpty() }.associate { it.id to it.exits.getValue(policy) }, profiles.map { it.id }.toSet())

/** With where a policy is on and its exits; its own is in the policy. */
fun Config.withWays(way: PolicyExits, policy: Int): Config {
    val own = policies.firstOrNull { it.id == policy } ?: return this
    val c = withPolicyIn(policy, way.profiles)
    if (own.from != null) return c
    return c.copy(profiles = c.profiles.map { p ->
        val id = way.other[p.id]
        p.copy(exits = if (id == null || id == own.exit) p.exits - policy else p.exits + (policy to id))
    })
}

/** The settings go by exits, and the core has made them. */
val Config.hasExits: Boolean get() = useExits && policies.all { it.from != null || it.exit.isNotEmpty() }

/**
 * A profile from its editor, which opened (as was) before the core had made
 * the exits: with what was made of it since, and the person's own changes.
 * Some of its routers may have a profile of their own now.
 */
fun Config.withMade(profile: Profile, was: Profile): Profile {
    val now = profile(profile.id)?.takeIf { useExits } ?: return profile
    val taken = profiles.filter { it.id != profile.id }.flatMap { it.routers }.intersect(was.routers.toSet())
    val changed = (was.exits.keys + profile.exits.keys).filter { was.exits[it] != profile.exits[it] }
    val exits = now.exits - changed.toSet() + profile.exits.filterKeys { it in changed }
    return profile.copy(exits = exits, rest = if (profile.rest == was.rest) now.rest else profile.rest, routers = profile.routers - taken)
}

/** With a policy from its editor that is there already. */
fun Config.saving(policy: Policy, way: PolicyExits): Config {
    val (p, met) = way.meeting(this, policy)
    return copy(policies = policies.map { if (it.id == p.id) p else it }).withWays(met, p.id)
}

/** With a switch or an exit of the profile table; profile null: while none runs. */
fun Config.withWay(exit: String?, p: Policy, profileId: Int?): Config {
    val own = policies.firstOrNull { it.id == p.id } ?: return this
    val prof = profileId?.let { profile(it) }
    if (prof != null) return replaceProfile(prof.withWay(exit, own))
    val (new, way) = if (exit.isNullOrEmpty()) waysOf(p.id).switched(exit != null, own, null) else waysOf(p.id).choosing(exit, own, null)
    return copy(policies = policies.map { if (it.id == new.id) new else it }).withWays(way, p.id)
}
