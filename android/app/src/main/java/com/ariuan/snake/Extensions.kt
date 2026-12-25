package com.ariuan.snake

import org.json.JSONObject
import java.text.Normalizer
import java.time.Instant
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.withContext

// Extensions: scripts that a person wrote and that rules ask (snake-core
// shared/extension, daemon/extensions.go). The code is in the settings;
// whether it may run is decided on each device, for each version of it.

/** The code of an extension, as saved (snake-core config.Extension). */
data class ExtensionCode(
    val name: String,
    val code: String,
    /** Set: it came with the policies of a router that this device follows, and changes on the router only. */
    val from: Origin? = null,
    val rest: Map<String, String> = emptyMap(),
) {
    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        put("name", name)
        put("code", code)
        from?.let { put("from", it.toJson()) }
    }

    companion object {
        /** The most that the core takes, in bytes. */
        const val MOST = 256 shl 10
        private val known = setOf("name", "code", "from")

        fun from(o: JSONObject) = ExtensionCode(o.optString("name"), o.optString("code"), Origin.of(o), o.rest(known))

        /** What a new one begins with. */
        val START = """
            // Rule: extension:NAME
            function connection(c) {
              // c.names, c.address, c.port, c.app, c.network, c.hour, c.weekday
              return c.names.some(n => n.endsWith("example.com"));
            }

        """.trimIndent()

        /** The same for a rule of a MITM tab. */
        val START_MESSAGES = """
            // MITM rule: extension:example.com;run:NAME
            function request(r) {
              // r.url, r.method, r.headers, r.body
              delete r.headers["x-tracking"];
            }

            function answer(a) {
              // a.url, a.status, a.headers, a.body (null: not text, or too long)
              if (a.body !== null) a.body = a.body.replace("old", "new");
            }

        """.trimIndent()

        // As snake-core shared/match CheckExtensionName.
        private fun begins(c: Int): Boolean =
            Character.isLetterOrDigit(c) || Character.getType(c).toByte().let { it == Character.LETTER_NUMBER || it == Character.OTHER_NUMBER }

        private fun fits(c: Int): Boolean = begins(c) || c == '.'.code || c == '_'.code || c == '-'.code ||
            Character.getType(c).toByte().let { it == Character.NON_SPACING_MARK || it == Character.COMBINING_SPACING_MARK || it == Character.ENCLOSING_MARK }

        /** Names with the same key are the same name, as the core compares them: letter by letter. */
        internal fun key(name: String): String = buildString { name.codePoints().forEach { appendCodePoint(Character.toLowerCase(it)) } }

        /** Why a name cannot be (null: it can). */
        fun nameProblem(name: String): String? = when {
            name.isEmpty() -> tr("Give the extension a name.")
            !name.codePoints().allMatch(::fits) || !begins(name.codePointAt(0)) ->
                tr("The name can have only letters, digits, dots, - and _, and begins with a letter or digit.")
            name.toByteArray().size > 64 -> tr("The name is too long.")
            else -> null
        }

        /** As it is typed in a rule: a file can have its é in two parts. */
        internal fun composed(name: String): String = Normalizer.normalize(name, Normalizer.Form.NFC)

        /** A name for the file. */
        fun nameOf(file: String): String {
            val stem = composed(file.split('.').firstOrNull { it.isNotEmpty() }.orEmpty())
            val out = StringBuilder()
            for (c in stem.codePoints()) {
                val s = if (fits(c)) String(Character.toChars(c)) else "-"
                if (out.isEmpty() && !begins(s.codePointAt(0))) continue
                if (out.toString().toByteArray().size + s.toByteArray().size > 64) break
                out.append(s)
            }
            return out.toString()
        }
    }
}

