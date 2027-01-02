package com.ariuan.snake

import java.time.Instant
import java.time.OffsetDateTime
import java.time.format.DateTimeParseException
import java.util.Base64
import org.json.JSONArray
import org.json.JSONObject

// HTTPS interception (config.MITM in snake-core): Snake answers the
// connections to listed sites itself, with certificates of an authority
// that only this device has, and opens its own connections to the sites.

/** Its settings. */
data class Interception(
    val on: Boolean = false,
    /** Only sites whose name can be hidden (ECH) are opened: an earlier setting, which can only be taken back. */
    val echOnly: Boolean = false,
    /** The site's name goes on as the app sent it, instead of hidden (ECH) where the site can do that. */
    val echAsSent: Boolean = false,
    /** Listed sites are opened also where the app hides their name (ECH). */
    val openEch: Boolean = false,
    /** Refuse the connections of apps that do not accept the certificate, instead of leaving them alone. */
    val blockRefused: Boolean = false,
    /**
     * How much of one body live traffic keeps, in bytes: 0 the start, below 0 all.
     * Sent also as 0: without the field the core keeps the one it has.
     */
    val keepBodies: Long? = null,
    /**
     * Requests are noted only while the app shows them. Sent also as false:
     * without the field the core keeps the one it has.
     */
    val onlyWatched: Boolean? = null,
    /**
     * Rules that come from elsewhere, a followed router or the web address of
     * a list, are used without the person's yes. What waits already goes on
     * waiting. Sent also as false: without the field the core keeps the one
     * it has.
     */
    val acceptIncoming: Boolean? = null,
    val rest: Map<String, String> = emptyMap(),
) {
    /** The choices for keepBodies, and one that is none of them. */
    val keptChoices: List<Pair<Long, String>>
        get() {
            val all = listOf(0L to tr("The start (64 KB)"), (1L shl 20) to "1 MB", (10L shl 20) to "10 MB", (100L shl 20) to "100 MB", (1L shl 30) to "1 GB", -1L to tr("Unlimited"))
            val now = keepBodies ?: 0
            return if (all.any { it.first == now }) all else all + (now to bytesText(now))
        }

    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        if (on) put("on", true)
        if (echOnly) put("ech_only", true)
        if (echAsSent) put("ech_as_sent", true)
        if (openEch) put("open_ech", true)
        if (blockRefused) put("block_refused", true)
        keepBodies?.let { put("keep_bodies", it) }
        onlyWatched?.let { put("only_watched", it) }
        acceptIncoming?.let { put("accept_incoming", it) }
    }

    companion object {
        private val known = setOf("on", "ech_only", "ech_as_sent", "open_ech", "block_refused", "keep_bodies", "only_watched", "accept_incoming")

        fun from(o: JSONObject) = Interception(
            on = o.optBoolean("on"),
            echOnly = o.optBoolean("ech_only"),
            echAsSent = o.optBoolean("ech_as_sent"),
            openEch = o.optBoolean("open_ech"),
            blockRefused = o.optBoolean("block_refused"),
            keepBodies = if (o.has("keep_bodies")) o.optLong("keep_bodies") else null,
            onlyWatched = if (o.has("only_watched")) o.optBoolean("only_watched") else null,
            acceptIncoming = if (o.has("accept_incoming")) o.optBoolean("accept_incoming") else null,
            rest = o.rest(known),
        )
    }
}

/** With the text of its MITM tab. Rules that wait go on waiting: only the button in the tab is a yes. */
fun Policy.withSites(text: String): Policy = copy(
    mitm = when {
        !isHiss(text) -> text.lines().map { it.trim() }.filter { it.isNotEmpty() }
        // Only the line that says the version.
        withoutHead(text).isBlank() -> emptyList()
        else -> RuleText.keptLines(text.trimEnd())
    },
)

