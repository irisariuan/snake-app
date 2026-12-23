package com.ariuan.snake

import org.json.JSONObject

/** The demo's /v1/lists: reads .rules files and simple AdBlock lines. */
object DemoLists {
    /** For rule_lists in a sample configuration. */
    const val SAMPLES = """[
        {"name":"Trackers","source":"https://lists.example.org/trackers.rules","domains":["# Made by example.org","ads.example.com","*.track.example.net"],"cidrs":["203.0.113.0/24"]},
        {"name":"Video sites","domains":["video.example","**.stream.example"],"asns":[64496]}]"""

    /** what: "read" or "text". */
    fun answer(what: String, body: String): ApiResult {
        if (what == "text") {
            val list = RuleList.from(JSONObject(body))
            return ApiResult(200, JSONObject().put("text", "# snake rules v1\n@name ${list.name}\n\n${list.text}\n").toString())
        }
        val lines = JSONObject(body).getString("text").lines().map { it.trim() }
        val rules = lines.filter { !it.startsWith("@") }.joinToString("\n") { if (it.startsWith("||") && it.endsWith("^")) it.substring(2, it.length - 1) else it }
        val list = RuleList(name = lines.firstOrNull { it.startsWith("@name ") }?.removePrefix("@name ") ?: "")
        list.problemIn(rules)?.let { return ApiResult(400, JSONObject().put("error", it).toString()) }
        return ApiResult(200, JSONObject().put("list", list.withText(rules).toJson()).toString())
    }
}
