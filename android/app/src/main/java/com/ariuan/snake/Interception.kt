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
    /** Names; each covers its subdomains, "*" is every site, "!name" is left alone whatever else is listed. */
    val domains: List<String> = emptyList(),
    /**
     * The whole list when it needs more than names: rules, as in a policy,
     * and what is done with a site's traffic (shared/sitelist in the core).
     * null: the core has none, or does not know the field.
     */
    val siteRules: List<String>? = null,
    /** Only sites whose name can be hidden (ECH) are opened: an earlier setting, which can only be taken back. */
    val echOnly: Boolean = false,
    /** The site's name goes on as the app sent it, instead of hidden (ECH) where the site can do that. */
    val echAsSent: Boolean = false,
    /** Refuse the connections of apps that do not accept the certificate, instead of leaving them alone. */
    val blockRefused: Boolean = false,
    val rules: List<ContentRule> = emptyList(),
    val rest: Map<String, String> = emptyMap(),
) {
    /**
     * The list for all connections, from before each policy had its own
     * (Policy.mitm). It counts until it is moved there.
     */
    val list: List<String> get() = domains + siteRules.orEmpty()

    /** "3 sites", "4 rules", "Every site". */
    val sitesText: String
        get() {
            val lines = list.filter { !it.startsWith("#") }
            if ("*" in lines || "**" in lines) return tr("Every site")
            if (!siteRules.isNullOrEmpty()) return if (lines.size == 1) tr("1 rule") else tr("{0} rules", lines.size)
            val n = lines.count { !it.startsWith("!") }
            return if (n == 1) tr("1 site") else tr("{0} sites", n)
        }

    /** With a rule in the place of old, wherever that is now; at the end when there is no old one or it is gone. */
    fun withRule(rule: ContentRule, old: ContentRule?): Interception {
        val i = if (old == null) -1 else rules.indexOf(old)
        return copy(rules = if (i < 0) rules + rule else rules.toMutableList().also { it[i] = rule })
    }

    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        if (on) put("on", true)
        if (domains.isNotEmpty()) put("domains", JSONArray(domains))
        siteRules?.let { put("site_rules", JSONArray(it)) }
        if (echOnly) put("ech_only", true)
        if (echAsSent) put("ech_as_sent", true)
        if (blockRefused) put("block_refused", true)
        if (rules.isNotEmpty()) put("rules", JSONArray().also { a -> rules.forEach { a.put(it.toJson()) } })
    }

    companion object {
        private val known = setOf("on", "domains", "site_rules", "ech_only", "ech_as_sent", "block_refused", "rules")

        fun from(o: JSONObject) = Interception(
            on = o.optBoolean("on"),
            domains = o.strings("domains"),
            siteRules = if (o.has("site_rules") && !o.isNull("site_rules")) o.strings("site_rules") else null,
            echOnly = o.optBoolean("ech_only"),
            echAsSent = o.optBoolean("ech_as_sent"),
            blockRefused = o.optBoolean("block_refused"),
            rules = o.objects("rules").map(ContentRule::from),
            rest = o.rest(known),
        )
    }
}

/** With the text of its MITM tab. Rules that wait go on waiting: only the button in the tab is a yes. */
fun Policy.withSites(text: String): Policy = copy(mitm = text.lines().map { it.trim() }.filter { it.isNotEmpty() })

/** The MITM tab says something. */
val Policy.hasSites: Boolean get() = mitm.any { !it.startsWith("#") }

/** It names no traffic: its MITM rules count for the connections that no policy takes. */
val Policy.takesNothing: Boolean get() = !allTraffic && rules.isEmpty()

/** Where the list for all connections went (POST /v1/mitm/move). */
data class MovedSites(
    val policies: List<String> = emptyList(),
    /** A new policy for the connections that no other one takes. */
    val added: String = "",
    /** Those of policies whose rules wait (Policy.mitmHeld). */
    val waiting: List<String> = emptyList(),
) {
    val text: String
        get() = listOfNotNull(
            if (policies.isEmpty()) null else tr("The rules are now in the MITM tab of: {0}.", policies.joinToString()),
            if (added.isEmpty()) null else tr("\u201c{0}\u201d is new at the end of the policies. It is for connections that no other policy takes, and does not change where anything goes.", added),
            if (waiting.isEmpty()) null else tr("These wait for your yes in that tab: {0}.", waiting.joinToString()),
        ).joinToString(" ").ifEmpty { tr("There was nothing to move.") }

    companion object {
        fun parse(json: String): MovedSites = JSONObject(json).let { MovedSites(it.strings("policies"), it.optString("added"), it.strings("waiting")) }
    }
}

/** The interception settings, empty ones when there are none. */
val Config.intercepts: Interception get() = mitm ?: Interception()

/**
 * The redirect: rules of a policy, those in its rule lists too. With a yes to
 * its MITM rules Snake shows where these lead under the old name.
 */
