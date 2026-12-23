package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.temporal.ChronoUnit
import java.util.Locale

/** Line breaks and other characters that do not show, written out: part of such a text can come from elsewhere. */
internal fun String.controlsShown(): String {
    fun odd(c: Int): Boolean = when (Character.getType(c).toByte()) {
        // What joins emoji, and letters of Persian, belongs to the text.
        Character.FORMAT -> c != 0x200C && c != 0x200D
        Character.CONTROL, Character.LINE_SEPARATOR, Character.PARAGRAPH_SEPARATOR -> true
        else -> false
    }
    if (codePoints().noneMatch { odd(it) }) return this
    return buildString { this@controlsShown.codePoints().forEach { if (odd(it)) append("\\u{").append(it.toString(16)).append('}') else appendCodePoint(it) } }
}

/** One thing the core reported (GET /v1/logs). seq: larger for a later line, also after it started again. */
data class LogLine(val seq: Long, val time: Instant, val text: String) {
    val shown: String = text.controlsShown()

    fun timeText(zone: ZoneId = ZoneId.systemDefault(), locale: Locale = Locale.getDefault()): String =
        time.atZone(zone).format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT, FormatStyle.MEDIUM).withLocale(locale))

    companion object {
        fun list(text: String): List<LogLine> {
            val a = JSONArray(text)
            return (0 until a.length()).mapNotNull { a.optJSONObject(it) }.map { o ->
                LogLine(o.optLong("seq"), runCatching { java.time.OffsetDateTime.parse(o.optString("time")).toInstant() }.getOrDefault(Instant.EPOCH), o.optString("text"))
            }
        }
    }
}

/** The newest lines of the core's log, the oldest first. */
data class HelperLog(val lines: List<LogLine> = emptyList()) {
    /** The line after which to ask for more. */
    val last: Long get() = lines.lastOrNull()?.seq ?: 0

    /** As text, to send to somebody: the times as numbers, so everybody reads the same. */
    val text: String get() = lines.joinToString("\n") { "${it.time.truncatedTo(ChronoUnit.SECONDS)} ${it.shown}" }

    /**
     * The newest part of the text, for another app: Android hands over 1 MB at
     * most between apps, and the text goes along twice at two bytes a
     * character (Intent copies EXTRA_TEXT into its ClipData).
     */
    val shareText: String
        get() {
            val all = text
            if (all.length <= SHARE_MOST) return all
            // From the start of a line.
            return tr("The log is long: these are its newest lines.") + "\n" + all.takeLast(SHARE_MOST).substringAfter('\n')
        }

    /** With the lines answered to after, unless others came meanwhile. */
    fun adding(new: List<LogLine>, after: Long): HelperLog {
        if (after != last || new.isEmpty()) return this
        // A core whose clock was set back answers from its start.
        val kept = if (new.first().seq <= last) emptyList() else lines
        return HelperLog((kept + new).takeLast(MOST))
    }

    companion object {
        const val MOST = 500
        const val SHARE_MOST = 100_000
    }
}

/** A question for DNS (POST /v1/lookup). */
data class LookupQuestion(
    /** A name, or an address to find the name of. */
    val name: String = "",
    val type: String = "A",
    /** "": where the policies send it; DIRECT; or a tunnel's id. */
    val via: String = "",
    /** The DNS server's address; "": the network's, or the tunnel's own. */
    val server: String = "",
) {
    /** What the choice of way means, before it is asked. */
    val footer: String
        get() = when (via) {
            "" -> tr("Asked as a program Snake does not know would ask: rules for single apps do not count. So a name can go out directly here that goes through a tunnel from the app itself.")
            DIRECT -> tr("Sent past your tunnels: the network and its DNS server see the name.")
            else -> tr("Sent through this tunnel only.")
        }

    /**
     * Without what was typed around the name: a pasted link asks for its site,
     * and a name in other letters for the form DNS knows, which ascii gives
     * (null when it has none).
     */
    fun trimmed(ascii: (String) -> String?): LookupQuestion {
        val host = host(name.trim())
        return copy(name = if (host.all { it.code < 128 }) host else ascii(host) ?: host, server = server.trim())
    }

    fun toJson(): JSONObject = JSONObject().put("name", name).put("type", type).put("via", via).put("server", server)

    companion object {
        /** The kinds of record the core can ask for. */
        val TYPES = listOf("A", "AAAA", "HTTPS", "CNAME", "MX", "TXT", "NS", "SOA", "SRV", "PTR", "CAA")

        /** The way that goes past the tunnels. */
        const val DIRECT = "direct"

        private fun host(typed: String): String {
            // A part of a network's reverse zone has a "/" in its name (RFC 2317).
            if ("://" !in typed && typed.lowercase().removeSuffix(".").endsWith(".arpa")) return typed
            var name = typed.substringAfter("://").takeWhile { it !in "/?#" }.substringAfterLast('@')
            if (name.startsWith("[") && "]" in name) {
                name = name.substring(1, name.indexOf(']'))
            } else {
                // One colon: a port. An IPv6 address has more.
                val parts = name.split(":")
                if (parts.size == 2 && parts[1].all { it.isDigit() }) name = parts[0]
            }
            return name
        }
    }
}