/** With a content rule at this place of its list; null: at the end. */
fun Policy.withContent(rule: ContentRule, at: Int?): Policy =
    copy(content = if (at == null || at !in content.indices) content + rule else content.toMutableList().also { it[at] = rule })

/** Its MITM tab opens something, or its one text does. */
val Policy.hasSites: Boolean get() = opensSites(domains) || if (isHiss(mitm)) hissRules(mitm).isNotEmpty() else mitm.any { !it.startsWith("#") }

/** It names no traffic: its MITM rules count for the connections that no policy takes. */
val Policy.takesNothing: Boolean get() = !allTraffic && rules.isEmpty()

/** The same, where a rule list that it uses can have only MITM rules (config.TakesNothing). */
fun Config.takesNothing(p: Policy): Boolean =
    p.takesNothing || p.isHiss && p.copy(lists = p.lists.filter { ruleList(it)?.let { l -> l.policyCount > 0 } == true }).takesNothing

/** The interception settings, empty ones when there are none. */
val Config.intercepts: Interception get() = mitm ?: Interception()

/** The policies whose rules came from elsewhere and are not used until the person says yes in their MITM tab. */
val Config.waitingForYes: List<Policy> get() = policies.filter { it.mitmHeld && (hasMitm(it) || it.mitmAuto && redirects(it).isNotEmpty()) }

/**
 * The redirect: rules of a policy, those in its rule lists too. With a yes to
 * its MITM rules Snake shows where these lead under the old name.
 */
fun Config.redirects(p: Policy): List<String> =
    (listOf(p.domains) + p.lists.map { name -> ruleLists.firstOrNull { it.name == name }?.domains.orEmpty() })
        .flatMap { rules -> if (isHiss(rules)) hissRules(rules).filter { HISS_REDIRECT.containsMatchIn(it) } else rules.filter { REDIRECT.containsMatchIn(it) } }

private val HISS_REDIRECT = Regex("""(?<![\w.-])redirect\s*\(""")
private val REDIRECT = Regex("""redirect\s*[:\[]""", RegexOption.IGNORE_CASE)

/**
 * A site of a policy's rules that needs interception, and whether it is
 * intercepted (config.NeedSite): a redirect: rule shows another site under its
 * name, for which that one has no certificate.
 */
data class NeededSite(val title: String, val state: String) {
    val intercepted: Boolean get() = state == "listed" || state == "auto"

    /** What a newer core says shows as it is. */
    val detail: String
        get() = when (state) {
            "listed" -> tr("Intercepted: a MITM rule names it")
            "auto" -> tr("Intercepted by itself")
            "needed" -> tr("Not intercepted: the browser will warn that the page is not secure")
            "left_out" -> tr("Not intercepted: a MITM rule leaves it out")
            "address" -> tr("Not intercepted: this is an address, and Snake intercepts sites by name")
            "held" -> tr("Not intercepted until you use the rules that came from elsewhere")
            "off" -> tr("Not intercepted: HTTPS interception is off")
            else -> state.controlsShown()
        }

    companion object {
        /** Those that need something of the person first, each once. */
        fun parse(text: String): List<NeededSite> {
            val all = JSONArray(text)
            return (0 until all.length()).map { all.getJSONObject(it) }
                // Short: another device may have written them.
                .map { NeededSite(it.optString("site").ifEmpty { it.optString("rule") }.take(200).controlsShown(), it.optString("state")) }
                .distinct().sortedBy { it.intercepted }
        }
    }
}

/** With these; none are kept while they are empty. */
fun Config.intercepting(m: Interception): Config = copy(mitm = m.takeUnless { it == Interception() })

const val CONTENT_UPLOAD = "upload"
const val CONTENT_DOWNLOAD = "download"
const val CONTENT_URL = "url"
const val CONTENT_HEADERS = "headers"
const val CONTENT_BODY = "body"
const val CONTENT_RECORD = "record"
const val CONTENT_BLOCK = "block"
const val CONTENT_REPLACE = "replace"

