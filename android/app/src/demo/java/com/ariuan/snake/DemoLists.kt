package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject

/** The demo's /v1/lists: reads .rules files and simple AdBlock lines. */
object DemoLists {
    /** For rule_lists in a sample configuration. */
    const val SAMPLES = """[
        {"name":"Trackers","source":"https://lists.example.org/trackers.rules","domains":["# Made by example.org","ads.example.com","*.track.example.net"],"cidrs":["203.0.113.0/24"]},
        {"name":"Video sites","domains":["video.example","**.stream.example"],"asns":[64496]},
        {"name":"Shop Without Ads","domains":["@rules 2.1","shop.example","","@place mitm {","  shop.example/ads -> drop","  shop.example -> remove('Sponsored')","}"]}]"""

    /** For mitm_lists. */
    const val MITM = """[
        {"name":"No Ads in Pages","source":"https://lists.example.org/pages.txt","lines":["# Made by example.org","drop:news.example/ads","remove:video.example;text:promoted","!bank.example.com"],
         "waiting":{"lines":["# Made by example.org","drop:news.example/ads","drop:shop.example/track","!bank.example.com"],"mark":"sample"}},
        {"name":"Test Servers","lines":["test.example","header:test.example;set:\"X-Test: 1\""]}]"""

    /** /v1/mitm/lists/read. */
    fun mitm(body: JSONObject): JSONObject {
        val lines = body.getString("text").lines().map { it.trim() }.filter { it.isNotEmpty() }
        return JSONObject().put("list", MitmList(name = "", lines = lines).toJson()).put("mark", lines.hashCode().toString()).put("left_out", JSONArray()).put("left_out_count", 0)
    }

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
        return ApiResult(200, list.withText(rules).let { JSONObject().put("list", it.toJson()).put("mitm", it.count - it.policyCount) }.toString())
    }
}
