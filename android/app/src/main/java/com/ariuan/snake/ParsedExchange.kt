package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject
import java.util.Base64

/**
 * What to draw of a request and its answer (snake-core shared/parsed). The
 * core has written out what does not show.
 */
class ParsedExchange(
    val query: List<Field>,
    val requestHeaders: List<Field>,
    val answerHeaders: List<Field>,
    val requestBody: Body?,
    val answerBody: Body?,
    /** What rules, extensions or the person changed of it. */
    val changes: List<MessageChange> = emptyList(),
) {
    /** parts: what a header's value consists of (cookies), if it is a list. */
    class Field(val name: String, val value: String, val parts: List<Field>) {
        companion object {
            fun from(o: JSONObject): Field = Field(o.optString("name"), o.optString("value"), o.objects("parts").map(::from))
        }
    }

    /** kind: how to colour it; words of a newer core stay uncoloured. */
    class Run(val kind: String, val text: String)

    class Body(
        /** [TEXT], [FORM], [IMAGE] or [LEFT_OUT]. */
        val kind: String,
        val format: String,
        val blocks: List<List<Run>>,
        val fields: List<Field>,
        val data: ByteArray,
        val raw: List<String>,
        val cut: Boolean,
    ) {
        companion object {
            fun from(o: JSONObject): Body {
                val blocks = o.optJSONArray("blocks") ?: JSONArray()
                return Body(
                    kind = o.optString("kind"),
                    format = o.optString("format"),
                    blocks = (0 until blocks.length()).map { i ->
                        val block = blocks.getJSONArray(i)
                        (0 until block.length()).map { n -> block.getJSONObject(n).let { Run(it.optString("kind"), it.optString("text")) } }
                    },
                    fields = o.objects("fields").map(Field::from),
                    data = Base64.getDecoder().decode(o.optString("data")),
                    raw = o.strings("raw"),
                    cut = o.optBoolean("cut"),
                )
            }
        }
    }

    companion object {
        const val TEXT = "text"
        const val FORM = "form"
        const val IMAGE = "image"
        const val LEFT_OUT = "left_out"

        fun from(o: JSONObject) = ParsedExchange(
            query = o.objects("query").map(Field::from),
            requestHeaders = o.objects("req_headers").map(Field::from),
            answerHeaders = o.objects("resp_headers").map(Field::from),
            requestBody = o.optJSONObject("req_body")?.let(Body::from),
            answerBody = o.optJSONObject("resp_body")?.let(Body::from),
            changes = o.objects("changes").map(MessageChange::from),
        )
    }
}