/** A rule for what is inside intercepted connections (config.ContentRule). */
data class ContentRule(
    val name: String = "",
    val disabled: Boolean = false,
    /** Names; each covers its subdomains, "*" is every site, "!name" is left out. Each optionally with a path. */
    val sites: List<String> = emptyList(),
    /** App rules, as in a policy (empty: every app). */
    val apps: List<String> = emptyList(),
    val direction: String = CONTENT_DOWNLOAD,
    val where: String = CONTENT_BODY,
    val pattern: String = "",
    val regex: Boolean = false,
    val action: String = CONTENT_RECORD,
    val replace: String = "",
    val rest: Map<String, String> = emptyMap(),
) {
    val title: String get() = name.ifEmpty { pattern }

    /** "Block it · What the site answers · Body". */
    val detail: String get() = listOf(actionText(action), directionText(direction), whereText(where)).joinToString(" \u00b7 ")

    /** The apps as the editor shows them, one app: line each. */
    val appsText: String get() = RuleText.addingApps("", apps)

    /** The other direction; only what an app sends has an address. */
    fun towards(direction: String): ContentRule = copy(direction = direction, where = if (where in places(direction)) where else CONTENT_BODY)

    /** With the editor's texts, and without what its other choices make meaningless. */
    fun tidied(sites: String, apps: String): ContentRule = towards(direction).copy(
        name = name.trim(),
        sites = sites.lines().map { it.trim() }.filter { it.isNotEmpty() },
        apps = RuleText.parse(apps, RULES_APPS).filter { it.kind == RuleText.Kind.App }.map { it.value }.distinct(),
        replace = if (action == CONTENT_REPLACE) replace else "",
    )

    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        if (name.isNotEmpty()) put("name", name)
        if (disabled) put("disabled", true)
        if (sites.isNotEmpty()) put("sites", JSONArray(sites))
        if (apps.isNotEmpty()) put("apps", JSONArray(apps))
        put("direction", direction)
        put("where", where)
        put("pattern", pattern)
        if (regex) put("regex", true)
        put("action", action)
        if (replace.isNotEmpty()) put("replace", replace)
    }

    companion object {
        private val known = setOf("name", "disabled", "sites", "apps", "direction", "where", "pattern", "regex", "action", "replace")

        val directions = listOf(CONTENT_UPLOAD, CONTENT_DOWNLOAD)
        val actions = listOf(CONTENT_RECORD, CONTENT_BLOCK, CONTENT_REPLACE)

        fun places(direction: String): List<String> =
            if (direction == CONTENT_UPLOAD) listOf(CONTENT_URL, CONTENT_HEADERS, CONTENT_BODY) else listOf(CONTENT_HEADERS, CONTENT_BODY)

        // What a newer core may add shows as it is written.
        fun directionText(d: String): String = when (d) {
            CONTENT_UPLOAD -> tr("What the app sends")
            CONTENT_DOWNLOAD -> tr("What the site answers")
            else -> d
        }

        fun whereText(w: String): String = when (w) {
            CONTENT_URL -> tr("Address")
            CONTENT_HEADERS -> tr("Headers")
            CONTENT_BODY -> tr("Body")
            else -> w
        }

        fun actionText(a: String): String = when (a) {
            CONTENT_RECORD, "" -> tr("Record it")
            CONTENT_BLOCK -> tr("Block it")
            CONTENT_REPLACE -> tr("Replace it")
            else -> a
        }

        /** What is wrong with the apps box (null: nothing). */
        fun appsProblem(text: String): String? =
            if (RuleText.parse(text, RULES_APPS).any { it.kind == RuleText.Kind.LeftOut }) {
                tr("A content rule cannot leave an app out: list the apps it is for.")
            } else {
                null
            }

        fun from(o: JSONObject) = ContentRule(
            name = o.optString("name"),
            disabled = o.optBoolean("disabled"),
            sites = o.strings("sites"),
            apps = o.strings("apps"),
            direction = o.optString("direction"),
            where = o.optString("where"),
            pattern = o.optString("pattern"),
            regex = o.optBoolean("regex"),
            action = o.optString("action"),
            replace = o.optString("replace"),
            rest = o.rest(known),
        )
    }
}

