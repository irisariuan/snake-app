package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject
import java.util.Collections

// Rules made from a request of the live traffic, and tried on one
// (snake-core shared/tryrule and shared/parsed/compare.go, snake-hiss sitelist/make.go).
// The core does both; nothing is sent.

/** The feature of a core that makes and tries rules, and says what they changed. */
const val FEATURE_TRY = "mitm_try"

private val loneStar = Regex("""\s*\*(\s*|\s+#.*)""")

/** "*" alone on a line of the MITM tab is the sites in the policy's rules. */
const val FEATURE_STARS = "named_stars"

/** What rules, extensions or the person changed of one part of a message. */
data class MessageChange(
    /** "request" or "answer". */
    val of: String,
    /** "address", "method", "status", "headers" or "body". */
    val part: String,
    val lines: List<Line>,
    /** Only the start of the body is known. */
    val cut: Boolean = false,
) {
    /** kind "": the same on both sides; [OLD], [NEW]; [SKIP] stands for n lines that are the same, [MORE] for changes left out. */
    data class Line(val kind: String, val n: Int, val pieces: List<Piece>)

    /** changed: it is what is different in its line. */
    data class Piece(val text: String, val changed: Boolean)

    val title: String
        get() = when {
            part == "address" -> tr("Address")
            part == "method" -> tr("Method")
            part == "status" -> tr("Status")
            of == "request" -> if (part == "headers") tr("Request headers") else tr("Request body")
            else -> if (part == "headers") tr("Answer headers") else tr("Answer body")
        }

    companion object {
        const val OLD = "old"
        const val NEW = "new"
        const val SKIP = "skip"
        const val MORE = "more"

        fun from(o: JSONObject) = MessageChange(
            of = o.optString("of"),
            part = o.optString("part"),
            lines = o.objects("lines").map { l -> Line(l.optString("kind"), l.optInt("n"), l.objects("pieces").map { Piece(it.optString("text"), it.optBoolean("changed")) }) },
            cut = o.optBoolean("cut"),
        )
    }
}

/** The form of a rule that is made from a request (sitelist.Make). */
data class RuleForm(
    val kind: String = BLOCK,
    /** For all of the site, not only this address. */
    val whole: Boolean = false,
    /** Only for requests with this one ("": for all). */
    val method: String = "",
    val what: String = TEXT,
    val direction: String = CONTENT_DOWNLOAD,
    /** The text, or the field: user.name. */
    val find: String = "",
    /** Of the header. */
    val name: String = "",
    val to: String = "",
    val remove: Boolean = false,
) {
    /** What it changes is not named yet. */
    val isIncomplete: Boolean get() = kind == CHANGE && (if (what == HEADER) name else find).isEmpty()

    fun toJson(): JSONObject = JSONObject().put("do", kind).put("whole", whole).put("method", method).put("what", what).put("in", direction)
        .put("find", find).put("name", name).put("to", to).put("remove", remove)

    companion object {
        const val BLOCK = "block"
        const val CHANGE = "change"
        const val FAKE = "fake"
        const val TEXT = "text"
        const val HEADER = "header"
        const val FIELD = "field"

        val kinds: List<Pair<String, String>> get() = listOf(BLOCK to tr("Block"), CHANGE to tr("Change"), FAKE to tr("Fake"))
        val whats: List<Pair<String, String>> get() = listOf(TEXT to tr("A text"), HEADER to tr("A header"), FIELD to tr("A JSON field"))
    }
}

/** A rule made from a request (tryrule.Made). */
data class MadeRule(
    val line: String = "",
    val warning: String = "",
    /** What is wrong with the form. */
    val error: String = "",
    /** A line cannot say the address exactly: it takes more than that. */
    val wider: Boolean = false,
    /** The form of a fake: line, with the site's answer in it. */
    val fake: FakeResponse? = null,
) {
    companion object {
        fun parse(text: String): MadeRule = JSONObject(text).let {
            MadeRule(it.optString("line"), it.optString("warning"), it.optString("error"), it.optBoolean("wider"), it.optJSONObject("fake")?.let(FakeResponse::from))
        }
    }
}

