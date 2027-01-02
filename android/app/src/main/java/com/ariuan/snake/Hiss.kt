package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject

// Hiss, version 2 of the rule language (https://github.com/irisariuan/snake-hiss).
// The rules of a policy with those of its MITM tab, and those of a rule list, are
// in one of the two versions, and the first line of each text says which:
// "@rules 2" is Hiss. A MITM rule list is in version 1. A rule can span lines and depend on others, so the lines stay as they were typed.
// From version 2.1 on a policy has one text (Policy.domains, its mitm is empty):
// its MITM rules stand in there, in "@place mitm { }", and so they can in a rule list.
//
// The app does not read the language: colours, mistakes, suggestions, form
// and conversion are the core's (rules/hiss.go). Here lines are only counted,
// and those that are one plain site or address are told from the others.

/** Of a core that takes rules in version 2. */
const val FEATURE_HISS = "hiss"

/** Of one that takes them in the MITM tab too. */
const val FEATURE_HISS_MITM = "hiss_mitm"

/** Of one that takes version 2.1, where a policy has one text. */
const val FEATURE_ONE_TEXT = "hiss_extensions"

/** The first line of rules in version 2. */
const val HISS_HEAD = "@rules 2"

/** The same in version 2.1. */
const val ONE_TEXT_HEAD = "@rules 2.1"

const val HISS_LANGUAGE = "https://github.com/irisariuan/snake-hiss/blob/main/LANGUAGE.md"

private fun String.bare() = removePrefix("\uFEFF").trim()

/** Whether rules are in version 2 (snake-core config.IsHiss). */
fun isHiss(lines: List<String>): Boolean = startsHiss(lines.asSequence())

fun isHiss(text: String): Boolean = startsHiss(text.lineSequence())

private fun startsHiss(lines: Sequence<String>) = lines.map { it.bare() }.firstOrNull { it.isNotEmpty() }?.startsWith("@rules") == true

/** Whether rules are in version 2.1 or a later one (snake-core config.IsNewer). */
fun isOneText(lines: List<String>): Boolean = startsOneText(lines.asSequence())

fun isOneText(text: String): Boolean = startsOneText(text.lineSequence())

private fun startsOneText(lines: Sequence<String>): Boolean {
    val first = lines.map { it.bare() }.firstOrNull { it.isNotEmpty() } ?: return false
    return first.startsWith("@rules") && first.split(blanks) != listOf("@rules", "2")
}

private val blanks = Regex("""\s+""")
private val note = Regex("""(^|\s)#.*$""")

/** "@place mitm {" begins a block, and "@place mitm" above all rules says where all of them go. */
private val placeLine = Regex("""^@place\s+(policy|mitm)(?:\s*(\{)\s*(.*))?$""")

private enum class RulePlace { POLICY, MITM, NONE }

/**
 * Where each line of rules in version 2.1 goes. NONE: it only says where.
 * What is not sure counts as a MITM rule, as those are asked about.
 */
private fun places(lines: List<String>): List<RulePlace> {
    var at = RulePlace.POLICY
    var depth = 0 // of { }, in a block
    return lines.map { l ->
        // Most lines are a plain site.
        if ('@' !in l && '{' !in l && '}' !in l) return@map at
        val t = l.said()
        val here: RulePlace
        if (PLACE in t) {
            // Blocks do not stand in each other, so this ends the one before.
            val m = placeLine.find(t) ?: return@map if ("mitm" in t) RulePlace.MITM else at
            at = if (m.groupValues[1] == "mitm") RulePlace.MITM else RulePlace.POLICY
            here = if (m.groupValues[3].isEmpty()) RulePlace.NONE else at
            depth = if (m.groupValues[2].isEmpty()) return@map here else 1 + deeper(m.groupValues[3])
        } else {
            if (depth == 0) return@map at
            here = if (t == "}" && depth == 1) RulePlace.NONE else at
            depth += deeper(t)
        }
        if (depth <= 0) {
            depth = 0
            at = RulePlace.POLICY
        }
        here
    }
}

private const val PLACE = "@place"