internal fun time(s: String): Instant? = try {
    OffsetDateTime.parse(s).toInstant()
} catch (e: DateTimeParseException) {
    null
}

private fun appOf(o: JSONObject): String = (o.optJSONObject("app") ?: JSONObject()).let { a -> a.optString("id").ifEmpty { a.optString("path") } }

/** The certificate authority in words (mitm.Info). */
data class AuthorityInfo(val subject: String, val fingerprint: String, val notAfter: Instant?) {
    companion object {
        fun from(o: JSONObject) = AuthorityInfo(o.optString("subject"), o.optString("fingerprint"), time(o.optString("not_after")))
    }
}

/** The certificate authority, to be installed in Android's settings. */
class Authority(val info: AuthorityInfo, val der: ByteArray) {
    companion object {
        fun parse(text: String): Authority {
            val o = JSONObject(text)
            return Authority(AuthorityInfo.from(o.getJSONObject("info")), Base64.getDecoder().decode(o.getString("der")))
        }
    }
}

/** What the core says about interception (GET /v1/mitm). */
data class InterceptionStatus(
    val on: Boolean,
    val ca: AuthorityInfo?,
    /** Why nothing is intercepted though it is on ("": nothing is wrong). */
    val problem: String,
    val list: List<LeftAlone>,
) {
    /** An app's connections to a site that are left alone, or blocked. */
    data class LeftAlone(val app: String, val name: String, val reason: String, val blocked: Boolean)

    companion object {
        fun parse(text: String): InterceptionStatus {
            val o = JSONObject(text)
            return InterceptionStatus(
                on = o.optBoolean("on"),
                ca = o.optJSONObject("ca")?.let(AuthorityInfo::from),
                problem = o.optString("problem"),
                list = o.objects("list").map { LeftAlone(appOf(it), it.optString("name"), it.optString("reason"), it.optBoolean("blocked")) },
            )
        }
    }
}

