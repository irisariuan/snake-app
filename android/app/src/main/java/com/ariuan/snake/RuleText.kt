package com.ariuan.snake

import org.json.JSONObject

// A policy's rules as text, one rule per line, in the same format as
// the Mac app (PolicyRules) and snake-core's rules package:
//
//   app:id:com.android.chrome     an app the policy covers
//   !app:folder:/system           apps it leaves out
//   example.com                   a site (the router's domain rules)
//   asn:13335                     a network number
//   cidr:203.0.113.0/24           an address range (a bare address works too)
//   # a comment
//
// The editor shows apps and sites in two boxes. Comments and blank lines
// help while editing; the policy keeps only the rules.

/** An app on this phone, for pickers and suggestions. */
data class InstalledApp(val packageName: String, val label: String, val system: Boolean)

const val RULES_APPS = "apps"
const val RULES_SITES = "sites"

object RuleText {
    const val APP = "app:"
    const val LEFT_OUT = "!app:"

    enum class Kind { App, LeftOut, Site, Asn, Address, Comment, Blank }

    /** One line of rule text: what it is, its rule without prefix, and what is wrong with it (null when fine). */
    data class Line(val number: Int, val text: String, val kind: Kind, val value: String, val problem: String?)

    /** The apps box of a policy: covered apps, then apps left out. */
    fun appsText(p: Policy): String =
        (p.apps.map { APP + it } + p.excludeApps.map { LEFT_OUT + it }).joinToString("\n")

    /** The sites box: names, then networks, then address ranges, a blank line between. */
    fun sitesText(p: Policy): String = listOf(
        p.domains,
        p.asns.map { "asn:$it" },
        p.cidrs.map { "cidr:$it" },
    ).filter { it.isNotEmpty() }.joinToString("\n\n") { it.joinToString("\n") }

    fun parse(text: String): List<Line> = text.split("\n").mapIndexed { i, raw ->
        val t = raw.trim()
        val lower = t.lowercase()
        fun after(prefix: String) = t.substring(prefix.length).trim()
        when {
            t.isEmpty() -> Line(i + 1, raw, Kind.Blank, "", null)
            t.startsWith("#") -> Line(i + 1, raw, Kind.Comment, "", null)
            lower.startsWith(LEFT_OUT) -> after(LEFT_OUT).let { Line(i + 1, raw, Kind.LeftOut, it, if (it.isEmpty()) "an app rule after !app:" else null) }
            lower.startsWith(APP) -> after(APP).let { Line(i + 1, raw, Kind.App, it, if (it.isEmpty()) "an app rule after app:" else null) }
            lower.startsWith("asn:") -> {
                val n = after("asn:").uppercase().removePrefix("AS")
                val ok = (n.toIntOrNull() ?: 0) > 0
                Line(i + 1, raw, Kind.Asn, n, if (ok) null else "a network number, such as asn:13335")
            }
            lower.startsWith("cidr:") || lower.startsWith("ip:") -> {
                val v = t.substringAfter(':').trim()
                Line(i + 1, raw, Kind.Address, v, if (isAddress(v)) null else "an address or range, such as 203.0.113.0/24")
            }
            isAddress(t) -> Line(i + 1, raw, Kind.Address, t, null)
            else -> Line(i + 1, raw, Kind.Site, t, null)
        }
    }

    /** "line 3: …" for each line with a problem. */
    fun problems(lines: List<Line>): List<String> = lines.mapNotNull { l -> l.problem?.let { "line ${l.number}: $it" } }

    /**
     * The policy with the rules of both boxes. Lines with a problem are
     * left out (saving refuses them anyway); rule lists are kept.
     */
    fun apply(apps: String, sites: String, p: Policy): Policy {
        val lines = (parse(apps) + parse(sites)).filter { it.problem == null }
        fun of(k: Kind) = lines.filter { it.kind == k }.map { it.value }.distinct()
        return p.copy(
            apps = of(Kind.App),
            excludeApps = of(Kind.LeftOut),
            domains = of(Kind.Site),
            asns = of(Kind.Asn).mapNotNull { it.toIntOrNull() }.distinct(),
            cidrs = of(Kind.Address),
        )
    }

