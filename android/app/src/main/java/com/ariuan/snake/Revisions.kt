package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject

// A computer's settings can be changed by several apps: its own and those
// that manage it. A save names the revision of the settings it was made
// from, and the computer refuses it when they changed meanwhile (the same
// as mac/Sources/SnakeKit/Revisions.swift). This phone's own saves name one
// only while it syncs with other devices (Sync.kt), or routes by rules that start
// by the clock: then its core changes the settings at any time, and a save made
// from older ones would undo that here and on the other devices. What the core changes for a followed router
// (Follow.kt), it keeps by itself.

/** This app's own saves: the revision each was made from, and made. */
class Revisions {
    private val next = HashMap<String, String>()

    /** The revision that settings made from old are to be saved on: the saves this app made since are in them already. */
    @Synchronized
    fun newest(old: String?): String? {
        var r = old ?: return null
        while (true) r = next[r] ?: return r
    }

    @Synchronized
    fun saved(from: String?, made: String?) {
        if (from == null || made == null || from == made) return
        next[from] = made
        // Never round in circles, should one come back.
        next.remove(made)
    }
}

/** The settings in a computer's answer. */
fun Config.Companion.answer(text: String): Config {
    val there = JSONObject(text)
    val revision = there.optString("revision").ifEmpty { null }
    there.remove("revision")
    val c = parse(there.toString())
    return c.copy(revision = revision, newer = lacks(c.toJson(), there))
}

/**
 * These, from the core, are what was sent as the core saves it: it leaves
 * out what is empty and what names a thing that is gone.
 */
fun Config.holds(sent: Config): Boolean = tidied(sent) == sent.tidied(sent)

/**
 * As config.Validate and validateProfiles in snake-core leave them, in values
 * that can be compared, without what it makes of sent by itself: the exits of
 * policies that have none, with the profiles these need.
 */
private fun Config.tidied(sent: Config): Any? {
    val made = if (sent.useExits) sent.policies.filter { it.from == null && it.exit.isEmpty() }.map { it.id }.toSet() else emptySet()
    if (made.isNotEmpty()) {
        val hasExit = sent.exits.map { it.id }.toSet()
        val hadProfile = sent.profiles.map { it.id }.toSet()
        return copy(
            policies = policies.map { if (it.id in made) it.withoutOlder().copy(exit = "") else it },
            exits = exits.filter { it.id in hasExit },
            profiles = profiles.filter { it.id in hadProfile }.map { it.copy(routers = emptyList(), exits = it.exits - made, rest = it.rest - "beside") },
            defaultProfile = 0,
        ).tidiedAlone()
    }
    return tidiedAlone()
}

private fun Config.tidiedAlone(): Any? {
    val hasTunnel = tunnels.map { it.id }.toSet()
    val hasRouter = routers.map { it.key }.toSet()
    val hasPolicy = policies.map { it.id }.toSet()
    val hasFolder = folders.map { it.name }.toSet()
    val hasProfile = profiles.map { it.id }.toSet()
    fun Settings.kept() = copy(tunnels = tunnels.filter { it in hasTunnel })
    val c = copy(
        otherDns = otherDns.takeIf { it in hasTunnel } ?: "",
        global = global.kept(),
        folders = folders.map { it.copy(settings = it.settings.kept(), parent = it.parent.takeIf { p -> p in hasFolder } ?: "") },
        // The core writes the older settings of a policy by its exit.
        policies = policies.map { p -> (if (p.exit.isEmpty()) p else p.withoutOlder()).let { q -> q.copy(tunnels = q.tunnels.filter { it in hasTunnel }) } },
        exits = exits.map { e -> e.copy(tunnels = e.tunnels.filter { it in hasTunnel }) },
        routers = routers.map { it.copy(tunnel = it.tunnel.takeIf { t -> t in hasTunnel } ?: "") },
        profiles = profiles.map { p ->
            p.copy(
                name = p.name.trim(),
                policies = p.policies.filter { it in hasPolicy }.distinct(),
                routers = p.routers.filter { it in hasRouter }.distinct(),
                exits = p.exits.filterKeys { it in hasPolicy },
            )
        },
        defaultProfile = defaultProfile.takeIf { it in hasProfile } ?: 0,
        profilePick = profilePick.takeIf { it in hasProfile } ?: 0,
        profileSwitches = true,
        mitm = mitm?.let {
            it.copy(
                keepBodies = it.keepBodies.takeIf { most -> most != 0L },
                onlyWatched = it.onlyWatched.takeIf { only -> only == true },
                acceptIncoming = it.acceptIncoming.takeIf { all -> all == true },
            )
        },
    )
    return plain(c.toJson())
}

/** JSON as maps and lists without what is empty: those can be compared. */
private fun plain(value: Any?): Any? = when (value) {
    is JSONObject -> value.keys().asSequence().associateWith { plain(value.opt(it)) }.filterValues { !isEmpty(it) }
    is JSONArray -> (0 until value.length()).map { plain(value.opt(it)) }
    // 1 and 1L are the same number.
    is Number -> value.toDouble()
    else -> value
}

private fun isEmpty(value: Any?): Boolean = when (value) {
    null, JSONObject.NULL -> true
    is Map<*, *> -> value.isEmpty()
    is List<*> -> value.isEmpty()
    is JSONObject -> value.length() == 0
    is JSONArray -> value.length() == 0
    else -> false
}

/**
 * Something set in there is missing in known, what this app would write
 * back. One that is off or 0 counts: left out it may mean on.
 */
private fun lacks(known: Any?, there: Any?): Boolean = when (there) {
    is JSONObject -> {
        val k = known as? JSONObject ?: JSONObject()
        there.keys().asSequence().any { name ->
            if (k.has(name)) lacks(k.opt(name), there.opt(name)) else !isEmpty(there.opt(name)) && !isLeftOver(name, there)
        }
    }
    is JSONArray -> {
        val k = known as? JSONArray ?: JSONArray()
        there.length() > k.length() || (0 until there.length()).any { lacks(k.opt(it), there.opt(it)) }
    }
    else -> false
}

/** The rest of an earlier choice, which says nothing beside the action chosen now: this app leaves it out. */
private fun isLeftOver(name: String, of: JSONObject): Boolean = when (name) {
    // Said outright: no kind is the same.
    "kind" -> of.optString("kind") == "tunnels"
    "via", "via_fallback" -> of.optString("action") != ACTION_VIA
    "router_policy", "router_tunnel" -> of.has("action") && of.optString("action") != PLACE_ROUTER_POLICY
    else -> false
}