/** One request and its answer (inspect.Event). */
data class Exchange(
    val id: Long,
    val time: Instant? = null,
    /** The app's package name, "" when not known. */
    val app: String = "",
    /** "http" for a page without HTTPS; an older core does not say. */
    val scheme: String = "",
    val host: String = "",
    val method: String = "",
    val path: String = "",
    /** 0: none yet. */
    val status: Int = 0,
    val sent: Long = 0,
    val received: Long = 0,
    val done: Boolean = false,
    /** What a content rule blocked: "upload" or "download" ("": nothing). */
    val blocked: String = "",
    val edited: Boolean = false,
    /** Snake answered it, not the site. */
    val faked: Boolean = false,
    val matches: List<Match> = emptyList(),
    val error: String = "",
    val requestHeaders: List<String> = emptyList(),
    val answerHeaders: List<String> = emptyList(),
    val requestBody: String = "",
    val answerBody: String = "",
    /** What to draw of the above; an older core does not say. */
    val parsed: ParsedExchange? = null,
    /** The connection it came on (Record.conn). */
    val conn: Long = 0,
    /** A person sent it, not the app. */
    val again: Boolean = false,
    /** It waited for a person: "waiting", "sent", "changed" or "stopped" ("": it did not). */
    val held: String = "",
    /** The same for its answer. */
    val heldAnswer: String = "",
    /** It became a WebSocket, which is done when its connection ends. */
    val webSocket: Boolean = false,
    /** Its answer comes, or came, bit by bit; an older core does not say. */
    val stream: Boolean = false,
    /** Of a WebSocket, both ways. */
    val messageCount: Int = 0,
    /** The beginnings of the newest ones, the oldest first. A list has none. */
    val messages: List<SocketMessage> = emptyList(),
    /** The whole bodies, if more than the start is kept (AppModel.saveBody). */
    val wholeRequest: Whole? = null,
    val wholeAnswer: Whole? = null,
    /** Its headers and bodies are kept. */
    val hasContent: Boolean = false,
) {
    data class Match(val rule: String, val count: Int)

    /** cut: it was longer. */
    data class Whole(val size: Long, val cut: Boolean)

    /** A name for a file with a body. It is made of what comes from outside. */
    fun fileName(sent: Boolean): String {
        val type = (if (sent) requestHeaders else answerHeaders).firstOrNull { it.startsWith("content-type:", ignoreCase = true) }.orEmpty().lowercase()
        val name = path.substringBefore('?').substringAfterLast('/').replace(Regex("[^A-Za-z0-9._-]"), "_").trimStart('.').takeLast(80).trimStart('.')
        if (!sent && '.' in name) return name
        val ends = listOf(
            "json" to "json", "html" to "html", "javascript" to "js", "css" to "css", "svg" to "svg", "xml" to "xml", "png" to "png", "jpeg" to "jpg", "gif" to "gif",
            "webp" to "webp", "mp4" to "mp4", "pdf" to "pdf", "zip" to "zip", "text/" to "txt",
        )
        return (if (sent) "request" else name.ifEmpty { "answer" }) + "." + (ends.firstOrNull { it.first in type }?.second ?: "bin")
    }

    val address: String get() = (if (scheme == "http") "http://" else "https://") + host + path

    /** Why there is less to see than one may expect. Not for one of the list, which has no contents. */
    val missing: List<String>
        get() = listOfNotNull(
            if (held == "stopped") tr("You stopped this request, so there is no answer from the site.") else if (blocked == "upload") tr("Snake blocked this request, so there is no answer from the site.") else if (heldAnswer == "stopped") tr("You stopped this answer, so the app did not get it.") else null,
            if (done && requestHeaders.isEmpty() && answerHeaders.isEmpty()) tr("Its headers and bodies were not kept. Switch live traffic on before the request is made.") else null,
        )

    /** Something was kept that looks different parsed and raw: a header, a body or a message. An address with parameters alone is not. */
    val hasRaw: Boolean
        get() = parsed != null && (
            requestHeaders.isNotEmpty() || answerHeaders.isNotEmpty() || messages.any { it.opens } ||
                listOfNotNull(parsed.requestBody, parsed.answerBody).any { it.raw.isNotEmpty() }
            )

    /** A WebSocket that goes on, maybe for hours. */
    val openSocket: Boolean get() = webSocket && !done

    /** More of its answer comes, maybe for as long. */
    val streaming: Boolean get() = stream && !done
    val staysOpen: Boolean get() = openSocket || streaming

    /** "200 · Streaming" */
    val progress: String get() = if (streaming && !isWaiting) outcome + " \u00b7 " + tr("Streaming") else outcome
    val failed: Boolean get() = blocked.isNotEmpty() || error.isNotEmpty()

    /** It waits for the person. */
    val isWaiting: Boolean get() = (held == "waiting" || heldAnswer == "waiting") && !done

    /** What waits is its answer. */
    val answerWaits: Boolean get() = heldAnswer == "waiting" && !done

    /** How it went: "200", "Blocked", "Failed". */
    val outcome: String
        get() = when {
            isWaiting -> tr("Paused")
            held == "stopped" || heldAnswer == "stopped" -> tr("Stopped")
            blocked.isNotEmpty() -> tr("Blocked")
            error.isNotEmpty() -> tr("Failed")
            openSocket -> tr("Connected")
            status != 0 -> status.toString()
            done -> tr("No answer")
            else -> tr("Waiting\u2026")
        }

    /** "Chrome · 12 KB · changed by a rule"; app: its name. */
    fun detail(app: String): String = listOfNotNull(
        outcome,
        app.ifEmpty { null },
        if (!webSocket) null else if (messageCount == 1) tr("1 message") else tr("{0} messages", messageCount),
        if (!stream || isWaiting || held == "stopped" || heldAnswer == "stopped") null else if (done) tr("Streamed") else tr("Streaming"),
        if (done || !webSocket && received > 0) bytesText(received) else null,
        if (again) tr("sent by you") else null,
        if (held == "changed" || heldAnswer == "changed") tr("changed by you") else if (edited) tr("changed by a rule") else null,
        if (faked) tr("a fake response") else null,
    ).joinToString(" \u00b7 ")

    companion object {
        fun parse(text: String): Exchange = from(JSONObject(text))

        fun from(o: JSONObject) = Exchange(
            id = o.optLong("id"),
            time = time(o.optString("time")),
            app = appOf(o),
            scheme = o.optString("scheme"),
            host = o.optString("host"),
            method = o.optString("method"),
            path = o.optString("path"),
            status = o.optInt("status"),
            sent = o.optLong("sent"),
            received = o.optLong("received"),
            done = o.optBoolean("done"),
            blocked = o.optString("blocked"),
            edited = o.optBoolean("edited"),
            faked = o.optBoolean("faked"),
            matches = o.objects("matches").map { Match(it.optString("rule"), it.optInt("count")) },
            error = o.optString("error"),
            requestHeaders = o.strings("req_headers"),
            answerHeaders = o.strings("resp_headers"),
            requestBody = o.optString("req_body"),
            answerBody = o.optString("resp_body"),
            parsed = o.optJSONObject("parsed")?.let(ParsedExchange::from),
            conn = o.optLong("conn"),
            again = o.optBoolean("again"),
            held = o.optString("held"),
            heldAnswer = o.optString("held_answer"),
            webSocket = o.optBoolean("websocket"),
            stream = o.optBoolean("stream"),
            messageCount = o.optInt("msgs_sent") + o.optInt("msgs_received"),
            messages = o.objects("messages").map(SocketMessage::from),
            wholeRequest = whole(o, "req_whole"),
            wholeAnswer = whole(o, "resp_whole"),
            hasContent = o.optBoolean("has_content"),
        )

        private fun whole(o: JSONObject, name: String) = o.optJSONObject(name)?.let { Whole(it.optLong("size"), it.optBoolean("cut")) }
    }
}

