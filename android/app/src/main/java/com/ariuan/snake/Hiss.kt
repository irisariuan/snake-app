package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject

// Hiss, version 2 of the rule language (https://github.com/irisariuan/snake-hiss).
// The rules of a policy with those of its MITM tab, and those of a rule list, are
// in one of the two versions, and the first line of each text says which:
// "@rules 2" is Hiss. A MITM rule list is in version 1. A rule can span lines and depend on others, so the lines stay as they were typed.
//
// The app does not read the language: colours, mistakes, suggestions, form
// and conversion are the core's (rules/hiss.go). Here lines are only counted,
// and those that are one plain site or address are told from the others.

/** Of a core that takes rules in version 2. */
const val FEATURE_HISS = "hiss"

/** Of one that takes them in the MITM tab too. */
const val FEATURE_HISS_MITM = "hiss_mitm"

/** The first line of rules in version 2. */
const val HISS_HEAD = "@rules 2"

const val HISS_LANGUAGE = "https://github.com/irisariuan/snake-hiss/blob/main/LANGUAGE.md"

private fun String.bare() = removePrefix("\uFEFF").trim()

/** Whether rules are in version 2 (snake-core config.IsHiss). */
fun isHiss(lines: List<String>): Boolean = startsHiss(lines.asSequence())

fun isHiss(text: String): Boolean = startsHiss(text.lineSequence())

private fun startsHiss(lines: Sequence<String>) = lines.map { it.bare() }.firstOrNull { it.isNotEmpty() }?.startsWith("@rules") == true

/** The lines of rules in version 2 that say something: no notes, and not the one that says the version. */
fun hissRules(lines: List<String>): List<String> {
    var head = true
    return lines.filter { l ->
        val t = l.bare()
        when {
            t.isEmpty() || t.startsWith("#") -> false
            head -> {
                head = false
                false
            }
            else -> true
        }
    }
}

val Policy.isHiss: Boolean get() = isHiss(domains)

/** Its rules or, when it has none, those of its MITM tab are in version 2. */
val Policy.inHiss: Boolean get() = isHiss || isHiss(mitm)

/** The core refuses it: its rules and its MITM tab are in one version, unless one of them is empty (config.checkMITMVersion). */
val Policy.mixesVersions: Boolean
    get() = if (isHiss) mitm.isNotEmpty() && !isHiss(mitm) else isHiss(mitm) && (from != null || domains.isNotEmpty() || asns.isNotEmpty() || cidrs.isNotEmpty())

/** The text of the MITM tab as an editor begins with it: an empty one says its version. */
fun Policy.sitesTabText(): String = if (mitm.isEmpty() && isHiss) "$HISS_HEAD\n" else mitm.joinToString("\n")
val RuleList.isHiss: Boolean get() = isHiss(domains)

/** The rules without the line that says the version. */
fun withoutHead(text: String): String {
    val lines = text.split("\n")
    return lines.drop(lines.indexOfFirst { it.bare().isNotEmpty() } + 1).joinToString("\n").trimStart('\n')
}

/**
 * What of rules in version 2 can be read without knowing the language: the lines
 * that are one plain site or address, or leave one out.
 */
class HissLines(lines: List<String>) {
    /** Sites and addresses the rules take, whatever else is so: none of those inside of { }. */
    val takes = ArrayList<String>()

    /** Those they leave out, some perhaps only at times. */
    val leavesOut = ArrayList<String>()

    /** Something else may leave more out. */
    var unread = false
        private set