/** What rules would have done with a request (tryrule.Result). */
data class RuleTrial(
    val lines: List<Line> = emptyList(),
    val content: List<Line> = emptyList(),
    val opened: Boolean = false,
    val blocked: String = "",
    val faked: Boolean = false,
    val changes: List<MessageChange> = emptyList(),
    /** What is known of the bodies: "" for all, "cut", "missing", "other". */
    val request: String = "",
    val answer: String = "",
    val noAnswer: Boolean = false,
    /** The rules write more than is tried. */
    val long: Boolean = false,
) {
    data class Line(val state: String, val count: Int = 0, val error: String = "") {
        /** "Matches", "Is for other requests". */
        val words: String
            get() = when (state) {
                "matched" -> if (count > 1) tr("Matches {0} times", count) else tr("Matches")
                "none" -> tr("Is for this request, but does not find its text")
                "unreached" -> tr("Not reached: another rule came first")
                "other" -> tr("Is for other requests")
                "other_app" -> tr("Is for other apps")
                "opens" -> tr("Has Snake open this site")
                "leaves" -> tr("Leaves this site alone")
                "untried" -> tr("Cannot be tested here")
                "wrong" -> if (error.isEmpty()) tr("Cannot be read") else said(error)
                else -> state
            }

        /** It is about this request, or needs a look. */
        val counts: Boolean get() = state != "other" && state != "other_app" && state != "blank"
        val isWrong: Boolean get() = state == "wrong"
    }

    /** What would have become of the request, in a sentence. */
    val outcome: String
        get() = when {
            !opened -> tr("Snake would not open this site: no rule here lists it.")
            blocked == "upload" -> tr("The request would be blocked.")
            blocked.isNotEmpty() -> tr("The answer would be blocked.")
            faked -> tr("Snake would answer in place of the site.")
            changes.isEmpty() -> tr("Nothing would change.")
            else -> tr("This would change:")
        }

    /** What it does not say. */
    val notes: List<String>
        get() = listOfNotNull(
            if (noAnswer && blocked != "upload" && !faked) tr("There is no answer from the site, so only the request was tested.") else null,
            if (request == "missing" || answer == "missing") tr("A body was not kept, so rules that look into it find nothing here.") else null,
            if (request == "cut" || answer == "cut") tr("Only the start of a body was kept, so only that was tested.") else null,
            if (long) tr("These rules make the body much longer. Only a part of that was tested.") else null,
            if ((lines + content).any { it.state == "untried" }) tr("Extensions and rules for WebSocket messages are not tested.") else null,
        )

    /** For all of so many lines, of which those without were not tested. */
    fun among(size: Int, without: Set<Int>): RuleTrial {
        if (without.isEmpty()) return this
        val tested = lines.iterator()
        return copy(lines = (0 until size).mapNotNull { i -> if (i in without) Line("other") else if (tested.hasNext()) tested.next() else null })
    }

    companion object {
        fun parse(text: String): RuleTrial = JSONObject(text).let { o ->
            fun lines(name: String) = o.objects(name).map { Line(it.optString("state"), it.optInt("count"), it.optString("error")) }
            RuleTrial(
                lines = lines("lines"),
                content = lines("content"),
                opened = o.optBoolean("opened"),
                blocked = o.optString("blocked"),
                faked = o.optBoolean("faked"),
                changes = o.objects("changes").map(MessageChange::from),
                request = o.optString("request"),
                answer = o.optString("answer"),
                noAnswer = o.optBoolean("no_answer"),
                long = o.optBoolean("long"),
            )
        }
    }
}

/**
 * The lines with a new one. The first fake: line that fits a request answers
 * it, so a new one goes before the others.
 */
fun addingRule(line: String, lines: List<String>): List<String> = if (fakeLines(line).isEmpty()) lines + line else listOf(line) + lines

/** line: in the version of the policy (AppModel.lineFor). Rules that wait for a yes go on waiting, and this one with them. null: the policy is gone. */
fun Config.addingRule(line: String, policy: Int): Config? =
    if (policies.none { it.id == policy }) null else copy(policies = policies.map { if (it.id == policy) it.withMitmRule(line) else it })

/** With a new line among its MITM rules, which is in the version of the policy. */
fun Policy.withMitmRule(line: String): Policy = if (isOneText && from == null) copy(domains = tabWith(line)) else copy(mitm = tabWith(line))

/** The text that has the MITM rules, with a new line: the MITM tab or, in version 2.1, the policy's one text. A router's policy keeps the tab for the person's own. */
fun Policy.tabWith(line: String): List<String> = if (isOneText && from == null) addingToOneText(line, domains) else if (inHiss) addingToTab(line, mitm) else addingRule(line, mitm)

/** Where a line that tabWith added is among the lines. */
fun placeOf(line: String, lines: List<String>): Int {
    // In one text it stands in a block.
    val new = line.lines().let { l -> if (isOneText(lines) && Collections.indexOfSubList(lines, l) < 0) l.map { if (it.isBlank()) "" else "  $it" } else l }
    val before = !isOneText(lines) && if (isHiss(lines)) answers(line) else fakeLines(line).isNotEmpty()
    val at = if (before) Collections.indexOfSubList(lines, new) else Collections.lastIndexOfSubList(lines, new)
    return at + maxOf(0, new.indexOfFirst { it.isNotBlank() && !it.startsWith("#") })
}

/** A line that the core wrote for a MITM tab, for one in version 2 or, with oneText, for a text in 2.1. It fails with what has no form there. */
suspend fun AppModel.inHiss(line: String, oneText: Boolean = false): String {
    val made = convertTab(line)
    return if (oneText) made.upgraded(upgradeRules("", made.text)).toAddToOneText() else made.toAdd()
}

suspend fun AppModel.makeRule(id: Long, form: RuleForm): MadeRule =
    MadeRule.parse(mitm("POST", "/rule", JSONObject().put("id", id).put("make", form.toJson())))

/** Nothing is sent, saved or counted. */
suspend fun AppModel.tryRules(id: Long, lines: List<String>, of: Policy?): RuleTrial {
    // The core takes only so many lines, and a policy can have thousands of sites.
    val without = if (lines.size > 2000) plainBetween(lines) else emptySet()
    val ask = JSONObject().put("id", id).put("lines", JSONArray(lines.filterIndexed { i, _ -> i !in without })).put("content", JSONArray(of?.content.orEmpty().map { it.toJson() }))
    // "*" stands for the sites in the policy's rules. They can be many: only where it is used.
    if (of != null && (if (isHiss(lines)) (if (isOneText(lines)) namesAllSites(lines) else lines.any { '*' in it }) else lines.any(loneStar::matches))) ask.put("policy", of.toJson())
    return RuleTrial.parse(mitm("POST", "/try", ask)).among(lines.size, without)
}