/** A message of a WebSocket (inspect.Message), of which a list has the start. n counts them. */
data class SocketMessage(
    val n: Long,
    val time: Instant? = null,
    /** By the app; otherwise by the site. */
    val sent: Boolean = false,
    /** "text", "binary" or "close", the goodbye of a side. */
    val kind: String = "",
    val size: Long = 0,
    val text: String = "",
    val code: Int = 0,
    val blocked: Boolean = false,
    val edited: Boolean = false,
) {
    /** There is more to see than its line. */
    val opens: Boolean get() = kind != "close" && size > 0

    /** What a list shows of it. */
    val line: String
        get() {
            val shown = text.controlsShown()
            return when (kind) {
                "close" -> listOf(tr("Closed the connection"), if (code == 0) "" else code.toString(), shown).filter { it.isNotEmpty() }.joinToString(" \u00b7 ")
                "binary" -> tr("Binary data")
                else -> if (size == 0L) tr("Empty message") else shown
            }
        }

    /** "2 KB · Blocked". */
    val detail: String
        get() = listOfNotNull(
            bytesText(size),
            if (blocked) tr("Blocked") else null,
            if (edited) tr("changed by a rule") else null,
        ).joinToString(" \u00b7 ")

    companion object {
        fun from(o: JSONObject) = SocketMessage(
            n = o.optLong("n"),
            time = time(o.optString("time")),
            sent = o.optBoolean("sent"),
            kind = o.optString("kind"),
            size = o.optLong("size"),
            text = o.optString("text"),
            code = o.optInt("code"),
            blocked = o.optBoolean("blocked"),
            edited = o.optBoolean("edited"),
        )

        /** The answer about one message: what to draw of all that is kept of it. */
        fun whole(text: String): ParsedExchange.Body? = JSONObject(text).optJSONObject("parsed")?.let(ParsedExchange.Body::from)
    }
}