    init {
        val said = hissRules(lines).map { it.trim().replace(note, "") }.filter { it.isNotEmpty() }
        var braces = 0
        var others = 0
        said.forEachIndexed { i, l ->
            val out = l.startsWith("!")
            val what = l.removePrefix("!")
            val plain = isPlainSite(what) || RuleText.isAddress(what)
            // A rule goes on in the next line after these words, and before them.
            val part = others != 0 || goesOnAfter.containsMatchIn(said.getOrElse(i - 1) { "" }) || goesOnBefore.containsMatchIn(said.getOrElse(i + 1) { "" })
            when {
                plain && !part && out -> leavesOut += what
                plain && !part -> if (braces == 0) takes += what
                else -> {
                    if (excludes.containsMatchIn(l)) unread = true
                    braces += l.count { it == '{' } - l.count { it == '}' }
                    others += l.count { it == '(' || it == '[' } - l.count { it == ')' || it == ']' }
                }
            }
        }
        // Brackets that do not add up, as in a text or a regular expression:
        // where a rule ends is not known then.
        if (braces != 0 || others != 0) {
            takes.clear()
            unread = true
        }
    }

    private companion object {
        val note = Regex("""(^|\s)#.*$""")
        val goesOnAfter = Regex("""(->|,|(^|\s)(and|or|not))$""")
        val goesOnBefore = Regex("""^(->|(and|or)(\s|$))""")

        /** "!" that is not "!=". */
        val excludes = Regex("""!(?!=)""")
    }
}

/** Rules in version 2 with one more at their end: a site or an address is written as it is. */
fun addingHiss(rule: String, lines: List<String>): List<String> = lines.dropLastWhile { it.isBlank() } + rule

/**
 * A MITM tab in version 2 with one more rule. The first fake() that fits a
 * request answers it, so a new one goes before the others.
 */
fun addingToTab(rule: String, lines: List<String>): List<String> {
    val new = rule.trimEnd().lines()
    // A tab that was emptied has lost the line that says the version.
    val old = if (isHiss(lines)) lines else listOf(HISS_HEAD) + lines.filter { it.isNotBlank() }
    if (!answers(rule)) return addingHiss(new.first(), old) + new.drop(1)
    val head = old.indexOfFirst { it.bare().isNotEmpty() }
    return old.take(head + 1) + new + old.drop(head + 1)
}

/** The rule answers in place of the site. */
internal fun answers(rule: String): Boolean = fakes.containsMatchIn(rule)

private val fakes = Regex("""->\s*fake\s*\(""")

/** A rule that starts by the clock. */
private val byClock = Regex("""(?<![\w.-])on\s+time\s*\(""")

/** Rules that start by the clock: with them the core turns policies on and off by itself. */
val Config.goesByClock: Boolean
    get() = (policies.asSequence().map { it.domains } + ruleLists.asSequence().map { it.domains })
        .any { rules -> isHiss(rules) && hissRules(rules).any { byClock.containsMatchIn(it) } }

/** Rules for single apps, devices or groups. */
private val forSome = Regex("""(?<![\w.-])(app|device|group)\s*\(""")

/** Rules in version 2 that ask who connects: these may then not be for all. */
fun hissAsksWho(lines: List<String>): Boolean = hissRules(lines).any { forSome.containsMatchIn(it) }

/** Rules of version 1 in version 2, as the core wrote them (POST /v1/rules/convert). Nothing is saved. */
data class Conversion(
    /** The policy's apps after it. */
    val apps: List<String>,
    val text: String,
    val notes: List<Note>,
    /** How many rules have no form in version 2 and are only comments in the text. */
    val lost: Int,
    /** The same of the policy's MITM tab, if that has something. */
    val tab: Conversion? = null,
) {
    /** Of both texts, what is lost first. */
    val allNotes: List<Note> get() = (notes + tab?.notes.orEmpty()).sortedByDescending { it.lost }
    val allLost: Int get() = lost + (tab?.lost ?: 0)

    /** The text without the line that says the version, to add to other rules. */
    fun toAdd(): String {
        notes.firstOrNull { it.lost }?.let { throw Exception(said(it.text)) }
        return withoutHead(text).trim()
    }

    /** rule: as it was ("": about all of them). */
    data class Note(val rule: String, val text: String, val lost: Boolean)

    companion object {
        fun question(apps: List<String>, text: String, allTraffic: Boolean, lists: Boolean): JSONObject = question(text, "").put("apps", JSONArray(apps)).put("all_traffic", allTraffic).put("lists", lists)

        /** mode: "" for the rules of a policy, RULES_INTERCEPT for its MITM tab. */
        fun question(text: String, mode: String): JSONObject =
            JSONObject().put("text", text).put("mode", mode)

        fun parse(text: String): Conversion = JSONObject(text).let { o ->
            Conversion(
                o.strings("apps"), o.getString("text"),
                // What is lost first.
                o.objects("notes").map { Note(it.optString("rule"), it.optString("text"), it.optBoolean("lost")) }.sortedByDescending { it.lost },
                o.optInt("lost"),
            )
        }
    }
}

