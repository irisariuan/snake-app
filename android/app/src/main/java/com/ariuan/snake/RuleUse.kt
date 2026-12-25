package com.ariuan.snake

/** A rule of a connection: what it is about ("Chrome", "github.com"), and its text. */
typealias RecordRule = Pair<String, String>

/**
 * A policy as its editor opens it from Activity: with the rule of a
 * connection added, not saved yet.
 */
data class RuleUse(
    val policy: Policy,
    val isNew: Boolean,
    /** A new policy goes before this one (its id): the first policy that matches decides. */
    val before: Int? = null,
)

/**
 * A policy's rule can change where such a connection goes. Not for what is
 * refused for all apps. Of a lookup the record can name a later policy than
 * the one that decides about the connection.
 */
val Record.canChangePolicies: Boolean get() = !lookup && !(matched && policy == null)

/**
 * The policies that a connection's rule can be added to, so that they take
 * connections like it, and only those more. Left out are policies
 * - that come after the one that takes it now (taker): they are not asked;
 * - that are off;
 * - that leave it out: an exception wins over a rule;
 * - where one more rule would narrow what they take: sites in a policy for
 *   whole apps, or the other way round;
 * - that take all traffic, or belong to a router.
 * all: every rule of the connection, as an exception for its address counts
 * for its site too.
 */
fun Config.usesOf(rule: RecordRule, all: List<RecordRule>, taker: Int?, profile: Int?): List<RuleUse> {
    val line = lineOf(rule) ?: return emptyList()
    val lines = (listOf(rule) + all).mapNotNull(::lineOf)
    return policies.take(firstTaker(lines, taker, profile)).mapNotNull { p ->
        if (p.from != null || p.allTraffic || !isOn(p, profile) || leaves(p, lines)) return@mapNotNull null
        val changed = when (line.kind) {
            RuleText.Kind.App -> if (p.takesApps && !p.narrowsApps) p.copy(apps = p.apps + line.value) else null
            RuleText.Kind.Site -> if (p.takesSites) p.copy(domains = p.domains + line.value) else null
            RuleText.Kind.Address -> if (p.takesSites) p.copy(cidrs = p.cidrs + line.value) else null
            else -> null
        }
        changed?.let { RuleUse(it, isNew = false) }
    }
}

/** A new policy with only this rule. */
fun Config.newUseOf(rule: RecordRule, all: List<RecordRule>, taker: Int?, profile: Int?, intercepts: Boolean): RuleUse {
    val app = rule.second.startsWith(RuleText.APP)
    val p = RuleText.apply(if (app) rule.second else "", if (app) "" else rule.second, newPolicy(intercepts).copy(name = rule.first))
    val at = firstTaker((listOf(rule) + all).mapNotNull(::lineOf), taker, profile)
    return RuleUse(p, isNew = true, before = policies.getOrNull(at)?.id)
}

private fun lineOf(rule: RecordRule): RuleText.Line? =
    RuleText.parse(rule.second, if (rule.second.startsWith(RuleText.APP)) RULES_APPS else RULES_SITES).firstOrNull()?.takeIf { it.problem == null }

/**
 * The place of the policy that takes such a connection now: the one that
 * took it (taker), or one before it that has got a rule for it since.
 */
private fun Config.firstTaker(lines: List<RuleText.Line>, taker: Int?, profile: Int?): Int {
    val i = policies.indexOfFirst { p -> p.id == taker || isOn(p, profile) && lines.any { p.takes(it) } && !leaves(p, lines) }
    return if (i < 0) policies.size else i
}

/** The policy, or a rule list it uses, leaves such a connection out. */
private fun Config.leaves(p: Policy, lines: List<RuleText.Line>): Boolean {
    val sites = p.domains + p.lists.flatMap { name -> ruleLists.firstOrNull { it.name == name }?.domains.orEmpty() }
    val exceptions = sites.filter { it.startsWith("!") }
    return lines.any { p.leavesOut(it, exceptions) }
}