/** What the Activity list shows: a connection or lookup, or a request in a connection that Snake opened. */
sealed interface ActivityItem {
    val key: String

    data class Connection(override val key: String, val record: Record) : ActivityItem

    data class Request(val exchange: Exchange) : ActivityItem {
        override val key get() = "request|${exchange.id}"
    }

    companion object {
        /** One list, newest first. rows are the newest first already, requests the oldest first. */
        fun list(rows: List<Connection>, requests: List<Exchange>): List<ActivityItem> {
            if (requests.isEmpty()) return rows
            val out = ArrayList<ActivityItem>(rows.size + requests.size)
            var next = requests.lastIndex
            for (row in rows) {
                val at = time(row.record.time)
                while (next >= 0 && at != null && requests[next].time?.isBefore(at) != true) out += Request(requests[next--])
                out += row
            }
            while (next >= 0) out += Request(requests[next--])
            return out
        }
    }
}

/** What goes through intercepted connections (GET /v1/mitm/live), the oldest first. */
data class LiveTraffic(
    val events: List<Exchange> = emptyList(),
    val seq: Long = 0,
    val content: Boolean = false,
    /** The sites of which something waits for the person. */
    val hold: List<String> = emptyList(),
    /** What of them: REQUESTS, ANSWERS or BOTH. */
    val holdWhat: String = REQUESTS,
) {
    /** With the answer to "what is new after this", unless another came meanwhile. */
    fun adding(new: LiveTraffic, after: Long): LiveTraffic {
        if (after != seq || new.events.isEmpty() && new.seq == seq && new.content == content && new.hold == hold && new.holdWhat == holdWhat) return this
        // A core that started again counts from the beginning.
        val byId = LinkedHashMap<Long, Exchange>()
        if (new.seq >= after) events.forEach { byId[it.id] = it }
        new.events.forEach { byId[it.id] = it }
        val all = if (byId.size > MOST) newest(byId.values.sortedBy { it.id }) else byId.values.toList()
        return LiveTraffic(all, new.seq, hold = new.hold, holdWhat = new.holdWhat).switched(new.content)
    }

    /**
     * As the core does: a WebSocket or a stream that goes on stays, but not
     * more than half of the list is for those.
     */
    private fun newest(all: List<Exchange>): List<Exchange> {
        val open = all.filter { it.staysOpen }.takeLast(MOST / 2)
        val stay = (open + all.filter { !it.staysOpen }.takeLast(MOST - open.size)).mapTo(HashSet()) { it.id }
        return all.filter { it.id in stay }
    }

    /** Without the switch the requests stay, without their contents. */
    fun switched(on: Boolean): LiveTraffic = copy(content = on, hold = if (on) hold else emptyList(), holdWhat = if (on) holdWhat else REQUESTS)

    val waiting: Int get() = events.count { it.isWaiting }

    /** What waits, or what would, in words. */
    val waitingText: String
        get() {
            val answers = events.count { it.answerWaits }
            val requests = waiting - answers
            val sites = if (hold == listOf("*")) tr("all sites") else hold.joinToString(", ")
            return when {
                requests + answers == 0 -> when (holdWhat) {
                    ANSWERS -> tr("Answers of {0} are paused.", sites)
                    BOTH -> tr("Requests to {0} and their answers are paused.", sites)
                    else -> tr("Requests to {0} are paused.", sites)
                }
                answers == 0 -> if (requests == 1) tr("1 request waits for you.") else tr("{0} requests wait for you.", requests)
                requests == 0 -> if (answers == 1) tr("1 answer waits for you.") else tr("{0} answers wait for you.", answers)
                else -> tr("{0} requests and answers wait for you.", requests + answers)
            }
        }

    companion object {
        /** The most the core keeps too. */
        const val MOST = 200

        /** holdWhat. */
        const val REQUESTS = ""
        const val ANSWERS = "answers"
        const val BOTH = "both"

        fun parse(text: String): LiveTraffic {
            val o = JSONObject(text)
            return LiveTraffic(o.objects("events").map(Exchange::from), o.optLong("seq"), o.optBoolean("content"), o.strings("hold"), o.optString("hold_what"))
        }

        /** The person's text as sites: "example.com, *.example.org". */
        fun sites(text: String): List<String> = text.split(',', ';', ' ', '\t', '\n').filter { it.isNotEmpty() }
    }
}