/** An extension as the core of this device has it. */
data class ExtensionInfo(
    val name: String,
    val allowed: Boolean,
    /** It failed several times in a row and rests. */
    val paused: Boolean = false,
    val code: String = "",
    /** Another version of it was allowed before. */
    val changed: Boolean = false,
    /** Why its last answer is missing. */
    val problem: String = "",
) {
    companion object {
        fun from(o: JSONObject) = ExtensionInfo(o.optString("name"), o.optBoolean("allowed"), o.has("paused") && !o.isNull("paused"), o.optString("code"), o.has("before") && !o.isNull("before"), o.optString("problem"))

        fun list(text: String): List<ExtensionInfo> = JSONObject("{\"l\":$text}").objects("l").map(::from)
    }
}

/**
 * A line of code or of a message, with what changed. The core worded it so
 * that nothing in it is hidden. kind: "+" new, "-" gone, "" it stayed.
 * number 0: none.
 */
data class ShownLine(val kind: String = "", val number: Int = 0, val text: String = "", val odd: Boolean = false) {
    companion object {
        fun from(o: JSONObject) = ShownLine(o.optString("kind"), o.optInt("number"), o.optString("text"), o.optBoolean("odd"))

        /** Lines to draw: a very long one is several, or it could be too high to be drawn. Only the first has the number. */
        fun pieces(lines: List<ShownLine>, length: Int = 1000): List<ShownLine> = lines.flatMap { line ->
            if (line.text.length <= length) return@flatMap listOf(line)
            val out = ArrayList<ShownLine>()
            var at = 0
            while (at < line.text.length) {
                var end = minOf(at + length, line.text.length)
                if (end < line.text.length && line.text[end - 1].isHighSurrogate()) end--
                out += line.copy(number = if (at == 0) line.number else 0, text = line.text.substring(at, end))
                at = end
            }
            out
        }
    }
}

/** The code for the person who may allow it. code is what to allow. */
data class ShownCode(val code: String, val lines: List<ShownLine>) {
    val changed: Boolean = lines.any { it.kind.isNotEmpty() }
    val odd: Boolean = lines.any { it.odd }

    companion object {
        fun parse(text: String): ShownCode = JSONObject(text).let { o -> ShownCode(o.optString("code"), o.objects("lines").map(ShownLine::from)) }
    }
}

/** problem: it says why an answer is missing; else the script wrote it. */
data class ExtensionLogLine(val time: Instant?, val text: String, val problem: Boolean) {
    companion object {
        fun list(text: String): List<ExtensionLogLine> =
            JSONObject("{\"l\":$text}").objects("l").map { ExtensionLogLine(time(it.optString("time")), it.optString("text"), it.optBoolean("problem")) }
    }
}