/**
 * Adds a new policy before another one (its id), so that it is asked first.
 * In a folder that the other one is not in, it goes to that folder's end.
 */
fun Config.adding(p: Policy, before: Int?): List<Policy> {
    var at = policies.indexOfFirst { it.id == before }
    if (at < 0) return policies + p
    val chain = folderChain(policies[at].folder).map { it.name } // innermost first
    // Before the whole folder that holds the other one, where this one is not in it.
    val around = if (p.folder.isEmpty()) {
        chain.lastOrNull()
    } else {
        val i = chain.indexOf(p.folder)
        if (i < 0) return policies + p
        chain.getOrNull(i - 1)
    }
    if (around != null) while (at > 0 && folderIsIn(policies[at - 1].folder, around)) at--
    return policies.take(at) + p + policies.drop(at)
}

/** It takes an app whole: with only rules that leave apps out, one app would change what it is for. */
private val Policy.takesApps: Boolean get() = apps.any { RuleText.optionsEnd(it) == 0 }

/** It has rules besides its apps, so it does not take them whole. */
private val Policy.narrowsApps: Boolean get() = domains.isNotEmpty() || asns.isNotEmpty() || cidrs.isNotEmpty() || lists.isNotEmpty()

/**
 * It has a rule that takes a site or address, and is for all apps: with only
 * exceptions and commands (drop:, redirect:), one site would change what it is for.
 */
private val Policy.takesSites: Boolean
    get() = apps.isEmpty() && excludeApps.isEmpty() && (asns.isNotEmpty() || lists.isNotEmpty() || cidrs.isNotEmpty() || domains.any(::isPlainSite))

/** One of its rules says that it takes this. Only plain rules are read: not lists, network numbers and patterns. */
private fun Policy.takes(line: RuleText.Line): Boolean = when (line.kind) {
    RuleText.Kind.App -> !narrowsApps && line.value in apps
    RuleText.Kind.Site -> apps.isEmpty() && domains.any { isPlainSite(it) && covers(it, line.value) }
    RuleText.Kind.Address -> apps.isEmpty() && cidrs.any { rangeHolds(it, line.value) }
    else -> false
}

/** It leaves this out, or may: an exception that is no plain name or address is not read, and counts too. */
private fun Policy.leavesOut(line: RuleText.Line, exceptions: List<String>): Boolean {
    if (line.kind == RuleText.Kind.App) return excludeApps.isNotEmpty()
    return exceptions.any { rule ->
        val out = rule.drop(1).trim().removePrefix("cidr:").removePrefix("ip:")
        when {
            RuleText.isAddress(out) -> line.kind == RuleText.Kind.Address && rangeHolds(out, line.value)
            !isPlainSite(out) -> true
            else -> line.kind == RuleText.Kind.Site && covers(out, line.value)
        }
    }
}

/** "example.com": a name and nothing else. */
private fun isPlainSite(rule: String): Boolean = '.' in rule && rule.all { it.isLetterOrDigit() || it in "-._" }

/** A name stands for the names under it too. */
private fun covers(rule: String, site: String): Boolean = site.equals(rule, ignoreCase = true) || site.endsWith(".$rule", ignoreCase = true)

/** Whether an address range holds another one. A bare address is a range of itself alone. */
internal fun rangeHolds(outer: String, inner: String): Boolean {
    fun read(s: String): Pair<ByteArray, Int>? {
        if (!RuleText.isAddress(s)) return null
        // Only an address gets here, so no name is looked up.
        val bytes = try {
            java.net.InetAddress.getByName(s.substringBefore('/')).address
        } catch (e: java.net.UnknownHostException) {
            return null
        }
        return bytes to (s.substringAfter('/', "").toIntOrNull() ?: (bytes.size * 8))
    }
    val (a, length) = read(outer) ?: return false
    val (b, other) = read(inner) ?: return false
    if (a.size != b.size || length > other || length > a.size * 8) return false
    return (0 until length).all { i -> (a[i / 8].toInt() xor b[i / 8].toInt()) shr (7 - i % 8) and 1 == 0 }
}
