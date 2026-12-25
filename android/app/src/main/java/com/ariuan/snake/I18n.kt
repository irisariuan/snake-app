package com.ariuan.snake

import android.content.Context
import android.os.LocaleList
import org.json.JSONObject

// The app's words in the reader's language (Chinese, Korean, Japanese).
//
// The code holds the English text; i18n/phrases.py collects it, and the
// translations are in i18n/*.json, one file per language for every Snake
// app. The script writes res/raw-<language>/phrases.json from them, and
// Android picks the file of the language the app runs in.
//
// - tr("Delete {0}?", name): a text the app words itself.
// - mark("Overview"): a text kept somewhere for tr(…) later. The
//   language can change while the process lives, so nothing that is
//   made once (an enum, a constant) may hold a translated text.
// - said(text): a text the core or a computer's helper worded, which
//   arrives in English.
//
// A text without a translation shows in English.

/** The app's own text in the reader's language, with the values put in. */
fun tr(text: String, vararg values: Any?): String = Phrasebook.current.text(text, values)

/** Names a text for the translators; `tr` it where it is shown. */
fun mark(text: String): String = text

/** The core's text in the reader's language. */
fun said(text: String): String = Phrasebook.current.said(text)

/** The translations of one language. */
class Phrasebook(private val app: Map<String, String> = emptyMap(), private val core: Map<String, String> = emptyMap()) {
    private class Pattern(val parts: List<String>, val text: String)

    /** The core's texts with values in them, the most telling first. */
    private val patterns = core.mapNotNull { (key, text) -> parts(key).takeIf { it.size > 1 }?.let { Pattern(it, text) } }
        .sortedWith(compareByDescending<Pattern> { p -> p.parts.sumOf { it.length } }.thenBy { it.text })

    /** What `said` found before: the lists ask for the same few texts again and again. */
    private val found = HashMap<String, String>()

    fun text(key: String, values: Array<out Any?>): String {
        val text = app[key] ?: key
        return if (values.isEmpty()) text else fill(text, values.map { it.toString() })
    }

    fun said(text: String): String {
        if (core.isEmpty() || text.isEmpty()) return text
        synchronized(found) {
            found[text]?.let { return it }
            val words = translated(text, 0)
            if (found.size >= 500) found.clear()
            found[text] = words
            return words
        }
    }

    /**
     * The core puts reasons inside reasons, so the values are looked up
     * too; not one in quotes, which is a name somebody gave.
     */
    /**
     * "a is not connected; b is still connecting": every reason by itself. Null when one of
     * them is not the core's, or there is only one.
     */
    private fun list(text: String, depth: Int): String? {
        val reasons = reasons(text)
        val joined = core["{0}; {1}"] ?: return null
        val known = { reason: String ->
            core[reason] != null || patterns.any { p -> p.parts.any { part -> part.any { it.isLetter() } } && match(reason, p.parts) != null }
        }
        if (reasons.size < 2 || !reasons.all(known)) return null
        val between = joined.substringAfter("{0}").substringBefore("{1}")
        return reasons.joinToString(between) { translated(it, depth + 1) }
    }

    /** Splits at "; ", but not in brackets. */
    private fun reasons(text: String): List<String> {
        if ("; " !in text) return listOf(text)
        val all = mutableListOf<String>()
        val now = StringBuilder()
        var open = 0
        for (c in text) {
            if (c == '(') open++ else if (c == ')') open--
            if (c == ' ' && open == 0 && now.endsWith(";")) {
                all += now.dropLast(1).toString()
                now.clear()
            } else {
                now.append(c)
            }
        }
        return all + now.toString()
    }

    private fun translated(text: String, depth: Int): String {
        core[text]?.let { return it }
        if (depth >= 4) return text
        list(text, depth)?.let { return it }
        for (p in patterns) {
            val values = match(text, p.parts) ?: continue
            val words = values.mapIndexed { i, v -> if (named(p.parts[i], p.parts[i + 1])) v else translated(v, depth + 1) }
            // "{0}: {1}" fits any text with a colon. When it finds
            // nothing to translate, the text is not the core's: a name,
            // or one of the app's own that is translated already.
            if (words == values && p.parts.none { part -> part.any { it.isLetter() } }) return text
            return fill(p.text, words)
        }
        return text
    }

    companion object {
        @Volatile
        var current = Phrasebook()
            private set

        private var loaded: LocaleList? = null

        /** Reads the phrases of the language the context has now. */
        @Synchronized
        fun load(context: Context) {
            val locales = context.resources.configuration.locales
            if (locales == loaded) return
            loaded = locales
            current = runCatching {
                of(context.resources.openRawResource(R.raw.phrases).bufferedReader().use { it.readText() })
            }.getOrDefault(Phrasebook())
        }

        /** A phrases.json as i18n/phrases.py writes it. */
        fun of(json: String): Phrasebook {
            val file = JSONObject(json)
            fun map(name: String): Map<String, String> {
                val o = file.optJSONObject(name) ?: return emptyMap()
                return o.keys().asSequence().associateWith { o.getString(it) }
            }
            return Phrasebook(map("app"), map("core"))
        }

        private val slot = Regex("""\{(\d+)\}""")

        /** "Paused {0} by {1}" as ["Paused ", " by ", ""]. */
        fun parts(key: String): List<String> = key.split(slot)

        /**
         * The values that make the parts this text, or null. Each value
         * is as short as it can be, and none is empty.
         */
        fun match(text: String, parts: List<String>): List<String>? {
            val first = parts.first()
            val last = parts.last()
            if (!text.startsWith(first) || !text.endsWith(last) || text.length <= first.length + last.length) return null
            val end = text.length - last.length
            var from = first.length
            val values = mutableListOf<String>()
            for (part in parts.subList(1, parts.size - 1)) {
                val at = text.indexOf(part, from + 1)
                if (at < 0 || at + part.length >= end) return null
                values.add(text.substring(from, at))
                from = at + part.length
            }
            values.add(text.substring(from, end))
            return values
        }

        private fun named(before: String, after: String): Boolean =
            before.lastOrNull() in QUOTES && after.firstOrNull() in QUOTES

        private val QUOTES = listOf('"', '\u201c', '\u201d')

        /** Puts the values in. A translation may use them in another order, or leave one out. */
        fun fill(text: String, values: List<String>): String =
            slot.replace(text) { m -> values.getOrNull(m.groupValues[1].toInt()) ?: m.value }
    }
}