fun Config.redirects(p: Policy): List<String> =
    (p.domains + p.lists.flatMap { name -> ruleLists.firstOrNull { it.name == name }?.domains.orEmpty() })
        .filter { REDIRECT.containsMatchIn(it) }

private val REDIRECT = Regex("""redirect\s*[:\[]""", RegexOption.IGNORE_CASE)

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
    /** As in Interception.domains, each optionally with a path. */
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
) {
    data class Match(val rule: String, val count: Int)

    val address: String get() = "https://$host$path"

    /** Why there is less to see than one may expect. Not for one of the list, which has no contents. */
    val missing: List<String>
        get() = listOfNotNull(
            if (held == "stopped") tr("You stopped this request, so there is no answer from the site.") else if (blocked == "upload") tr("Snake blocked this request, so there is no answer from the site.") else null,
            if (done && requestHeaders.isEmpty() && answerHeaders.isEmpty()) tr("Its headers and bodies were not kept. Switch live traffic on before the request is made.") else null,
        )
    val failed: Boolean get() = blocked.isNotEmpty() || error.isNotEmpty()

    /** It waits for the person. */
    val isWaiting: Boolean get() = held == "waiting" && !done

    /** How it went: "200", "Blocked", "Failed". */
    val outcome: String
        get() = when {
            isWaiting -> tr("Paused")
            held == "stopped" -> tr("Stopped")
            blocked.isNotEmpty() -> tr("Blocked")
            error.isNotEmpty() -> tr("Failed")
            status != 0 -> status.toString()
            done -> tr("No answer")
            else -> tr("Waiting\u2026")
        }

    /** "Chrome · 12 KB · changed by a rule"; app: its name. */
    fun detail(app: String): String = listOfNotNull(
        outcome,
        app.ifEmpty { null },
        if (done) bytesText(received) else null,
        if (again) tr("sent by you") else null,
        if (held == "changed") tr("changed by you") else if (edited) tr("changed by a rule") else null,
        if (faked) tr("a fake response") else null,
    ).joinToString(" \u00b7 ")

    companion object {
        fun parse(text: String): Exchange = from(JSONObject(text))

        fun from(o: JSONObject) = Exchange(
            id = o.optLong("id"),
            time = time(o.optString("time")),
            app = appOf(o),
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
        )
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
    /** The sites whose requests wait for the person. */
    val hold: List<String> = emptyList(),
) {
    /** With the answer to "what is new after this", unless another came meanwhile. */
    fun adding(new: LiveTraffic, after: Long): LiveTraffic {
        if (after != seq || new.events.isEmpty() && new.seq == seq && new.content == content && new.hold == hold) return this
        // A core that started again counts from the beginning.
        val byId = LinkedHashMap<Long, Exchange>()
        if (new.seq >= after) events.forEach { byId[it.id] = it }
        new.events.forEach { byId[it.id] = it }
        val all = if (byId.size > MOST) byId.values.sortedBy { it.id }.takeLast(MOST) else byId.values.toList()
        return LiveTraffic(all, new.seq, hold = new.hold).switched(new.content)
    }

    /** Without the switch only what a content rule was for stays, as in the core. */
    fun switched(on: Boolean): LiveTraffic = copy(events = if (on) events else events.filter { it.matches.isNotEmpty() }, content = on, hold = if (on) hold else emptyList())

    companion object {
        /** The most the core keeps too. */
        const val MOST = 200

        fun parse(text: String): LiveTraffic {
            val o = JSONObject(text)
            return LiveTraffic(o.objects("events").map(Exchange::from), o.optLong("seq"), o.optBoolean("content"), o.strings("hold"))
        }

        /** The person's text as sites: "example.com, *.example.org". */
        fun sites(text: String): List<String> = text.split(',', ';', ' ', '\t', '\n').filter { it.isNotEmpty() }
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
) {
    /** The body goes as it is. */
    val isBodyFixed: Boolean get() = bodyState == "fixed"

    val bodyNote: String?
        get() = when (bodyState) {
            "" -> null
            "cut" -> tr("Only the start of the body was kept. What you send is what is written here.")
            "missing" -> tr("The body was not kept. What you send is what is written here.")
            "other" -> tr("The body is not plain text, so some of it may not be as it was.")
            else -> tr("The body goes as it is. It cannot be changed because it is long, compressed or not plain text.")
        }

    /** The editor's text, a header a line. */
    val headerText: String get() = headers.joinToString("\n")

    fun withHeaders(text: String): RequestDraft = copy(headers = text.lines().filter { it.isNotEmpty() })

    fun toJson(): JSONObject = JSONObject().put("method", method).put("url", url).put("headers", JSONArray(headers)).put("body", body).put("body_state", bodyState).put("from", from)

    companion object {
        fun parse(text: String): RequestDraft {
            val o = JSONObject(text)
            return RequestDraft(o.optString("method"), o.optString("url"), o.strings("headers"), o.optString("body"), o.optString("body_state"), o.optLong("from"))
        }
    }
}
