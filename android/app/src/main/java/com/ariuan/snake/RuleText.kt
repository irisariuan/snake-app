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
// An app line may give the app a name (tag) that site lines use, so the
// policy takes only those sites of it; a site line may also name its app
// itself, in brackets:
//
//   app[tag=web;route=false]:id:com.android.chrome
//   app[tag=web]:youtube.com
//   app:(id:org.mozilla.firefox):example.com
//
// The editor shows apps and sites in two boxes. Comments and blank lines
// help while editing; the policy keeps only the rules.
//
// All this is version 1. A sites box that begins with "@rules 2" is in
// version 2 (Hiss.kt) and is kept line by line, as it was typed.

/** An app on this phone, for pickers and suggestions. */
data class InstalledApp(val packageName: String, val label: String, val system: Boolean)

const val RULES_APPS = "apps"
const val RULES_SITES = "sites"

/** The sites of HTTPS interception. */
const val RULES_INTERCEPT = "intercept"

object RuleText {
    const val APP = "app:"
    const val LEFT_OUT = "!app:"

    enum class Kind {
        App, LeftOut, Site, Asn, Address, Comment, Blank,

        /** A line of rules in version 2 that says something, and the first one, which says the version. */
        Rule, Version,
    }

    /** One line of rule text: what it is, its rule without prefix, and what is wrong with it (null when fine). */
    data class Line(val number: Int, val text: String, val kind: Kind, val value: String, val problem: String?)

    /** An app rule as an app line: its options, if it has any, stand right after the word app. */
    private fun appLine(rule: String): String = if (optionsEnd(rule) > 0) "app$rule" else APP + rule

    /** How long the options are that an app rule starts with ([tag=web]:), 0 for none (as config.OptionsEnd in the core). */
    fun optionsEnd(rule: String): Int {
        if (!rule.startsWith("[")) return 0
        val i = rule.indexOf(']')
        return if (i >= 0 && rule.getOrNull(i + 1) == ':') i + 2 else 0
    }

    /** A line of the sites box that is for one app: app[...]:SITE or app:(APP RULE):SITE. */
    private fun isAppSite(t: String): Boolean {
        val s = t.removePrefix("!")
        if (s.startsWith("app[", ignoreCase = true)) return true
        return s.startsWith(APP, ignoreCase = true) && s.substring(APP.length).trimStart().startsWith("(")
    }

    /** The apps box of a policy: covered apps, then apps left out. */
    fun appsText(p: Policy): String =
        (p.apps.map { appLine(it) } + p.excludeApps.map { LEFT_OUT + it }).joinToString("\n")

    /** The sites box: names, then networks, then address ranges, a blank line between. */
    fun sitesText(p: Policy): String = listOf(
        p.domains,
        p.asns.map { "asn:$it" },
        p.cidrs.map { "cidr:$it" },
    ).filter { it.isNotEmpty() }.joinToString("\n\n") { it.joinToString("\n") }

    /** The lines of a box in version 2: only told apart, not read. */
    private fun hissLines(text: String): List<Line> {
        var kind = Kind.Version // of the next line that says something
        val rows = text.split("\n")
        val where = placeLines(rows)
        return rows.mapIndexed { i, raw ->
            val t = raw.removePrefix("\uFEFF").trim()
            when {
                t.isEmpty() -> Line(i + 1, raw, Kind.Blank, "", null)
                t.startsWith("#") -> Line(i + 1, raw, Kind.Comment, "", null)
                where[i] -> Line(i + 1, raw, Kind.Version, t, null)
                else -> Line(i + 1, raw, kind, t, null).also { kind = Kind.Rule }
            }
        }
    }

    /** Reads a box line by line; mode is which box (RULES_APPS, RULES_SITES, RULES_INTERCEPT). */
    fun parse(text: String, mode: String): List<Line> = if (mode != RULES_APPS && isHiss(text)) hissLines(text) else text.split("\n").mapIndexed { i, raw ->
        val t = raw.trim()
        val lower = t.lowercase()
        fun after(prefix: String) = t.substring(prefix.length).trim()
        when {
            t.isEmpty() -> Line(i + 1, raw, Kind.Blank, "", null)
            t.startsWith("#") -> Line(i + 1, raw, Kind.Comment, "", null)
            mode == RULES_INTERCEPT || mode == RULES_SITES && isAppSite(t) -> Line(i + 1, raw, Kind.Site, t, null)
            // With options the rule starts at the bracket.
            lower.startsWith("app[") -> Line(i + 1, raw, Kind.App, t.substring(3), null)
            lower.startsWith("!app[") -> Line(i + 1, raw, Kind.LeftOut, t.substring(4), null)
            lower.startsWith(LEFT_OUT) -> after(LEFT_OUT).let { Line(i + 1, raw, Kind.LeftOut, it, if (it.isEmpty()) tr("an app rule after !app:") else null) }
            lower.startsWith(APP) -> after(APP).let { Line(i + 1, raw, Kind.App, it, if (it.isEmpty()) tr("an app rule after app:") else null) }
            lower.startsWith("asn:") -> {
                val n = after("asn:").uppercase().removePrefix("AS")
                Line(i + 1, raw, Kind.Asn, n, if (networkNumber(n) != null) null else tr("a network number, such as asn:13335"))
            }
            lower.startsWith("cidr:") || lower.startsWith("ip:") -> {
                val v = t.substringAfter(':').trim()
                Line(i + 1, raw, Kind.Address, v, if (isAddress(v)) null else tr("an address or range, such as 203.0.113.0/24"))
            }
            isAddress(t) -> Line(i + 1, raw, Kind.Address, t, null)
            else -> Line(i + 1, raw, Kind.Site, t, null)
        }
    }