    /** "3 apps · 1 app left out · 2 site rules" */
    fun summary(lines: List<Line>): String {
        fun count(k: Kind, one: String, many: String): String? {
            val n = lines.count { it.kind == k }
            return if (n == 0) null else "$n ${if (n == 1) one else many}"
        }
        val parts = listOfNotNull(
            count(Kind.App, "app", "apps"),
            count(Kind.LeftOut, "app left out", "apps left out"),
            count(Kind.Site, "site rule", "site rules"),
            count(Kind.Asn, "network", "networks"),
            count(Kind.Address, "address range", "address ranges"),
        )
        return if (parts.isEmpty()) "No rules" else parts.joinToString(" · ")
    }

    /** The text with app rules added as lines (after the last line), skipping rules already there. */
    fun addingApps(text: String, rules: List<String>, leftOut: Boolean = false): String {
        val prefix = if (leftOut) LEFT_OUT else APP
        val kind = if (leftOut) Kind.LeftOut else Kind.App
        val have = parse(text).filter { it.kind == kind }.map { it.value }.toSet()
        val added = rules.filter { it !in have }.distinct().joinToString("\n") { prefix + it }
        if (added.isEmpty()) return text
        val t = text.trimEnd('\n')
        return if (t.isEmpty()) added else "$t\n$added"
    }

    /** The text without the app lines (of that kind) whose rule is one of these. */
    fun removingApps(text: String, rules: Set<String>, leftOut: Boolean = false): String {
        val kind = if (leftOut) Kind.LeftOut else Kind.App
        val lines = parse(text)
        return lines.filterNot { it.kind == kind && it.value in rules }.joinToString("\n") { it.text }
    }

    private val v4 = Regex("^(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})$")
    private val v6 = Regex("^[0-9a-fA-F:.]*:[0-9a-fA-F:.]*$")

    /** An IPv4 or IPv6 address, with or without a /prefix length. Never looks a name up. */
    fun isAddress(s: String): Boolean {
        val parts = s.split("/")
        if (parts.size > 2 || parts[0].isEmpty()) return false
        val host = parts[0]
        val bits = when {
            v4.matchEntire(host)?.groupValues?.drop(1)?.all { it.toInt() <= 255 } == true -> 32
            v6.matches(host) && host.count { it == ':' } in 2..7 && !host.contains(":::") &&
                host.split("::").size <= 2 -> 128
            else -> return false
        }
        if (parts.size == 2) {
            val n = parts[1].toIntOrNull() ?: return false
            if (n < 0 || n > bits) return false
        }
        return true
    }
}

// The core's rule checker (POST /v1/rules/check): colours, problems and
// suggestions. Offsets count UTF-16 units, as Kotlin strings do.

data class RulePart(val start: Int, val len: Int, val kind: String)

data class RuleCheckLine(
    val line: Int,
    val kind: String,
    val parts: List<RulePart>,
    /** Saving would refuse the line. */
    val error: String,
    /** The line works, but likely not as meant. */
    val warning: String,
    val mark: RulePart?,
)

data class RuleSuggestion(val text: String, val detail: String, val kind: String)

/** Suggestions replace the text from start to end (offsets into the whole text). */
data class RuleCompletion(val start: Int, val end: Int, val items: List<RuleSuggestion>)

