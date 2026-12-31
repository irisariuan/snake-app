package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject

/**
 * A small stand-in for snake-core's rule checker (POST /v1/rules/check),
 * enough for the demo's pictures: colours, an error for a site with a
 * space, and rule words at the cursor. The real one is the core's.
 */
object DemoRules {
    private val appKinds = listOf(
        "id:" to "the app's package name",
        "folder:" to "every app installed in a folder",
        "exact:" to "that file only",
        "where:" to "a pattern over the whole path",
    )
    private val lineWords = listOf(
        "app:" to "an app this policy covers",
        "!app:" to "an app this policy leaves out",
        "asn:" to "a network by its number, such as asn:13335",
        "cidr:" to "an address range, such as cidr:203.0.113.0/24",
    )
    private val commands = listOf(
        "drop:" to "block every request to a site, or what contains a text",
        "record:" to "mark a site's requests in the live traffic",
        "replace:" to "put another text in place of one",
        "remove:" to "take a text out",
        "append:" to "add a text at the end of what a site sends",
        "header:" to "set, add or delete a header",
        "slow:" to "delay a site or slow it down",
        "fake:" to "answer a site's requests yourself",
        "rewrite:" to "ask the site for another path, or another site",
    )
    private val command = Regex("^(drop|record|replace|remove|append|header|slow|fake|rewrite)(\\[[^\\]]*])?:", RegexOption.IGNORE_CASE)

    fun check(body: String): String {
        val q = JSONObject(body)
        val text = q.optString("text")
        if (isHiss(text)) return DemoHiss.check(text)
        val cursor = if (q.isNull("cursor")) -1 else q.optInt("cursor", -1)
        val intercept = q.optString("mode") == RULES_INTERCEPT
        val lines = JSONArray()
        var errors = 0
        text.split("\n").forEachIndexed { i, raw ->
            val parts = JSONArray()
            fun part(s: Int, len: Int, kind: String) {
                if (len > 0) parts.put(JSONObject().put("start", s).put("len", len).put("kind", kind))
            }
            val lead = raw.length - raw.trimStart().length
            val t = raw.trim()
            val lo = t.lowercase()
            val o = JSONObject().put("line", i + 1)
            when {
                t.isEmpty() -> o.put("kind", "blank")
                t.startsWith("#") -> { o.put("kind", "comment"); part(lead, t.length, "comment") }
                !intercept && (lo.startsWith("!app:") || lo.startsWith("app:")) -> {
                    val neg = if (t.startsWith("!")) 1 else 0
                    o.put("kind", if (neg == 1) "leftout" else "app")
                    part(lead, neg, "negate")
                    part(lead + neg, 4, "keyword")
                    val rest = t.substring(neg + 4)
                    val k = appKinds.firstOrNull { rest.lowercase().startsWith(it.first) }?.first
                    if (k != null) {
                        part(lead + neg + 4, k.length, "keyword")
                        part(lead + neg + 4 + k.length, rest.length - k.length, if (k == "id:") "name" else "path")
                    } else {
                        part(lead + neg + 4, rest.length, "name")
                    }
                }
                !intercept && (lo.startsWith("asn:") || lo.startsWith("cidr:")) -> {
                    val k = t.substringBefore(':').length + 1
                    o.put("kind", if (lo.startsWith("asn:")) "asn" else "address")
                    part(lead, k, "keyword")
                    part(lead + k, t.length - k, "number")
                }
                else -> {
                    o.put("kind", "site")
                    val rule = t.substringBefore(" #").trimEnd()
                    var at = command.find(rule)?.takeIf { intercept }?.value?.length ?: 0
                    if (at > 0) part(lead, at, "keyword")
                    if (rule.startsWith("**.")) { part(lead, 3, "wildcard"); at = 3 }
                    if (rule.startsWith("=")) { part(lead, 1, "operator"); at = 1 }
                    part(lead + at, rule.length - at, "domain")
                    if (rule.length < t.length) part(lead + rule.length, t.length - rule.length, "comment")
                    if (rule.contains(' ') && !(intercept && rule.contains(';'))) {
                        errors++
                        o.put("error", "invalid domain \"$rule\"")
                        o.put("mark", JSONObject().put("start", lead).put("len", rule.length).put("kind", ""))
                    }
                }
            }
            lines.put(o.put("parts", parts))
        }
        val out = JSONObject().put("lines", lines).put("errors", errors).put("warnings", 0)
        if (cursor in 0..text.length) {
            val lineStart = text.lastIndexOf('\n', cursor - 1) + 1
            val before = text.substring(lineStart, cursor)
            val trimmed = before.trimStart()
            val start = cursor - trimmed.length
            val after = trimmed.lowercase().removePrefix("!")
            val items = JSONArray()
            if (!intercept && after.startsWith("app:")) {
                val typed = after.removePrefix("app:")
                appKinds.filter { it.first.startsWith(typed) && typed != it.first }.forEach {
                    items.put(JSONObject().put("text", it.first).put("detail", it.second).put("kind", "keyword"))
                }
                if (items.length() > 0) {
                    return out.put("completion", JSONObject().put("start", cursor - typed.length).put("end", cursor).put("items", items)).toString()
                }
            } else if (trimmed.isNotEmpty() && !trimmed.contains(':')) {
                (if (intercept) commands else lineWords).filter { it.first.startsWith(trimmed.lowercase()) && it.first != trimmed }.forEach {
                    items.put(JSONObject().put("text", it.first).put("detail", it.second).put("kind", "keyword"))
                }
                if (items.length() > 0) {
                    out.put("completion", JSONObject().put("start", start).put("end", cursor).put("items", items))
                }
            }
        }
        return out.toString()
    }
}