/**
 * What an editor held before its rules became version 2. There is no way to
 * convert them back, so until they are saved this is given back instead.
 */
data class BeforeHiss(
    val apps: String,
    val rules: String,
    /** What was made of them. */
    val madeApps: String,
    val madeRules: String,
    /** The same for the MITM tab of a policy. */
    val tab: String = "",
    val madeTab: String = "",
) {
    /** Nothing was typed since. */
    fun isUntouched(apps: String, rules: String, tab: String = ""): Boolean = apps == madeApps && rules == madeRules && tab == madeTab
}

/**
 * After Enter was typed in version 2: the new text and the place of the cursor,
 * with the new line as far in as the one above. from and to: what was selected
 * in the old text. null: it was no Enter, or there is nothing to put in front.
 */
fun keepingIndent(old: String, from: Int, to: Int, new: String, cursor: Int): Pair<String, Int>? {
    if (cursor < 1 || cursor > new.length || new[cursor - 1] != '\n') return null
    val gone = to - from
    // Only one line end was put in, in place of what was selected: something
    // deleted behind a line end looks alike.
    if (from != cursor - 1 || gone != old.length - (new.length - 1) || !old.startsWith(new.substring(0, cursor - 1)) || old.substring(cursor - 1 + gone) != new.substring(cursor)) return null
    val above = new.substring(new.lastIndexOf('\n', cursor - 2) + 1, cursor - 1)
    val indent = above.takeWhile { it == ' ' || it == '\t' }
    return if (indent.isEmpty()) null else new.substring(0, cursor) + indent + new.substring(cursor) to cursor + indent.length
}

/** The place in a text that has got another form: in the same line, as far from its end as before. */
fun samePlace(old: String, cursor: Int, new: String): Int {
    val at = cursor.coerceIn(0, old.length)
    val line = old.substring(0, at).count { it == '\n' }
    val behind = old.indexOf('\n', at).let { if (it < 0) old.length else it } - at
    var start = 0
    repeat(line) {
        val n = new.indexOf('\n', start)
        if (n < 0) return new.length
        start = n + 1
    }
    val end = new.indexOf('\n', start).let { if (it < 0) new.length else it }
    return (end - behind).coerceIn(start, end)
}

// The name of an app where a rule asks for one: app( or app(id: and what is typed of a text.
private val hissApp = Regex("""^(.*(?<![\w.-])app\s*\(\s*)(id\s*:\s*)?(['"]?)([A-Za-z0-9_.]*)$""")

/** Where app(...) in version 2 begins to name an app at the cursor, and what is typed of it. null: it does not. */
internal fun hissAppAt(text: String, cursor: Int): Triple<Int, Int, String>? {
    val lineStart = text.lastIndexOf('\n', cursor - 1) + 1
    val m = hissApp.matchEntire(text.substring(lineStart, cursor)) ?: return null
    val (before, id, quote, typed) = m.destructured
    // Bare "app(": the core's words come first.
    if (id.isEmpty() && quote.isEmpty() && typed.isEmpty()) return null
    var end = cursor
    while (end < text.length && (text[end].isLetterOrDigit() || text[end] in "_.")) end++
    if (quote.isNotEmpty() && text.getOrNull(end) == quote[0]) end++
    return Triple(lineStart + before.length, end, typed)
}