data class RuleCheck(
    val lines: List<RuleCheckLine>,
    val errors: Int,
    val warnings: Int,
    val completion: RuleCompletion?,
) {
    companion object {
        fun body(text: String, mode: String, cursor: Int?): String =
            JSONObject().put("text", text).put("mode", mode).put("cursor", cursor ?: JSONObject.NULL).toString()

        private fun part(o: JSONObject?): RulePart? =
            o?.let { RulePart(it.optInt("start"), it.optInt("len"), it.optString("kind")) }

        fun parse(text: String): RuleCheck {
            val o = JSONObject(text)
            val lines = o.objects("lines").map { l ->
                RuleCheckLine(
                    line = l.optInt("line"),
                    kind = l.optString("kind"),
                    parts = l.objects("parts").mapNotNull { part(it) },
                    error = l.optString("error"),
                    warning = l.optString("warning"),
                    mark = part(l.optJSONObject("mark")),
                )
            }
            val c = o.optJSONObject("completion")?.let { c ->
                RuleCompletion(
                    c.optInt("start"),
                    c.optInt("end"),
                    c.objects("items").map { RuleSuggestion(it.optString("text"), it.optString("detail"), it.optString("kind")) },
                )
            }
            return RuleCheck(lines, o.optInt("errors"), o.optInt("warnings"), c)
        }
    }
}

/**
 * App rule words that mean nothing on Android: the system tells a VPN
 * app only which app (uid, package) owns a connection, not its process
 * id, program name or parent program.
 */
val notOnAndroid = setOf("pid:", "children:", "name:")

/** The core's suggestions without the words Android cannot use. */
fun RuleCompletion.forAndroid(): RuleCompletion? {
    val items = items.filterNot { it.kind == "keyword" && it.text in notOnAndroid }
    return if (items.isEmpty()) null else copy(items = items)
}

private val appLineStart = Regex("^(\\s*!?app:\\s*)(id:)?([A-Za-z0-9_.]*)$", RegexOption.IGNORE_CASE)

/**
 * Installed apps to suggest after "app:" or "app:id:" at the cursor:
 * each suggestion is an id: rule. Matches the package name or the app's
 * label; at most [limit] apps.
 */
fun packageCompletion(text: String, cursor: Int, apps: List<InstalledApp>, limit: Int = 8): RuleCompletion? {
    if (cursor < 0 || cursor > text.length) return null
    val lineStart = text.lastIndexOf('\n', cursor - 1) + 1
    val m = appLineStart.matchEntire(text.substring(lineStart, cursor)) ?: return null
    val typed = m.groupValues[3]
    // Bare "app:" with nothing typed: the core's words come first.
    if (m.groupValues[2].isEmpty() && typed.isEmpty()) return null
    var end = cursor
    while (end < text.length && (text[end].isLetterOrDigit() || text[end] in "_.:")) end++
    val q = typed.lowercase()
    val found = apps.filter { q.isEmpty() || it.packageName.lowercase().contains(q) || it.label.lowercase().contains(q) }
        .sortedBy { if (it.packageName.lowercase().startsWith(q) || it.label.lowercase().startsWith(q)) 0 else 1 }
        .take(limit)
    if (found.isEmpty()) return null
    return RuleCompletion(
        start = lineStart + m.groupValues[1].length,
        end = end,
        items = found.map { RuleSuggestion(appRule(it.packageName), it.label, "app") },
    )
}

/** The core's suggestions and the installed apps together, when they replace the same text. */
fun mergeCompletions(core: RuleCompletion?, apps: RuleCompletion?): RuleCompletion? = when {
    core == null -> apps
    apps == null -> core
    core.start == apps.start -> RuleCompletion(apps.start, maxOf(core.end, apps.end), (core.items + apps.items).distinctBy { it.text })
    else -> apps
}

/** The text with a suggestion put in; returns the new text and where the cursor goes. */
fun applySuggestion(text: String, c: RuleCompletion, item: RuleSuggestion): Pair<String, Int> {
    val s = c.start.coerceIn(0, text.length)
    val e = c.end.coerceIn(s, text.length)
    return text.substring(0, s) + item.text + text.substring(e) to s + item.text.length
}