    /** "line 3: …" for each line with a problem. */
    fun problems(lines: List<Line>): List<String> = lines.mapNotNull { l -> l.problem?.let { tr("line {0}: {1}", l.number, it) } }

    /**
     * The policy with the rules of both boxes. Lines with a problem are
     * left out (saving refuses them anyway); rule lists are kept.
     */
    fun apply(apps: String, sites: String, p: Policy): Policy {
        val hiss = isHiss(sites)
        val lines = (parse(apps, RULES_APPS) + if (hiss) emptyList() else parse(sites, RULES_SITES)).filter { it.problem == null }
        fun of(k: Kind) = lines.filter { it.kind == k }.map { it.value }
        return p.copy(
            apps = of(Kind.App).distinct(),
            excludeApps = of(Kind.LeftOut).distinct(),
            // Repeats stay: an if: rule may span lines and name a site twice.
            domains = if (hiss) keptLines(sites) else of(Kind.Site),
            asns = of(Kind.Asn).mapNotNull { networkNumber(it) }.distinct(),
            cidrs = of(Kind.Address).distinct(),
        )
    }

    /** Every line of rules in version 2, as it is. */
    fun keptLines(text: String): List<String> = text.split("\n").map { it.removeSuffix("\r") }

    /** "3 apps · 1 app left out · 2 site rules" */
    fun summary(lines: List<Line>): String {
        fun count(k: Kind, words: (Int) -> String): String? = lines.count { it.kind == k }.takeIf { it > 0 }?.let(words)
        val parts = listOfNotNull(
            count(Kind.App) { if (it == 1) tr("1 app") else tr("{0} apps", it) },
            count(Kind.LeftOut) { if (it == 1) tr("1 app left out") else tr("{0} apps left out", it) },
            count(Kind.Site) { if (it == 1) tr("1 site rule") else tr("{0} site rules", it) },
            count(Kind.Asn) { if (it == 1) tr("1 network") else tr("{0} networks", it) },
            count(Kind.Address) { if (it == 1) tr("1 address range") else tr("{0} address ranges", it) },
            count(Kind.Rule) { if (it == 1) tr("1 rule") else tr("{0} rules", it) },
        )
        return if (parts.isEmpty()) tr("No rules") else parts.joinToString(" · ")
    }

    /**
     * What the editor says in place of the sites box and the rule lists
     * while "Route all traffic" hides them; null when there are none.
     * MITM rules in the same text go on counting.
     */
    fun hiddenNote(sites: String, lists: Int): String? {
        val lines = parse(policyPart(sites.split("\n")).joinToString("\n"), RULES_SITES).filter { it.kind == Kind.Site || it.kind == Kind.Asn || it.kind == Kind.Address || it.kind == Kind.Rule }
        val parts = listOfNotNull(
            lines.takeIf { it.isNotEmpty() }?.let { summary(it) },
            if (lists == 0) null else if (lists == 1) tr("1 rule list") else tr("{0} rule lists", lists),
        )
        if (parts.isEmpty()) return null
        if (isHiss(sites)) return tr("Your rules are saved but not used while this is on: {0}. This includes rules that block, so what they block opens again. Turn this off to see and use them.", parts.joinToString(" · "))
        return tr("Your rules are saved but not used while this is on: {0}. This includes drop: lines, so the sites they block open again. Turn this off to see and use them.", parts.joinToString(" · "))
    }

    /** The text with app rules added as lines (after the last line), skipping rules already there. */
    fun addingApps(text: String, rules: List<String>, leftOut: Boolean = false): String {
        val prefix = if (leftOut) LEFT_OUT else APP
        val kind = if (leftOut) Kind.LeftOut else Kind.App
        val have = parse(text, RULES_APPS).filter { it.kind == kind }.map { it.value }.toSet()
        val added = rules.filter { it !in have }.distinct().joinToString("\n") { if (leftOut) prefix + it else appLine(it) }
        if (added.isEmpty()) return text
        val t = text.trimEnd('\n')
        return if (t.isEmpty()) added else "$t\n$added"
    }

