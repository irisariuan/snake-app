package com.ariuan.snake

import kotlin.math.roundToLong
import org.json.JSONArray
import org.json.JSONObject

/** A fake: line in parts (sitelist.Fake in snake-core): Snake answers a request itself. */
data class FakeResponse(
    /** With a path, as in the line. */
    val site: String = "",
    val methods: List<String> = emptyList(),
    /** What a request must have in its address, as id=1 or only id, and its headers, as X-Test: 1. */
    val params: List<String> = emptyList(),
    val reqHeaders: List<String> = emptyList(),
    /** What a request must contain, in part of it ("": anywhere). */
    val text: String = "",
    val part: String = "",
    val regex: Boolean = false,
    val apps: List<String> = emptyList(),
    val status: Int = 200,
    /** The Content-Type ("": the core finds it out). */
    val type: String = "",
    val headers: List<Pair<String, String>> = emptyList(),
    /** Base64 with binary. */
    val body: String = "",
    val binary: Boolean = false,
    val vars: Boolean = false,
    val delayMs: Long = 0,
    /** What stands behind # in the line. */
    val comment: String = "",
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("site", site)
        put("status", status)
        if (methods.isNotEmpty()) put("methods", JSONArray(methods))
        if (params.isNotEmpty()) put("params", JSONArray(params))
        if (reqHeaders.isNotEmpty()) put("req_headers", JSONArray(reqHeaders))
        if (text.isNotEmpty()) {
            put("text", text)
            if (part.isNotEmpty()) put("part", part)
            if (regex) put("regex", true)
        }
        if (apps.isNotEmpty()) put("apps", JSONArray(apps))
        if (type.isNotEmpty()) put("type", type)
        if (headers.isNotEmpty()) put("headers", JSONArray(headers.map { JSONObject().put("name", it.first).put("value", it.second) }))
        if (body.isNotEmpty()) put("body", body)
        if (binary) put("binary", true)
        if (vars) put("vars", true)
        if (delayMs != 0L) put("delay_ms", delayMs)
        if (comment.isNotEmpty()) put("comment", comment)
    }

    companion object {
        fun from(o: JSONObject) = FakeResponse(
            site = o.optString("site"),
            methods = o.strings("methods"),
            params = o.strings("params"),
            reqHeaders = o.strings("req_headers"),
            text = o.optString("text"),
            part = o.optString("part"),
            regex = o.optBoolean("regex"),
            apps = o.strings("apps"),
            status = o.optInt("status", 200),
            type = o.optString("type"),
            headers = o.objects("headers").map { it.optString("name") to it.optString("value") },
            body = o.optString("body"),
            binary = o.optBoolean("binary"),
            vars = o.optBoolean("vars"),
            delayMs = o.optLong("delay_ms"),
            comment = o.optString("comment"),
        )
    }
}

/** A fake: line in the text of a policy's MITM tab; at: its place among the lines. */
data class FakeEntry(val at: Int, val line: String)

private val fakeStart = Regex("""^fake\s*[\[:]""", RegexOption.IGNORE_CASE)

fun fakeLines(text: String): List<FakeEntry> =
    text.split("\n").mapIndexedNotNull { i, l -> l.trim().let { if (fakeStart.containsMatchIn(it)) FakeEntry(i, it) else null } }

/** The text with line in the place of old, or at its end when that is gone or null. */
fun puttingFake(line: String, old: FakeEntry?, text: String): String {
    val lines = text.split("\n").toMutableList()
    val now = fakeLines(text)
    val at = old?.let { o -> now.firstOrNull { it == o } ?: now.firstOrNull { it.line == o.line } }?.at
    if (at != null) {
        lines[at] = line
    } else {
        while (lines.isNotEmpty() && lines.last().isBlank()) lines.removeAt(lines.lastIndex)
        lines.add(line)
    }
    return lines.joinToString("\n")
}

/** A fake response as the form has it. */
data class FakeForm(
    val fake: FakeResponse,
    /** The line it is made from (null: a new one). */
    val old: FakeEntry?,
    val status: String,
    val methods: String,
    /** Conditions, one a line. */
    val params: String,
    val reqHeaders: String,
    /** "Name: value", one a line. */
    val headers: String,
    /** In seconds. */
    val delay: String,
    val apps: String,
) {
    /** What the form says, or what is wrong with it. */
    fun read(): Pair<FakeResponse?, String?> {
        val number = status.trim().toIntOrNull()?.takeIf { it != 0 } ?: return null to tr("Enter the status as a number, such as 404.")
        val lines = headers.lines().filter { it.isNotBlank() }
        if (lines.any { ':' !in it }) return null to tr("Write each header as Name: value, one per line.")
        val seconds = delay.trim().replace(',', '.').ifEmpty { "0" }.toDoubleOrNull()?.takeIf { it in 0.0..60.0 }
            ?: return null to tr("Enter the delay in seconds, 60 at most.")
        ContentRule.appsProblem(apps)?.let { return null to it }
        return fake.copy(
            site = fake.site.trim(),
            status = number,
            methods = methods.split(Regex("""[,\s]+""")).filter { it.isNotEmpty() }.map { it.uppercase(java.util.Locale.ROOT) },
            params = params.lines().map { it.trim() }.filter { it.isNotEmpty() },
            reqHeaders = reqHeaders.lines().map { it.trim() }.filter { it.isNotEmpty() },
            headers = lines.map { it.substringBefore(':').trim() to it.substringAfter(':').trim() },
            body = if (fake.binary) fake.body.filterNot { it.isWhitespace() } else fake.body,
            delayMs = (seconds * 1000).roundToLong(),
            apps = RuleText.parse(apps, RULES_APPS).filter { it.kind == RuleText.Kind.App }.map { it.value }.distinct(),
        ) to null
    }

    companion object {
        fun of(f: FakeResponse = FakeResponse(), old: FakeEntry? = null) = FakeForm(
            fake = f,
            old = old,
            status = f.status.toString(),
            methods = f.methods.joinToString(", "),
            params = f.params.joinToString("\n"),
            reqHeaders = f.reqHeaders.joinToString("\n"),
            headers = f.headers.joinToString("\n") { "${it.first}: ${it.second}" },
            delay = when {
                f.delayMs == 0L -> ""
                f.delayMs % 1000 == 0L -> (f.delayMs / 1000).toString()
                else -> (f.delayMs / 1000.0).toString()
            },
            apps = RuleText.addingApps("", f.apps),
        )
    }
}

/** The parts of a fake: line (null: it cannot be read). */
suspend fun AppModel.readFake(line: String): FakeResponse? =
    JSONObject(mitm("POST", "/fake", JSONObject().put("line", line))).optJSONObject("fake")?.let(FakeResponse::from)

/** The line of a fake response; the core says what is wrong with it. */
suspend fun AppModel.writeFake(fake: FakeResponse): String {
    val answer = JSONObject(mitm("POST", "/fake", JSONObject().put("fake", fake.toJson())))
    return answer.optString("line").ifEmpty { throw Exception(said(answer.optString("error"))) }
}
