package com.ariuan.snake

import org.json.JSONObject

/**
 * The colours of code (JavaScript, JSON, HTML, CSS...), which the core found
 * (POST /v1/colours): no app reads these languages itself. Each part counts
 * from the start of the text, in UTF-16 units.
 */
data class CodeColours(val text: String, val parts: List<RulePart>) {
    /**
     * The parts for the text as it is now. What stands before and after the
     * place that changed keeps its colours until the core has read the text again.
     */
    fun carriedTo(now: String): List<RulePart> {
        if (now == text) return parts
        val most = minOf(now.length, text.length)
        var same = 0
        while (same < most && now[same] == text[same]) same++
        var after = 0
        while (after < most - same && now[now.length - 1 - after] == text[text.length - 1 - after]) after++
        val end = text.length - after // of what changed, in the old text
        val moved = now.length - text.length
        return parts.mapNotNull { p ->
            val stop = p.start + p.len
            when {
                stop <= same -> p
                p.start >= end -> p.copy(start = p.start + moved)
                // It was typed within the part.
                p.start < same && stop > end -> p.copy(len = p.len + moved)
                else -> null
            }
        }
    }

    companion object {
        const val SCRIPT = "text/javascript"

        fun question(text: String, type: String): String = JSONObject().put("text", text).put("type", type).toString()

        fun parse(text: String, answer: String) = CodeColours(text, parts(JSONObject(answer)))

        fun parts(o: JSONObject): List<RulePart> = o.objects("parts").map { RulePart(it.optInt("start"), it.optInt("len"), it.optString("kind")) }

        /** The parts that fit a text of this length, in order and each after the one before. */
        fun fitting(parts: List<RulePart>, length: Int): List<RulePart> {
            var at = 0
            return parts.filter { p -> (p.start >= at && p.len > 0 && p.len <= length - p.start).also { if (it) at = p.start + p.len } }
        }

        /** The parts within a piece of their text, counted from its start. */
        fun within(parts: List<RulePart>, from: Int, until: Int): List<RulePart> = parts.mapNotNull { p ->
            val start = maxOf(p.start, from)
            val end = minOf(p.start + p.len, until)
            if (end > start) RulePart(start - from, end - start, p.kind) else null
        }

        /** The content type of a body, for its colours, from its headers ("Name: value"); "": not known. */
        fun type(headers: List<String>, format: String = ""): String =
            // The text that stands for Protobuf has the strings and numbers of JSON.
            if (format == "protobuf") "application/json"
            else headers.firstOrNull { ':' in it && it.substringBefore(':').trim().equals("content-type", ignoreCase = true) }?.substringAfter(':')?.trim().orEmpty()
    }
}
