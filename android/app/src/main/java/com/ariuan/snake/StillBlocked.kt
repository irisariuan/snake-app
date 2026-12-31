package com.ariuan.snake

/**
 * Privacy options that reach past the policy that has them. What such a policy
 * refuses (snake-core decide.leak) is refused before its sites are looked at:
 * when it names no apps, for every app, and so also for the policies below it,
 * whose own switch may be off. The policies above it take their connections
 * first and are not affected.
 *
 * The other options (name server, plain DNS for browsers, calls) are only about
 * a policy's own traffic. The same in Swift and C#.
 */
enum class WideOption(val blockedBy: (Leak) -> Boolean) {
    DOT({ it.blockDot == true }),
    DOH({ it.blockDoh == true }),
    QUIC({ it.blockQuic == true }),
    IPV6({ it.ipv6 == LEAK_IPV6_BLOCK }),
}

/** Whose options an editor shows. */
sealed interface LeakOwner {
    /** Every policy that has the exit while the profile of this place runs. */
    data class OfExit(val id: String) : LeakOwner

    /** One followed from a router, which has its own. */
    data class OfPolicy(val id: Int) : LeakOwner
}

/**
 * Why an option that is off here is blocked all the same, in a sentence; null:
 * it is not. key: the saved router the device is at.
 */
fun Config.stillBlocked(option: WideOption, owner: LeakOwner, key: String?): String? {
    val profile = profileAt(key)?.id
    val above = ArrayList<Policy>()
    val by = LinkedHashSet<Policy>()
    val hit = ArrayList<Policy>()
    var own = 0
    var open = true
    for (p in policies) {
        val isOwn = when (owner) {
            is LeakOwner.OfExit -> owner.id.isNotEmpty() && exitOf(p, profile) == owner.id
            is LeakOwner.OfPolicy -> p.id == owner.id
        }
        if (isOwn) {
            own++
            val reaching = above.filter { it.reaches(p) }
            if (reaching.isNotEmpty()) hit += p
            by += reaching
        } else if (open && blocksForAll(p, option, profile, key)) {
            above += p
        }
        // Nothing gets past this one, so none below it counts.
        if (p.takesEverything && isOn(p, profile)) open = false
    }
    if (hit.isEmpty()) return null
    fun names(list: Collection<Policy>) = list.joinToString(", ") { "“${it.name}”" }
    return if (hit.size == own) tr("Still blocked because of a policy higher in the list: {0}", names(by))
    else tr("Still blocked for {0} because of a policy higher in the list: {1}", names(hit), names(by))
}

/** The policy runs, uses a tunnel here and blocks this for every app. */
private fun Config.blocksForAll(p: Policy, option: WideOption, profile: Int?, key: String?): Boolean {
    if (!isOn(p, profile)) return false
    val now = effective(p, profile)
    if (!option.blockedBy(now.leak)) return false
    val action = if (key == null) now.action.ifEmpty { ACTION_TUNNEL } else now.placeAt(key, mode).action
    return (action == ACTION_TUNNEL || action == ACTION_VIA) && coversEveryApp(p)
}

/**
 * Not when it names apps, or has nothing but sites for single apps (snake-core
 * decide: policy.base). Rules in version 2 that ask for the app may be for that
 * one alone (decide: policy.about), so nothing is said of them.
 */
private fun Config.coversEveryApp(p: Policy): Boolean {
    if (p.coveredApps.isNotEmpty()) return false
    if (p.allTraffic) return true
    val lists = ruleLists.filter { it.name in p.lists }
    fun acts(line: String) = line.isNotEmpty() && !line.startsWith("#") && !line.startsWith("!") && !isForOneApp(line)
    if (p.isHiss) return !hissAsksWho(p.domains) && lists.none { l -> if (l.isHiss) hissAsksWho(l.domains) else l.domains.any(::isForOneApp) }
    if (p.asns.isNotEmpty() || p.domains.any(::acts) || p.cidrs.any(::acts)) return true
    if (lists.any { l -> l.asns.isNotEmpty() || l.domains.any(::acts) || l.cidrs.any(::acts) }) return true
    return p.apps.isEmpty() && p.domains.none(::isForOneApp) && lists.none { l -> l.domains.any(::isForOneApp) }
}

/** Without those that it only gives a name ([tag=a;route=false]:). */
private val Policy.coveredApps: List<String> get() = apps.filterNot(onlyNamed::containsMatchIn)

/** It has such an app, which version 2 of the rules does not know. */
val Policy.namesApps: Boolean get() = apps.any(onlyNamed::containsMatchIn)

/** Every connection of every app. */
private val Policy.takesEverything: Boolean get() = allTraffic && !allTrafficRules && coveredApps.isEmpty() && excludeApps.isEmpty()

/** Not when it leaves out all the apps the other one is about. */
private fun Policy.reaches(other: Policy): Boolean {
    val apps = other.coveredApps.map { it.replace(options, "") }
    return apps.isEmpty() || !excludeApps.map { it.replace(options, "") }.containsAll(apps)
}

/** The name an app has for rules ([tag=a]:). */
private val options = Regex("""^\s*\[[^\]]*\]:\s*""")

private val onlyNamed = Regex("""^\s*\[[^\]]*\broute\s*=\s*(false|0)\s*[;,\]]""", RegexOption.IGNORE_CASE)

/**
 * app[tag=a]:SITE or app:(APP):SITE. Most lines are something else, and a list
 * can have very many.
 */
private fun isForOneApp(line: String): Boolean = line.take(2).contains('a', ignoreCase = true) && forOneApp.containsMatchIn(line)
private val forOneApp = Regex("""^!?app(\[|:\s*\()""", RegexOption.IGNORE_CASE)