    /** The text without the app lines (of that kind) whose rule is one of these. */
    fun removingApps(text: String, rules: Set<String>, leftOut: Boolean = false): String {
        val kind = if (leftOut) Kind.LeftOut else Kind.App
        val lines = parse(text, RULES_APPS)
        return lines.filterNot { it.kind == kind && it.value in rules }.joinToString("\n") { it.text }
    }

    /**
     * The apps box after the app picker: the packages chosen, covered or
     * left out. A line of an app that stays chosen is kept as it is, with
     * its options, and so are rules in other forms (written by hand or on
     * another device). A chosen app moves between covered and left out.
     */
    fun choosing(text: String, packages: Collection<String>, p: Policy, leftOut: Boolean): String {
        val here = if (leftOut) p.excludeApps else p.apps
        val there = if (leftOut) p.apps else p.excludeApps
        val gone = here.filter { r -> packageOfRule(r).let { it != null && it !in packages } }.toSet()
        val moved = there.filter { packageOfRule(it) in packages }.toSet()
        val have = here.mapNotNull { packageOfRule(it) }.toSet()
        val t = removingApps(removingApps(text, gone, leftOut), moved, !leftOut)
        return addingApps(t, packages.filter { it !in have }.sorted().map { appRule(it) }, leftOut)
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
    /** How many rules open sites, in a text that has the MITM rules too. */
    val mitm: Int = 0,
) {
    companion object {
        /** apps is the apps box's text when text is the sites box's: its lines use the tags. */
        fun body(text: String, mode: String, cursor: Int?, apps: String? = null): String =
            JSONObject().put("text", text).put("mode", mode).put("cursor", cursor ?: JSONObject.NULL)
                .apply { if (apps != null) put("apps", apps) }.toString()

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
            return RuleCheck(lines, o.optInt("errors"), o.optInt("warnings"), c, o.optInt("mitm"))
        }
    }
}

/**
 * App rule words that mean nothing on Android: the system tells a VPN
 * app only which app (uid, package) owns a connection, not its process
 * id, program name or parent program.
 */
val notOnAndroid = setOf("pid:", "children:", "children[depth=", "name:")

/** The core's suggestions without the words Android cannot use. */
fun RuleCompletion.forAndroid(): RuleCompletion? {
    val items = items.filterNot { it.kind == "keyword" && it.text in notOnAndroid }
        .map { if (it.text == "app:(") it.copy(detail = tr("only for one app, such as app:(id:com.android.chrome):example.com")) else it }
    return if (items.isEmpty()) null else copy(items = items)
}

// Where an app rule starts in the apps box: after app:, !app: or
// app[options]:, and in the sites box: after app:( only.
private val appLineStart = Regex("^(\\s*(?:!?app|app\\[[^\\]]*]):\\s*)(id:)?([A-Za-z0-9_.]*)$", RegexOption.IGNORE_CASE)
private val appSiteStart = Regex("^(\\s*app:\\s*\\(\\s*)(id:)?([A-Za-z0-9_.]*)$", RegexOption.IGNORE_CASE)

/**
 * Installed apps to suggest after "app:" or "app:id:" at the cursor (in the sites box, "app:("):
 * each suggestion is an id: rule. Matches the package name or the app's
 * label; at most [limit] apps.
 */
fun packageCompletion(text: String, cursor: Int, apps: List<InstalledApp>, mode: String = RULES_APPS, limit: Int = 8): RuleCompletion? {
    if (cursor < 0 || cursor > text.length) return null
    if (mode != RULES_APPS && isHiss(text)) {
        val (start, end, typed) = hissAppAt(text, cursor) ?: return null
        val found = appsLike(typed, apps, limit)
        return if (found.isEmpty()) null else RuleCompletion(start, end, found.map { RuleSuggestion("id: '${it.packageName}'", it.label, "app") })
    }
    val lineStart = text.lastIndexOf('\n', cursor - 1) + 1
    val m = (if (mode == RULES_SITES) appSiteStart else appLineStart).matchEntire(text.substring(lineStart, cursor)) ?: return null
    val typed = m.groupValues[3]
    // Bare "app:" with nothing typed: the core's words come first.
    if (m.groupValues[2].isEmpty() && typed.isEmpty()) return null
    var end = cursor
    while (end < text.length && (text[end].isLetterOrDigit() || text[end] in "_.:")) end++
    val found = appsLike(typed, apps, limit)
    if (found.isEmpty()) return null
    return RuleCompletion(
        start = lineStart + m.groupValues[1].length,
        end = end,
        items = found.map { RuleSuggestion(appRule(it.packageName), it.label, "app") },
    )
}

private fun appsLike(typed: String, apps: List<InstalledApp>, limit: Int): List<InstalledApp> {
    val q = typed.lowercase()
    return apps.filter { q.isEmpty() || it.packageName.lowercase().contains(q) || it.label.lowercase().contains(q) }
        .sortedBy { if (it.packageName.lowercase().startsWith(q) || it.label.lowercase().startsWith(q)) 0 else 1 }
        .take(limit)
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
