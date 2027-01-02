package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject

/**
 * A small stand-in for what the core does with rules in version 2, enough for
 * the demo and its pictures. It knows the words, not what they mean: the real
 * one is snake-hiss.
 */
object DemoHiss {
    /** Of the sample policy "Trackers". */
    const val SAMPLE = """["@rules 2","# Blocked for every app","ads.example.org","telemetry.example.org","# A shop needs these pictures","const shop = app(id: 'com.example.shop')","if ${'$'}shop {","  !images.ads.example.org","}","stats.example.net -> drop(reply: pretend)"]"""

    private val words = Regex("""(#.*)|('[^']*'?|"(?:[^"\\]|\\.)*"?)|(@\w+)|(\$\w+)|(->|[!={},()/])|((?:AS)?\d[\w./]*(?=[\s,)]|$)|AS\d+)|([a-z_]+(?=\())|(\w+(?=:))|([\w*.-]+)""")
    private val keywords = setOf("const", "var", "fn", "if", "else", "and", "or", "not", "on")
    private val actions = setOf("drop", "route", "redirect", "set", "record", "replace", "remove", "append", "set_header", "fake", "rewrite", "slow", "run")
    private val triggers = setOf("connect", "lookup", "join", "leave")

    private fun kindOf(m: MatchResult): String {
        val g = m.groups
        return when {
            g[1] != null -> "comment"
            g[2] != null -> "text"
            g[3] != null -> "keyword"
            g[4] != null -> "variable"
            g[5] != null -> if (m.value == "!") "negate" else "operator"
            g[6] != null -> "number"
            m.value in actions -> "action"
            m.value in keywords -> "keyword"
            g[7] != null -> "fact"
            g[8] != null -> "argument"
            m.value in triggers -> "trigger"
            '.' in m.value || m.value.startsWith("*") -> "domain"
            else -> "name"
        }
    }

    /** /v1/rules/check: colours, and a bracket that is not closed. */
    fun check(text: String): String {
        val lines = JSONArray()
        var open = 0
        val rows = text.split("\n")
        rows.forEachIndexed { i, line ->
            val parts = JSONArray()
            var kind = "blank"
            for (m in words.findAll(line)) {
                val k = kindOf(m)
                if (k != "comment") kind = "rule" else if (kind == "blank") kind = "comment"
                if (m.value == "{") open++
                if (m.value == "}") open--
                parts.put(JSONObject().put("start", m.range.first).put("len", m.value.length).put("kind", k))
            }
            lines.put(JSONObject().put("line", i + 1).put("kind", kind).put("parts", parts))
        }
        if (open > 0) lines.getJSONObject(rows.size - 1).put("error", "a { is not closed with }")
        return JSONObject().put("lines", lines).put("errors", if (open > 0) 1 else 0).put("warnings", 0)
            .put("mitm", mitmPart(rows).count { l -> l.isNotBlank() && !l.trim().startsWith("#") && !names.containsMatchIn(l.trim()) }).toString()
    }

    /** What is no rule that opens a site: a name, a condition, an end. */
    private val names = Regex("""^(@|\}|((global|local)\s+)?(const|var|fn|use|if|sequence)\s)""")

    /** /v1/rules/upgrade: both texts as one, without a look at the order of the lines. */
    fun upgrade(body: String): String {
        val q = JSONObject(body)
        fun rules(name: String) = withoutHead(q.optString(name)).trim('\n')
        val policy = rules("text")
        val tab = rules("tab")
        val block = if (tab.isEmpty()) "" else tab.lines().joinToString("\n", "\n@place mitm {\n", "\n}\n") { if (it.isEmpty()) it else "  $it" }
        return JSONObject().put("text", "$ONE_TEXT_HEAD\n" + (if (policy.isEmpty()) "" else "$policy\n") + block).put("notes", JSONArray()).put("lost", 0).toString()
    }

    /** /v1/rules/format: the indent, and the blanks around "->". */
    fun format(body: String): String {
        var depth = 0
        val out = JSONObject(body).getString("text").trimEnd().lines().joinToString("\n") { raw ->
            val line = raw.trim().let { if (it.startsWith("#")) it else it.replace(Regex("""\s*->\s*"""), " -> ") }
            if (line.startsWith("}")) depth = maxOf(0, depth - 1)
            val made = if (line.isEmpty()) "" else "  ".repeat(depth) + line
            if (line.endsWith("{")) depth++
            made
        }
        return JSONObject().put("text", "$out\n").toString()
    }

    /** /v1/rules/convert: the usual rules. What it does not know is lost. */
    fun convert(body: String): String {
        val q = JSONObject(body)
        val notes = JSONArray()
        var lost = 0
        val out = q.optString("text").trimEnd().lines().map { raw ->
            val line = raw.trim()
            val redirect = Regex("^redirect:([^;]+);to:([^;]+)$").find(line)
            val fake = Regex("^fake(?:\\[status=(\\d+)])?:([^;]+)(?:;body:\"?(.*?)\"?)?$").find(line)
            val replace = Regex("^replace:([^;]+);text:([^;]+);to:([^;]+)$").find(line)
            when {
                fake != null -> "${fake.groupValues[2]} -> fake('${fake.groupValues[3]}'${fake.groupValues[1].let { if (it.isEmpty()) "" else ", status: $it" }})"
                replace != null -> "${replace.groupValues[1]} -> replace('${replace.groupValues[2]}', '${replace.groupValues[3]}')"
                redirect != null -> "${redirect.groupValues[1]} -> redirect(${redirect.groupValues[2]})"
                line.startsWith("drop:") -> "${line.removePrefix("drop:")} -> drop"
                line.startsWith("record:") -> "${line.removePrefix("record:")} -> record"
                line.startsWith("asn:") -> "AS${line.removePrefix("asn:")}"
                line.startsWith("cidr:") -> line.removePrefix("cidr:")
                line.isEmpty() || line.startsWith("#") || line == "*" || '.' in line && ':' !in line -> line
                else -> {
                    lost++
                    notes.put(JSONObject().put("rule", line).put("text", "this has no form in version 2").put("lost", true))
                    "# not converted: $line"
                }
            }
        }
        return JSONObject().put("apps", q.optJSONArray("apps") ?: JSONArray()).put("text", (listOf(HISS_HEAD) + out).joinToString("\n") + "\n")
            .put("notes", notes).put("lost", lost).toString()
    }
}