/** What a body is that the core made a text of, so that it can be edited: "protobuf". Of one that is not known, nothing is said. */
private fun formatNote(format: String): String? =
    if (format == "protobuf") tr("This is Protobuf, written with the numbers of its fields. Snake turns it back into bytes.") else null

/** The answer of a site as the person edits it (inspect.Reply). */
data class AnswerDraft(
    val status: Int = 200,
    val headers: List<String> = emptyList(),
    val body: String = "",
    val bodyState: String = "",
    /** As RequestDraft's. */
    val bodyFormat: String = "",
) {
    /** The body goes as it is. */
    val isBodyFixed: Boolean get() = bodyState == "fixed"

    val bodyNote: String?
        get() = if (isBodyFixed) tr("The body goes as it is. It cannot be changed because it is long, still on its way or not plain text. Such an answer waits for 2 minutes at most.") else formatNote(bodyFormat)

    fun toJson(): JSONObject = JSONObject().put("status", status).put("headers", JSONArray(headers)).put("body", body).put("body_state", bodyState)
        .apply { if (bodyFormat.isNotEmpty()) put("body_format", bodyFormat) }

    companion object {
        fun parse(text: String): AnswerDraft {
            val o = JSONObject(text)
            return AnswerDraft(o.optInt("status"), o.strings("headers"), o.optString("body"), o.optString("body_state"), o.optString("body_format"))
        }
    }
}

/** A request as the person edits it (inspect.Draft). */
data class RequestDraft(
    val method: String = "",
    val url: String = "",
    val headers: List<String> = emptyList(),
    val body: String = "",
    /** What body is, unless it is all of it: "cut", "missing", "other" or "fixed". */
    val bodyState: String = "",
    /** The request it was made from. */
    val from: Long = 0,
    /** "protobuf": body is a text that stands for the bytes. It goes back as it came. */
    val bodyFormat: String = "",
) {
    /** The body goes as it is. */
    val isBodyFixed: Boolean get() = bodyState == "fixed"

    val bodyNote: String?
        get() = when (bodyState) {
            "" -> formatNote(bodyFormat)
            "cut" -> tr("Only the start of the body was kept. What you send is what is written here.")
            "missing" -> tr("The body is not text, or was not kept. What you send is what is written here.")
            "other" -> tr("The body is not plain text, so some of it may not be as it was.")
            else -> tr("The body goes as it is. It cannot be changed because it is long, compressed or not plain text.")
        }

    /** The editor's text, a header a line. */
    val headerText: String get() = headers.joinToString("\n")

    fun withHeaders(text: String): RequestDraft = copy(headers = text.lines().filter { it.isNotEmpty() })

    fun toJson(): JSONObject = JSONObject().put("method", method).put("url", url).put("headers", JSONArray(headers)).put("body", body).put("body_state", bodyState).put("from", from)
        .apply { if (bodyFormat.isNotEmpty()) put("body_format", bodyFormat) }

    companion object {
        fun parse(text: String): RequestDraft {
            val o = JSONObject(text)
            return RequestDraft(o.optString("method"), o.optString("url"), o.strings("headers"), o.optString("body"), o.optString("body_state"), o.optLong("from"), o.optString("body_format"))
        }
    }
}