/** How many { more than } a line has, outside of texts. */
private fun deeper(line: String): Int {
    var n = 0
    var quote: Char? = null
    var i = 0
    while (i < line.length) {
        val c = line[i++]
        when {
            quote != null -> if (c == '\\' && quote == '"') i++ else if (c == quote) quote = null
            c == '"' || c == '\'' -> quote = c
            c == '{' -> n++
            c == '}' -> n--
        }
    }
    return n
}

/** places() reads these lines as the core does for sure: nothing in them makes the end of a block hard to tell. */
private fun sureOfPlaces(lines: List<String>): Boolean = lines.none { l ->
    val t = l.bare()
    val m = if (PLACE in t) placeLine.find(t) else null
    val rest = t.removePrefix("}").removeSuffix("{")
    when {
        t.startsWith("#") && PLACE !in t && '{' !in t && '}' !in t -> false
        PLACE in t && (m == null || m.groupValues[3].isNotEmpty()) -> true
        // Where a text ends, and where a note begins behind one.
        '#' in t && ('"' in t || '\'' in t || noteInPattern.containsMatchIn(t)) -> true
        else -> '{' in rest || '}' in rest || t.count { it == '\'' } % 2 != 0 || t.count { it == '"' } % 2 != 0
    }
}

private fun part(lines: List<String>, place: RulePlace): List<String> {
    val at = places(lines)
    return lines.filterIndexed { i, _ -> at[i] == place }
}

private fun placed(lines: List<String>) = lines.any { PLACE in it } && isOneText(lines)

/** Of a policy's or a list's rules those for connections: in version 2.1 the text has its MITM rules too. */
fun policyPart(lines: List<String>): List<String> = if (placed(lines)) part(lines, RulePlace.POLICY) else lines

/** The MITM rules in a policy's or a list's own text, without a line that says the version. Empty before version 2.1. */
fun mitmPart(lines: List<String>): List<String> = if (placed(lines)) part(lines, RulePlace.MITM) else emptyList()

internal fun saysSomething(l: String) = l.bare().let { it.isNotEmpty() && !it.startsWith("#") }

/** The text has MITM rules of its own. A name that it gives counts too: what is not sure is asked about. */
fun opensSites(lines: List<String>): Boolean = mitmPart(lines).any(::saysSomething)

/** The MITM rules of two texts are written the same. */
internal fun sameMitm(a: List<String>, b: List<String>): Boolean = mitmPart(a).filter(::saysSomething).map { it.trim() } == mitmPart(b).filter(::saysSomething).map { it.trim() }

/**
 * With the lines now in place of was, a rule list may open other sites, or do
 * something else there. Names that its other rules give can change that from
 * outside of the blocks, and so can all that the policy takes, where a MITM rule
 * is not for one plain site: as with "*", ~ads or port == 443.
 */
fun opensOthers(was: List<String>, now: List<String>): Boolean {
    fun said(lines: List<String>) = lines.filter(::saysSomething).map { it.trim() }
    val new = said(mitmPart(now))
    if (new.isEmpty()) return false
    if (!sureOfPlaces(was) || !sureOfPlaces(now)) return said(now) != said(was)
    if (new != said(mitmPart(was))) return true
    val rules = said(policyPart(now))
    return rules != said(policyPart(was)) && (rules.any(names::containsMatchIn) || !new.all(ofOneSite::containsMatchIn))
}

private val ofOneSite = Regex("""^!?=?[\p{L}\p{N}._-]+(/[^\s*?]*)?(\s*->.*)?(\s+#.*)?$""")

/** A regular expression with a # in it, or what looks like one: said() may take that for a note. */
private val noteInPattern = Regex("""(^|[\s(,!])/.*#""")

private val names = Regex("""^((global|local)\s+)?(const|var|fn|use)\s""")

/** What is added below these lines becomes a MITM rule: @place mitm above them is for all of them. */
internal fun endsInMitm(lines: List<String>): Boolean = placed(lines) && places(lines + "a.example").last() == RulePlace.MITM

/**
 * The places of lines that can be left out where only the MITM rules count:
 * plain sites between plain sites, so none of them is a part of another rule.
 */