/** What came of code that was only looked at. */
data class ExtensionTrial(
    /** The functions it has; null: it does not run. */
    val functions: List<String>? = null,
    /** What it answered, in a sentence (null: see error). */
    val outcome: String? = null,
    /** It answers in the site's place. */
    val reply: Boolean = false,
    val lines: List<ShownLine> = emptyList(),
    /** Why there is no body, or not all of it: "missing", "cut", "other" or "long". */
    val bodyState: String = "",
    val edited: Boolean = false,
    val log: List<String> = emptyList(),
    val error: String? = null,
    /** Of the error, from 1; 0: not known. */
    val errorLine: Int = 0,
) {
    /** What to know about the body that it was tried with. */
    val bodyNote: String?
        get() = when (bodyState) {
            "cut" -> tr("Only the start of the body was kept, so it was tried with that.")
            "missing" -> tr("The body is not text, or was not kept, so it was tried without one.")
            "other" -> tr("The body is not text. An extension does not get it.")
            "long" -> tr("The body is too long. An extension does not get it.")
            else -> null
        }

    companion object {
        fun parse(text: String): ExtensionTrial {
            val o = JSONObject(text)
            val e = o.optJSONObject("error")
            val line = e?.optInt("line") ?: 0
            val lines = o.objects("lines").map(ShownLine::from)
            return ExtensionTrial(
                functions = o.optJSONObject("info")?.strings("functions"),
                outcome = if (e != null) null else o.optJSONObject("verdict")?.let(::said) ?: o.optJSONObject("change")?.let { did(it, lines) },
                reply = o.optJSONObject("change")?.optBoolean("reply") == true,
                lines = lines,
                bodyState = o.optString("body_state"),
                edited = o.optBoolean("edited"),
                log = o.strings("log"),
                error = e?.let {
                    val what = said(it.optString("message").controlsShown())
                    if (line > 0) tr("Line {0}: {1}", line, what) else what
                },
                errorLine = line,
            )
        }

        private fun said(v: JSONObject): String = when {
            v.optBoolean("block") -> tr("It says \u201cblock\u201d: the connection is stopped.")
            v.optBoolean("yes") -> tr("It says yes: a rule with this extension takes the connection.")
            v.optString("word").isNotEmpty() -> tr("It says \u201c{0}\u201d: a rule that asks for this word takes the connection.", v.optString("word").controlsShown())
            else -> tr("It says no: a rule with this extension does not take the connection.")
        }

        private fun did(c: JSONObject, lines: List<ShownLine>): String = when {
            c.optBoolean("block") -> tr("It stops this message.")
            c.optBoolean("reply") -> tr("It answers in the site\u2019s place. The site gets nothing.")
            lines.any { it.kind.isNotEmpty() } -> tr("It changes this message:")
            else -> tr("It changes nothing.")
        }

        /** What code is asked: about a connection, or a request that is kept (answer: the site's answer to it). */
        fun question(code: String, record: Record): JSONObject = JSONObject().put("code", code).put(
            "record",
            JSONObject().put("time", record.time).put("name", record.name).put("reverse_name", record.reverseName).put("dst", record.dst)
                .put("network", record.network).put("lookup", record.lookup).put("app", JSONObject().put("id", record.app)),
        )

        fun question(code: String, request: Long, answer: Boolean): JSONObject =
            JSONObject().put("code", code).put("live", request).put("function", if (answer) "answer" else "request")
    }
}

/** Names are the same in upper and lower case. */
fun Config.extension(name: String): ExtensionCode? = ExtensionCode.key(name).let { k -> extensions.firstOrNull { ExtensionCode.key(it.name) == k } }

private const val NAME_ENDS = """(?![\p{L}\p{M}\p{N}_.-])"""

/** A rule of a policy that names an extension; its first group is what is in front of the name. */
private fun ruleAsking(name: String) =
    Regex("""((?<![\p{L}\p{M}\p{N}_.-])extension(?:\s*\[[^\]]*\])?\s*:\s*)${Regex.escape(name)}$NAME_ENDS""", RegexOption.IGNORE_CASE)

/** The rules with another name for an extension. */
internal fun List<String>.asking(old: String, now: String): List<String> = ruleAsking(old).let { r -> map { line -> r.replace(line) { it.groupValues[1] + now } } }

/** The policies whose rules name an extension. */
fun Config.policiesAsking(name: String): List<Policy> {
    val asks = ruleAsking(name)
    val runs = Regex(""";\s*run:\s*["']?${Regex.escape(name)}$NAME_ENDS""", RegexOption.IGNORE_CASE)
    return policies.filter { p -> p.domains.any { asks.containsMatchIn(it) } || p.mitm.any { runs.containsMatchIn(it) } }
}

/**
 * Where a line of a text is, without its end. Lines end as an editor and the
 * core count them: at a line feed. null: there is no such line, or nothing in it.
 */
internal fun lineRange(text: String, line: Int): IntRange? {
    var start = 0
    repeat(line - 1) {
        start = text.indexOf('\n', start) + 1
        if (start == 0) return null
    }
    val end = text.indexOf('\n', start).let { if (it < 0) text.length else it }
    return if (end > start) start until end else null
}

/** What an editor made of an extension: the settings with it, or why it cannot be saved. */
sealed interface ExtensionSave {
    data class Changed(val config: Config) : ExtensionSave
    data class Refused(val why: String) : ExtensionSave
}