/** What DNS answered. */
data class LookupAnswer(
    val server: String = "",
    /** DIRECT, a tunnel's id, "block" when Snake answered it itself, or "" when it could not be sent. */
    val via: String = "",
    val policyName: String = "",
    val rcode: String = "",
    val tookMs: Double = 0.0,
    val records: List<Entry> = emptyList(),
    /** There is more than records holds, or a part that cannot be read. */
    val cut: Boolean = false,
    val error: String = "",
) {
    /** section: "answer" or "authority" (who to ask instead). */
    data class Entry(val section: String, val name: String, val type: String, val ttl: Long, val data: String) {
        val title: String get() = type + "  " + data.controlsShown()

        /** Whose it is and how long it may be kept. */
        val detail: String get() = name.controlsShown() + " \u00b7 " + tr("keep {0} s", ttl)
    }

    /** The records that answer the question, and those that say which server knows the names there. */
    val answers: List<Entry> get() = records.filter { it.section == "answer" }
    val others: List<Entry> get() = records.filter { it.section != "answer" }

    /** Why there are none, for the person; null when there are. */
    val problem: String?
        get() = when {
            error.isNotEmpty() -> capital(error)
            via == "block" && rcode == "NXDOMAIN" -> tr("Snake itself answered that there is no such name.")
            rcode == "NOERROR" || rcode.isEmpty() -> when {
                answers.isNotEmpty() -> null
                cut -> tr("The answer could not be read.")
                else -> tr("The name exists, but it has no record of this type.")
            }
            rcode == "NXDOMAIN" -> tr("There is no such name.")
            rcode == "SERVFAIL" -> tr("The DNS server could not find it out.")
            rcode == "REFUSED" -> tr("The DNS server refused to answer.")
            else -> tr("The DNS server answered {0}.", rcode)
        }

    /** Which way the question went, for the person. */
    fun way(tunnelName: (String) -> String): String = listOfNotNull(
        when (via) {
            "" -> tr("Not sent")
            "block" -> tr("Answered by Snake itself")
            LookupQuestion.DIRECT -> tr("Sent directly")
            else -> tr("Sent through \u201c{0}\u201d", tunnelName(via))
        },
        if (server.isNotEmpty() && via.isNotEmpty()) tr("DNS server {0}", server) else null,
        if (policyName.isNotEmpty()) tr("policy \u201c{0}\u201d", policyName) else null,
        if (tookMs > 0) tr("{0} ms", Math.round(tookMs)) else null,
    ).joinToString(" \u00b7 ")

    companion object {
        fun parse(text: String): LookupAnswer {
            val o = JSONObject(text)
            return LookupAnswer(
                server = o.optString("server"),
                via = o.optString("via"),
                policyName = o.optString("policy_name"),
                rcode = o.optString("rcode"),
                tookMs = o.optDouble("took_ms", 0.0),
                records = o.objects("records").map { Entry(it.optString("section"), it.optString("name"), it.optString("type"), it.optLong("ttl"), it.optString("data")) },
                cut = o.optBoolean("cut"),
                error = o.optString("error"),
            )
        }
    }
}