internal fun plainBetween(lines: List<String>): Set<Int> {
    if (!isOneText(lines)) return emptySet()
    val at = places(lines)
    val plain = lines.indices.map { i -> at[i] == RulePlace.POLICY && lines[i].said().let { it.isEmpty() || isPlainSite(it) || RuleText.isAddress(it) } }
    return (1 until lines.lastIndex).filter { plain[it - 1] && plain[it] && plain[it + 1] }.toSet()
}

/** The text gives names, which may be given once only. */
internal fun givesNames(lines: List<String>): Boolean = lines.any { names.containsMatchIn(it.bare()) }

/** What the MITM rules of a text depend on has "*", which stands for what the policy takes. */
internal fun namesAllSites(lines: List<String>): Boolean = (mitmPart(lines) + lines.filter { names.containsMatchIn(it.bare()) }).any { '*' in it }

/** Whether each line of rules in version 2.1 is only about where rules go. */
internal fun placeLines(lines: List<String>): List<Boolean> = if (placed(lines)) places(lines).map { it == RulePlace.NONE } else lines.map { false }

/**
 * The lines of rules in version 2 that say something: no notes, and not the one that says the version.
 * Of a policy or a list these are its rules for connections (policyPart).
 */
fun hissRules(lines: List<String>): List<String> {
    var head = true
    return policyPart(lines).filter { l ->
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

/** It has one text, for its MITM rules too. */
val Policy.isOneText: Boolean get() = isOneText(domains)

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
    var head = old.indexOfFirst { it.bare().isNotEmpty() }
    // Of a router's policy in version 2.1: "@place mitm" stands above all rules.
    val place = old.indexOfFirst { l -> placeLine.find(l.said())?.let { it.groupValues[2].isEmpty() } == true }
    if (place > head && old.subList(head + 1, place).none(::saysSomething)) head = place
    return old.take(head + 1) + new + old.drop(head + 1)
}

/** A text in version 2.1 with one more MITM rule: at the end of its last block for them, else in a new one. */
fun addingToOneText(rule: String, lines: List<String>): List<String> {
    val new = rule.trimEnd().lines()
    val at = places(lines)
    // For all rules of the text, without a block.
    if (lines.indices.any { at[it] == RulePlace.NONE && placeLine.find(lines[it].said())?.groupValues?.let { m -> m[1] == "mitm" && m[2].isEmpty() } == true }) return addingHiss(new.first(), lines) + new.drop(1)
    val block = new.map { if (it.isBlank()) "" else "  $it" }
    val begins = lines.indices.lastOrNull { at[it] == RulePlace.NONE && lines[it].said().let { l -> l.startsWith("@place") && "mitm" in l } }
    // Where it does not end with a line of its own, or that is not sure, the rule gets a new block.
    val ends = begins?.let { b -> (b + 1..lines.lastIndex).firstOrNull { at[it] != RulePlace.MITM } }?.takeIf { lines[it].said() == "}" && sureOfPlaces(lines) }
    if (ends != null) return lines.take(ends).dropLastWhile { it.isBlank() } + block + lines.drop(ends)
    return lines.dropLastWhile { it.isBlank() } + "" + "@place mitm {" + block + "}"
}

/** The line without its note: # outside of a text, behind a space or a bracket. */
private fun String.said(): String {
    val t = bare()
    if ('#' !in t) return t
    var quote: Char? = null
    var i = 0
    while (i < t.length) {
        val c = t[i]
        when {
            quote != null -> if (c == '\\' && quote == '"') i++ else if (c == quote) quote = null
            c == '"' || c == '\'' -> quote = c
            c == '#' && (i == 0 || t[i - 1].isWhitespace() || t[i - 1] in "{}()[],") -> return t.substring(0, i).trimEnd()
        }
        i++
    }
    return t
}

/**
 * After rules for one place were pasted in a text of version 2.1: they begin
 * with the line @place mitm or @place policy, maybe below the one that says the
 * version, and become a block, so that they go where that line says. from and
 * to: what was selected in the old text. null: it was something else.
 */
fun pastingPlace(old: String, from: Int, to: Int, new: String, cursor: Int): Pair<String, Int>? {
    if (from < 0 || from >= cursor || cursor > new.length || new.length - (cursor - from) != old.length - (to - from)) return null
    if (!new.startsWith(old.substring(0, from)) || new.substring(cursor) != old.substring(to)) return null
    // This runs with each letter that is typed.
    if (!new.substring(from, cursor).contains(PLACE)) return null
    val before = old.substring(0, from)
    val behind = old.substring(to)
    // Alone it is a whole text already.
    if (!isOneText(before) || (hissRules(before.split("\n")) + mitmPart(before.split("\n"))).isEmpty() && behind.isBlank()) return null
    val lines = new.substring(from, cursor).lines()
    val place = lines.indexOfFirst { l -> saysSomething(l) && !(isOneText(l) && l.said().startsWith("@rules")) }
    val word = placeLine.find(lines.getOrNull(place)?.said() ?: return null)?.groupValues?.takeIf { it[2].isEmpty() }?.get(1) ?: return null
    val body = lines.drop(place + 1).dropWhile { it.isBlank() }.dropLastWhile { it.isBlank() }.map { if (it.isBlank()) "" else "  $it" }
    val block = (listOf("@place $word {") + body + "}").joinToString("\n")
    val start = before + (if (before.endsWith("\n")) "" else "\n") + block
    return start + (if (behind.isEmpty() || behind.startsWith("\n")) "" else "\n") + behind to start.length
}

/** The rule answers in place of the site. */
internal fun answers(rule: String): Boolean = fakes.containsMatchIn(rule)

private val fakes = Regex("""->\s*fake\s*\(""")

/** A rule that starts by the clock. */
private val byClock = Regex("""(?<![\w.-])(on\s+time|turn_on|turn_off)\s*\(""")

/** Rules that start by the clock, or turn policies on and off when something else happens: with them the core changes the settings by itself. */
val Config.goesByClock: Boolean
    get() = (policies.asSequence().map { it.domains } + ruleLists.asSequence().map { it.domains })
        .any { rules -> isHiss(rules) && (hissRules(rules) + mitmPart(rules)).any { byClock.containsMatchIn(it) } }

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
    /** How many rules do not mean the same in version 2.1, or cannot be saved as they are. */
    val changed: Int = 0,
) {
    /** Of both texts, what is lost first. */
    val allNotes: List<Note> get() = (notes + tab?.notes.orEmpty()).sortedByDescending { it.lost }
    val allLost: Int get() = lost + (tab?.lost ?: 0)

    /** Both as the one text that the core made of them in version 2.1 (POST /v1/rules/upgrade). */
    fun upgraded(to: Conversion) = copy(text = to.text, notes = (allNotes + to.notes).sortedByDescending { it.lost }, lost = allLost, tab = null, changed = to.lost)

    /** The text without the line that says the version, to add to other rules. */
    fun toAdd(): String {
        notes.firstOrNull { it.lost }?.let { throw Exception(said(it.text)) }
        return withoutHead(text).trim()
    }

    /** The MITM rules of the one text, to add to others. */
    fun toAddToOneText(): String {
        notes.firstOrNull { it.lost }?.let { throw Exception(said(it.text)) }
        return mitmPart(text.lines()).joinToString("\n") { it.removePrefix("  ") }.trim('\n')
    }

    /** rule: as it was ("": about all of them). */
    data class Note(val rule: String, val text: String, val lost: Boolean)

    companion object {
        fun question(apps: List<String>, text: String, allTraffic: Boolean, lists: Boolean): JSONObject = question(text, "").put("apps", JSONArray(apps)).put("all_traffic", allTraffic).put("lists", lists)

        /** mode: "" for the rules of a policy, RULES_INTERCEPT for its MITM tab. */
        fun question(text: String, mode: String): JSONObject =
            JSONObject().put("text", text).put("mode", mode)

        /** For the core's POST /v1/rules/upgrade. */
        fun upgrade(text: String, tab: String): JSONObject = JSONObject().put("text", text).put("tab", tab)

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
