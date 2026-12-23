package com.ariuan.snake

import org.json.JSONObject
import java.time.Instant
import java.time.OffsetDateTime

// Following a router (snake-core daemon/follow.go): a profile of this device
// has the policies of a saved router that apply to it, also away from home,
// and goes along with their changes. The router's owner allows it on the
// router's page. What is the router's is marked "from"; the switches, the
// folder and the place in the list are the person's. The same as
// mac/Sources/SnakeKit/Follow.swift.

/** Where a policy, a profile or a rule list comes from. */
data class Origin(
    /** The saved router's key. */
    val router: String,
    /** A policy's number at the router. */
    val id: Int = 0,
    /** A rule list's name at the router. */
    val name: String = "",
    val rest: Map<String, String> = emptyMap(),
) {
    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        put("router", router)
        if (id != 0) put("id", id)
        if (name.isNotEmpty()) put("name", name)
    }

    companion object {
        private val known = setOf("router", "id", "name")

        /** null: it is this device's own. */
        fun of(o: JSONObject): Origin? =
            o.optJSONObject("from")?.let { Origin(it.optString("router"), it.optInt("id"), it.optString("name"), it.rest(known)) }
    }
}

/** A router the device follows, or asked to. */
data class FollowStatus(
    val router: String,
    /** ok, waiting, refused or ended (nobody answered). */
    val state: String,
    /** The profile with its policies; 0 until the router's owner decided. */
    val profile: Int = 0,
    /** Why the router was not reached, or its policies are not used. */
    val problem: String = "",
    /** The router takes changes of its policies from this device. */
    val mayEdit: Boolean = false,
    /** When the router answered last, and when its policies changed. */
    val checked: Instant? = null,
    val changed: Instant? = null,
) {
    val isWaiting: Boolean get() = state == WAITING

    /** In a few words, for the list of routers. */
    val text: String
        get() = when (state) {
            OK -> if (problem.isEmpty()) tr("Followed") else tr("Followed, with a problem")
            WAITING -> tr("Waiting to be allowed")
            REFUSED -> tr("Not allowed")
            else -> tr("Not answered")
        }

    companion object {
        const val OK = "ok"
        const val WAITING = "waiting"
        const val REFUSED = "refused"

        fun from(o: JSONObject) = FollowStatus(
            router = o.optString("router"),
            state = o.optString("state"),
            profile = o.optInt("profile"),
            problem = o.optString("problem"),
            mayEdit = o.optBoolean("may_edit"),
            checked = instant(o.optString("checked")),
            changed = instant(o.optString("changed")),
        )

        private fun instant(text: String): Instant? = runCatching { OffsetDateTime.parse(text).toInstant() }.getOrNull()
    }
}

/** All there is to show of a followed router. */
data class FollowDetail(
    val router: String,
    /** How many of the router's policies are for other devices. */
    val others: Int = 0,
    val tunnels: List<Tunnel> = emptyList(),
    val policies: List<Notes> = emptyList(),
) {
    /** A tunnel of the router, and what it is on this device. */
    data class Tunnel(
        val id: String,
        val name: String,
        /** A tunnel of the device, VIA, BLOCK or "": the one of the same name. */
        val choice: String,
        /** What that comes to. */
        val now: String,
    )

    /** What of a policy is not here as on the router. */
    data class Notes(
        /** The policy here. */
        val id: Int,
        val notes: List<String>,
        /**
         * Its kill switch is on here whatever the router says, as a tunnel of
         * it is not on this device: it cannot be changed from here.
         */
        val killForced: Boolean,
    )

    /** With another choice for one tunnel. */
    fun choosing(tunnel: String, choice: String) =
        copy(tunnels = tunnels.map { if (it.id == tunnel) it.copy(choice = choice, now = choice.ifEmpty { it.now }) else it })

    /** The choices to send: those that are not automatic. */
    val choices: Map<String, String> get() = tunnels.filter { it.choice.isNotEmpty() }.associate { it.id to it.choice }

    companion object {
        /** Instead of a tunnel of the device. */
        const val VIA = "/via"
        const val BLOCK = "/block"

        fun from(o: JSONObject) = FollowDetail(
            router = o.optString("router"),
            others = o.optInt("others"),
            tunnels = o.objects("tunnels").map { Tunnel(it.optString("id"), it.optString("name"), it.optString("choice"), it.optString("now")) },
            policies = o.objects("policies").map { Notes(it.optInt("id"), it.strings("notes"), it.optBoolean("kill_forced")) },
        )
    }
}

