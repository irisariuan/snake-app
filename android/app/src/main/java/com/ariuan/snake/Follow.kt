package com.ariuan.snake

import org.json.JSONObject
import java.time.Instant
import java.time.OffsetDateTime

// Following a router (snake-core daemon/follow.go): a profile of this device
// has the policies of a saved router that apply to it, also away from home,
// and goes along with their changes. The router's owner allows it on the
// router's page. What is the router's is marked "from", also the folder its
// policies are in, which holds nothing else; the switches and the place of
// that folder are the person's. The same as mac/Sources/SnakeKit/Follow.swift.

/** Where a policy, a profile or a rule list comes from. */
data class Origin(
    /** The saved router's key. */
    val router: String,
    /** A policy's number at the router. */
    val id: Int = 0,
    /** The name of a rule list or an extension at the router. */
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
    /** Policies of the router that are left out here, as the person made them their own. */
    val own: List<Own> = emptyList(),
) {
    /** id: the policy's number at the router. */
    data class Own(val id: Int, val name: String)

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
            own = o.objects("own").map { Own(it.optInt("id"), it.optString("name")) },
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

/** The router whose policies the folder holds; null: an ordinary folder. */
fun Config.followedRouter(folder: String): RouterLink? = folder(folder)?.from?.let { savedRouter(it.router) }

/**
 * Shows a followed policy as the person's own, as the core will make it: in
 * the same profiles, next to the router's folder, with lists of its own
 * (snake-core daemon/followfit.go makeOwn).
 */
fun Config.makeOwn(id: Int, keep: Boolean): Config {
    val i = policies.indexOfFirst { it.id == id }
    val was = policies.getOrNull(i) ?: return this
    val router = was.from?.router ?: return this
    val holder = folder(was.folder)?.takeIf { it.from != null }
    val off = holder?.off == true
    val new = if (keep) newPolicy().id else id
    var c = this
    val lists = was.lists.map { name ->
        val (with, own) = c.withOwnList(name)
        c = with
        own
    }
    val asked = extensions.filter { it.from != null && was.domains.asking(it.name, "") != was.domains }
    val sites = asked.fold(was.domains) { sites, x ->
        val (with, own) = c.withOwnExtension(x)
        c = with
        sites.asking(x.name, own)
    }
    val own = was.copy(
        id = new, from = null, folder = if (holder != null) holder.parent else was.folder, lists = lists, domains = sites,
        enabled = was.enabled && !off, rest = was.rest - "uid",
    ).let { c.joined(it) }
    // Not between the router's: in front of them, or behind them when it was
    // the last, or takes all traffic and was not the first.
    val first = policies.indexOfFirst { it.from?.router == router }
    val last = policies.indexOfLast { it.from?.router == router }
    val to = if (i > first && (i == last || was.allTraffic)) last + 1 else first
    val left = if (keep) was.copy(enabled = false) else null
    c = c.copy(
        policies = policies.take(to).mapNotNull { if (it.id == id) left else it } + own + policies.drop(to).mapNotNull { if (it.id == id) left else it },
        profiles = profiles.map { p -> p.copy(policies = p.policies.mapNotNull { if (it != id) it else if (off) null else new }) },
    )
    if (keep) return c
    // A list that no policy of the router uses now goes, or is the person's
    // when a policy of theirs uses it.
    return c.copy(
        ruleLists = c.ruleLists.mapNotNull { l ->
            val users = c.policiesUsing(l.name)
            when {
                l.from == null || l.name !in was.lists || users.any { it.from != null } -> l
                users.isEmpty() -> null
                else -> l.copy(from = null)
            }
        },
        // The same with extensions.
        extensions = c.extensions.mapNotNull { x ->
            val users = c.policiesAsking(x.name)
            when {
                x !in asked || users.any { it.from != null } -> x
                users.isEmpty() -> null
                else -> x.copy(from = null)
            }
        },
    )
}

/**
 * A router's policy in version 2.1 that is the person's now has one text, with
 * the rules of its MITM tab in it. The router carried out the MITM rules in its
 * text, so here they wait for a yes (snake-core config.JoinTab, HoldTab). A tab
 * that the core has to upgrade first stays until its answer, and so does one
 * that may not fit in the text. The router did the same for its rule lists, so
 * those with MITM rules are asked about too.
 */
private fun Config.joined(p: Policy): Policy {
    val rules = mitmPart(p.mitm)
    val fits = p.isOneText && isOneText(p.mitm) && rules.none { "@place" in it } && !(givesNames(p.mitm) && givesNames(p.domains)) && !endsInMitm(p.domains)
    val one = if (fits) p.copy(domains = p.domains + "@place mitm {" + rules + "}", mitm = emptyList()) else p
    return if (opensSites(p.domains) || listsOpening(p).isNotEmpty()) one.copy(mitmHeld = true, rest = one.rest - "mitm_agreed") else one
}

/** With a list of the person that says the same as a router's, which changes with the router; and its name. */
private fun Config.withOwnList(name: String): Pair<Config, String> {
    val l = ruleLists.firstOrNull { it.name == name }
    if (l?.from == null) return this to name
    ruleLists.firstOrNull { it.from == null && it.domains == l.domains && it.asns == l.asns && it.cidrs == l.cidrs }?.let { return this to it.name }
    val free = generateSequence(2) { it + 1 }.map { "$name $it" }.first { n -> ruleLists.none { it.name.equals(n, ignoreCase = true) } }
    return copy(ruleLists = ruleLists + l.copy(name = free, from = null)) to free
}

/** The same for an extension: with one of the person that has its code, and the name of that. The phone asks about it again. */
private fun Config.withOwnExtension(x: ExtensionCode): Pair<Config, String> {
    extensions.firstOrNull { it.from == null && it.code == x.code }?.let { return this to it.name }
    val theirs = x.from?.name.orEmpty().ifEmpty { x.name }
    val free = sequenceOf(theirs) + generateSequence(2) { it + 1 }.map { n ->
        var start = theirs
        while ("$start-$n".toByteArray().size > 64) start = start.substring(0, start.offsetByCodePoints(start.length, -1))
        "$start-$n"
    }
    val name = free.first { extension(it) == null && policiesAsking(it).isEmpty() }
    return copy(extensions = extensions + ExtensionCode(name, x.code)) to name
}

/**
 * Following ended. remove: what was the router's goes; else it stays as the
 * person's own.
 */
fun Config.stopFollowing(router: String, remove: Boolean): Config {
    fun theirs(from: Origin?) = from?.router == router
    if (!remove) {
        return copy(
            policies = policies.map { if (theirs(it.from)) joined(it.copy(from = null)) else it },
            folders = folders.map { if (theirs(it.from)) it.copy(from = null) else it },
            profiles = profiles.map { if (theirs(it.from)) it.copy(from = null) else it },
            ruleLists = ruleLists.map { if (theirs(it.from)) it.copy(from = null) else it },
            extensions = extensions.map { if (theirs(it.from)) it.copy(from = null) else it },
        )
    }
    val gone = policiesFrom(router).map { it.id }.toSet()
    val c = profiles.filter { theirs(it.from) }.fold(this) { c, p -> c.withoutProfile(p.id) }
    val left = c.copy(
        policies = c.policies.filter { it.id !in gone },
        folders = c.folders.filter { !theirs(it.from) },
        profiles = c.profiles.map { p -> p.copy(policies = p.policies.filter { it !in gone }) },
    )
    return left.copy(
        ruleLists = left.ruleLists.filter { !theirs(it.from) || left.policiesUsing(it.name).isNotEmpty() },
        // One that a rule of the person's asks stays, as theirs.
        extensions = left.extensions.filter { !theirs(it.from) || left.policiesAsking(it.name).isNotEmpty() }.map { if (theirs(it.from)) it.copy(from = null) else it },
    )
}

/** With what of a policy is the person's: the switch, the folder and the MITM tab. */
fun Policy.keepingOwn(of: Policy): Policy = copy(enabled = of.enabled, folder = of.folder, mitm = of.mitm, content = of.content, mitmLists = of.mitmLists, mitmAuto = of.mitmAuto, mitmHeld = of.mitmHeld)

/** What an editor changes on the router is the same: all but what is the person's. */
fun Policy.sameOnRouter(other: Policy): Boolean = keepingOwn(other) == other

/**
 * With what this device keeps itself of a followed policy, as the editor
 * leaves it: its switch, its folder, its profiles and the rules
 * of its MITM tab. Only what was changed since the editor opened it is taken from there, so nothing older than what
 * is here is saved.
 */
fun Config.savingOwn(p: Policy, opened: Policy, profiles: Set<Int>, were: Set<Int>): Config {
    val c = copy(
        policies = policies.map {
            val sites = if (p.mitm != opened.mitm || p.content != opened.content || p.mitmLists != opened.mitmLists || p.mitmAuto != opened.mitmAuto || p.mitmHeld != opened.mitmHeld) p else it
            if (it.id != p.id) it
            else it.copy(
                enabled = if (p.enabled != opened.enabled) p.enabled else it.enabled,
                folder = if (p.folder != opened.folder) p.folder else it.folder,
                mitm = sites.mitm,
                content = sites.content,
                mitmLists = sites.mitmLists,
                mitmAuto = sites.mitmAuto,
                mitmHeld = sites.mitmHeld,
            )
        },
    )
    return c.withPolicyIn(p.id, c.profilesUsing(p.id) + (profiles - were) - (were - profiles))
}