/** Saves an extension in place of the one it was (null: a new one). */
fun Config.withExtension(typed: ExtensionCode, old: String?): ExtensionSave {
    val it = typed.copy(name = ExtensionCode.composed(typed.name.trim()))
    ExtensionCode.nameProblem(it.name)?.let { why -> return ExtensionSave.Refused(why) }
    if (it.code.toByteArray().size > ExtensionCode.MOST) return ExtensionSave.Refused(tr("The code is too long: 256 KB are the most."))
    val was = old?.let(::extension)
    val other = extension(it.name)
    if (other != null && other !== was) return ExtensionSave.Refused(tr("There is another extension with this name."))
    if (was != null && ExtensionCode.key(was.name) != ExtensionCode.key(it.name)) {
        policiesAsking(was.name).firstOrNull()?.let { p ->
            return ExtensionSave.Refused(tr("The policy \u201c{0}\u201d uses this extension by its name, so the name has to stay.", p.name))
        }
    }
    return ExtensionSave.Changed(copy(extensions = if (was == null) extensions + it else extensions.map { x -> if (x === was) it else x }))
}

fun Config.withoutExtension(name: String): Config = ExtensionCode.key(name).let { k -> copy(extensions = extensions.filter { ExtensionCode.key(it.name) != k }) }

/**
 * What the core says of the extensions, beside the settings; read while a
 * page shows them. call asks /v1/extensions. Main thread only; the answers
 * hold all the code, so they are read on another one.
 */
class ExtensionWork(private val call: suspend (method: String, path: String, body: JSONObject?) -> String) {
    val list = MutableStateFlow<List<ExtensionInfo>>(emptyList())

    /** Why it could not be read the last time. */
    val problem = MutableStateFlow<String?>(null)

    /** Changes that wait for the core: its answers from before them are old. */
    private var waiting = 0
    private var turn = 0

    suspend fun read() {
        val mine = turn
        outcomeOf { parsed(ExtensionInfo::list) { call("GET", "", null) } }.onSuccess {
            if (waiting > 0 || mine != turn) return
            list.value = it
            problem.value = null
        }.onFailure { if (waiting == 0 && mine == turn) problem.value = it.reason }
    }

    private suspend fun <T> parsed(read: (String) -> T, answer: suspend () -> String): T = withContext(Dispatchers.Default) { read(answer()) }

    private fun place(name: String) = "/" + pathPart(name)

    suspend fun code(name: String): ShownCode = parsed(ShownCode::parse) { call("GET", place(name) + "/lines", null) }

    /** Lets it run with this code, or not any more (null). Shown at once; answers why it was refused, and it is then as before. */
    suspend fun allow(name: String, code: String?): String? {
        val was = list.value
        turn++
        waiting++
        list.value = was.map { if (ExtensionCode.key(it.name) == ExtensionCode.key(name)) it.copy(allowed = code != null, changed = code == null && it.changed) else it }
        val got = try {
            outcomeOf {
                parsed(ExtensionInfo::list) { if (code != null) call("POST", place(name) + "/allow", JSONObject().put("code", code)) else call("DELETE", place(name) + "/allow", null) }
            }
        } finally {
            waiting--
            turn++
        }
        if (waiting == 0) list.value = got.getOrDefault(was)
        return got.exceptionOrNull()?.reason
    }

    suspend fun log(name: String): List<ExtensionLogLine> = parsed(ExtensionLogLine::list) { call("GET", place(name) + "/log", null) }

    suspend fun clearLog(name: String) {
        call("DELETE", place(name) + "/log", null)
    }

    /** Runs the code once, without asking its functions anything. */
    suspend fun check(code: String): ExtensionTrial = parsed(ExtensionTrial::parse) { call("POST", "/check", JSONObject().put("code", code)) }

    /** Asks code about something that was there (ExtensionTrial.question). It has no effect. */
    suspend fun trial(question: JSONObject): ExtensionTrial = parsed(ExtensionTrial::parse) { call("POST", "/try", question) }
}