/** The core's answer about what is followed. */
data class FollowInfo(
    /** What the router's page shows of this device. The code is empty before it asked a router. */
    val name: String,
    val code: String,
    val follows: List<FollowDetail>,
) {
    fun of(router: String): FollowDetail? = follows.firstOrNull { it.router == router }

    fun notes(policy: Int): FollowDetail.Notes =
        follows.flatMap { it.policies }.firstOrNull { it.id == policy } ?: FollowDetail.Notes(policy, emptyList(), false)

    companion object {
        fun parse(text: String): FollowInfo {
            val o = JSONObject(text)
            return FollowInfo(o.optString("name"), o.optString("code"), o.objects("follows").map(FollowDetail::from))
        }
    }
}

fun Status.following(router: String): FollowStatus? = follows.firstOrNull { it.router == router }

/** Whether changes of a followed policy are the router's to make now. */
fun Status.mayEdit(p: Policy): Boolean = p.from?.let { following(it.router) }?.mayEdit == true

/** The guess shown when a router is asked. */
fun Status.asking(router: String): Status {
    val f = following(router)?.copy(state = FollowStatus.WAITING, problem = "") ?: FollowStatus(router, FollowStatus.WAITING)
    return copy(follows = follows.filter { it.router != router } + f)
}

fun Status.notFollowing(router: String): Status = copy(follows = follows.filter { it.router != router })

/** The name of the router something is from. */
fun Config.routerName(from: Origin): String = savedRouter(from.router)?.label ?: tr("a router")

fun Config.policiesFrom(router: String): List<Policy> = policies.filter { it.from?.router == router }

/**
 * Following ended. remove: what was the router's goes; else it stays as the
 * person's own.
 */
fun Config.stopFollowing(router: String, remove: Boolean): Config {
    fun theirs(from: Origin?) = from?.router == router
    if (!remove) {
        return copy(
            policies = policies.map { if (theirs(it.from)) it.copy(from = null) else it },
            profiles = profiles.map { if (theirs(it.from)) it.copy(from = null) else it },
            ruleLists = ruleLists.map { if (theirs(it.from)) it.copy(from = null) else it },
        )
    }
    val gone = policiesFrom(router).map { it.id }.toSet()
    val c = profiles.filter { theirs(it.from) }.fold(this) { c, p -> c.withoutProfile(p.id) }
    val left = c.copy(
        policies = c.policies.filter { it.id !in gone },
        profiles = c.profiles.map { p -> p.copy(policies = p.policies.filter { it !in gone }) },
    )
    return left.copy(ruleLists = left.ruleLists.filter { !theirs(it.from) || left.policiesUsing(it.name).isNotEmpty() })
}

/** With what of a policy is the person's: the switch and the folder. */
fun Policy.keepingOwn(of: Policy): Policy = copy(enabled = of.enabled, folder = of.folder)

/** What an editor changes on the router is the same: all but what is the person's. */
fun Policy.sameOnRouter(other: Policy): Boolean = keepingOwn(other) == other

/**
 * With what this device keeps itself of a followed policy, as the editor
 * leaves it: its switch, its folder and its profiles. Only what was changed
 * since the editor opened it is taken from there, so nothing older than what
 * is here is saved.
 */
fun Config.savingOwn(p: Policy, opened: Policy, profiles: Set<Int>, were: Set<Int>): Config {
    val c = copy(
        policies = policies.map {
            if (it.id != p.id) it
            else it.copy(
                enabled = if (p.enabled != opened.enabled) p.enabled else it.enabled,
                folder = if (p.folder != opened.folder) p.folder else it.folder,
            )
        },
    )
    return c.withPolicyIn(p.id, c.profilesUsing(p.id) + (profiles - were) - (were - profiles))
}
