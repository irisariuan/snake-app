package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.MalformedURLException
import java.net.URL
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException

// Rule lists: named sets of site rules that several policies can use,
// kept in a list of their own, such as a block list from the web. The core
// reads the common file formats (POST /v1/lists/read, its rules.ReadList)
// and writes the router's .rules format (POST /v1/lists/text).

data class RuleList(
    val name: String,
    val description: String = "",
    /** The web address it came from; "": none. */
    val source: String = "",
    val domains: List<String> = emptyList(),
    val asns: List<Long> = emptyList(),
    val cidrs: List<String> = emptyList(),
    /** The router whose list it is (null: this device's own). */
    val from: Origin? = null,
    /** What this app does not know, kept as it came. */
    val rest: Map<String, String> = emptyMap(),
) {
    /** Its rules: comments do not count. It looks at each line, so what is drawn often keeps it. */
    val count: Int get() = policyCount + mitmPart(domains).count(::saysSomething)

    /** Those for connections: one in version 2.1 can have MITM rules too. */
    val policyCount: Int by lazy { (if (isHiss) hissRules(domains).size else domains.count { !it.startsWith("#") }) + asns.size + cidrs.size }

    /** It has MITM rules. Read once, because it can be long. */
    val opensSites: Boolean by lazy { opensSites(domains) }

    /** What can be read of rules in version 2; null in version 1. Read once, because they can be long. */
    val hissLines: HissLines? by lazy { if (isHiss) HissLines(domains) else null }

    val tooLongToEdit: Boolean get() = domains.size + asns.size + cidrs.size > EDIT_MAX

    /** The rules as the text of a rule editor (the sites box). */
    val text: String get() = RuleText.sitesText(Policy(id = 0, name = "", domains = domains, asns = asns, cidrs = cidrs))

    /** Why this text cannot be its rules, or null. */
    fun problemIn(text: String): String? {
        val lines = RuleText.parse(text, RULES_SITES)
        RuleText.problems(lines).firstOrNull()?.let { return it }
        return lines.firstOrNull { it.kind == RuleText.Kind.App || it.kind == RuleText.Kind.LeftOut }
            ?.let { tr("line {0}: apps go in the policy, not in a list", it.number) }
    }

    /** The same list with the rules of an editor's text (one without a problem). */
    fun withText(text: String): RuleList {
        if (isHiss(text)) return copy(domains = RuleText.keptLines(text), asns = emptyList(), cidrs = emptyList())
        val lines = RuleText.parse(text, RULES_SITES)
        fun of(k: RuleText.Kind) = lines.filter { it.kind == k }.map { it.value }
        return copy(
            // Comments stay: a list from the web says in them who made it.
            domains = lines.mapNotNull {
                when (it.kind) {
                    RuleText.Kind.Site -> it.value
                    RuleText.Kind.Comment -> it.text.trim()
                    else -> null
                }
            },
            asns = of(RuleText.Kind.Asn).mapNotNull { networkNumber(it) }.distinct(),
            cidrs = of(RuleText.Kind.Address).distinct(),
        )
    }

    /** A name for its .rules file. */
    val fileName: String get() = name.map { if (it in "/:\\\"<>|?*") '-' else it }.joinToString("").ifEmpty { "Rules" } + ".rules"

    /** Where it came from, short: the site of its address. */
    val site: String? get() = RuleListDownload.address(source)?.host

    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        put("name", name)
        if (description.isNotEmpty()) put("description", description)
        if (source.isNotEmpty()) put("source", source)
        if (domains.isNotEmpty()) put("domains", JSONArray(domains))
        if (asns.isNotEmpty()) put("asns", JSONArray(asns))
        if (cidrs.isNotEmpty()) put("cidrs", JSONArray(cidrs))
        from?.let { put("from", it.toJson()) }
    }

    companion object {
        /** The longest list shown as text to edit, in lines: a text field lays all of them out. */
        const val EDIT_MAX = 2000

        private val known = setOf("name", "description", "source", "domains", "asns", "cidrs", "from")

        fun from(o: JSONObject) = RuleList(
            name = o.optString("name"),
            description = o.optString("description"),
            source = o.optString("source"),
            domains = o.strings("domains"),
            asns = o.longs("asns"),
            cidrs = o.strings("cidrs"),
            from = Origin.of(o),
            rest = o.rest(known),
        )
    }
}

/** What the core read from a file. */
data class RuleListImport(
    val list: RuleList,
    val leftOut: List<LeftOut> = emptyList(),
    val leftOutCount: Int = leftOut.size,
    /** How many of its rules open sites. */
    val mitm: Int = 0,
) {
    /** A line that is no rule. */
    data class LeftOut(val line: Int, val error: String)

    /** What was left out, for the person: null when nothing was. */
    val note: String?
        get() = listOfNotNull(opens, leftOutNote).joinToString("\n").ifEmpty { null }

    private val opens: String?
        get() = if (mitm <= 0) null else tr("This list has MITM rules ({0}): with them Snake can read what is sent to their sites, passwords too. Each policy asks you before it uses them.", mitm)

    private val leftOutNote: String?
        get() {
            if (leftOutCount <= 0) return null
            val lines = leftOut.take(3).map { tr("Line {0}: {1}", it.line, said(it.error)) }
            val more = leftOutCount - lines.size
            return buildList {
                add(if (leftOutCount == 1) tr("1 line is no rule and was left out.") else tr("{0} lines are no rules and were left out.", leftOutCount))
                addAll(lines)
                if (more > 0 && lines.isNotEmpty()) add(tr("and {0} more", more))
            }.joinToString("\n")
        }

    companion object {
        fun parse(text: String): RuleListImport {
            val o = JSONObject(text)
            val left = o.objects("left_out").map { LeftOut(it.optInt("line"), it.optString("error")) }
            return RuleListImport(RuleList.from(o.getJSONObject("list")), left, o.optInt("left_out_count", left.size), o.optInt("mitm"))
        }
    }
}

/** A list in its editor, and what was left out when its file was read. */
data class RuleListDraft(val list: RuleList, val note: String? = null) {
    companion object {
        /** A new list from a file, or from an address (source). */
        fun of(read: RuleListImport, name: String, source: String? = null): RuleListDraft {
            val own = read.list
            return RuleListDraft(
                own.copy(
                    name = own.name.ifEmpty { name },
                    // A file's own address counts only when a download may use it.
                    source = source ?: RuleListDownload.address(own.source)?.toString() ?: "",
                ),
                read.note,
            )
        }
    }
}

/** How many rules each list has, by its name. */
val Config.ruleCounts: Map<String, Int> get() = ruleLists.associate { it.name to it.count }

fun Config.ruleList(name: String): RuleList? = ruleLists.firstOrNull { it.name == name }

/** The policies that use a rule list. */
fun Config.policiesUsing(list: String): List<Policy> = policies.filter { list in it.lists }

/** Why a list cannot be saved in the place of the one named old (null: as a new one), or null. */
fun Config.listProblem(new: RuleList, old: String?): String? {
    val name = new.name.trim()
    val source = new.source.trim()
    if (name.isEmpty()) return tr("The list needs a name.")
    if (source.isNotEmpty() && RuleListDownload.address(source) == null) return tr("The web address must start with https://.")
    if (name != old && ruleList(name) != null) return tr("There is a rule list named \u201c{0}\u201d already.", name)
    // A policy with apps and no sites takes everything of its apps.
    if (old != null && new.policyCount == 0 && (ruleList(old)?.policyCount ?: 0) > 0) {
        policiesUsing(old).firstOrNull()?.let {
            return tr("The policy \u201c{0}\u201d uses this list, so it needs a rule. Without one the policy could take everything of its apps.", it.name)
        }
    }
    if (old != null && new.isHiss) {
        policiesUsing(old).firstOrNull { !it.isHiss }?.let {
            return tr("The policy \u201c{0}\u201d uses this list and has rules in version 1, so the list has to stay in version 1. Change the policy to version 2 first.", it.name)
        }
    }
    return null
}

/** The first rule list in version 2 that a policy in version 1 names: it cannot use it. */
fun Config.listTooNew(p: Policy): String? = if (p.isHiss) null else p.lists.firstOrNull { ruleList(it)?.isHiss == true }

/** The configuration with that list (see listProblem); the policies follow a new name. */
fun Config.withList(new: RuleList, old: String?): Config {
    val list = new.copy(name = new.name.trim(), source = new.source.trim())
    if (old == null || ruleList(old) == null) return copy(ruleLists = ruleLists + list)
    return copy(
        ruleLists = ruleLists.map { if (it.name == old) list else it },
        policies = if (old == list.name) policies else policies.map { p -> if (old in p.lists) p.copy(lists = p.lists.map { if (it == old) list.name else it }) else p },
    )
}

/** The policies that would use other MITM rules with the list new in the place of the one named old, and do not wait for a yes already. */
fun Config.openingMore(new: RuleList, old: String?): List<Policy> {
    val was = ruleList(old ?: return emptyList()) ?: return emptyList()
    return if (opensOthers(was.domains, new.domains)) policiesUsing(old).filter { it.isHiss && !it.mitmHeld } else emptyList()
}

/**
 * With the MITM rules of the policies that use a list waiting for the person's
 * yes, if the list has some. The core keeps in use what was before, and lets
 * those go on whose MITM rules do the same as before.
 */
fun Config.holdingFor(list: RuleList): Config =
    if (!list.opensSites) this else copy(policies = policies.map { if (list.name in it.lists && it.isHiss) it.copy(mitmHeld = true) else it })

/** What a download did to its list. */
sealed interface RuleListRefresh {
    /** held: the policies whose MITM rules wait for a yes now, as far as the app can tell. */
    data class Changed(val config: Config, val held: List<Policy> = emptyList()) : RuleListRefresh
    data object Same : RuleListRefresh

    /** The list was changed or deleted meanwhile, so it was left alone. */
    data object OtherList : RuleListRefresh

    /** It holds no rule any more, but a policy uses it. */
    data class Refused(val why: String) : RuleListRefresh
}

/** Why another computer cannot get that list from here, or null. It takes what its MITM rules are only from itself. */
fun Config.listOnlyThere(new: RuleList, old: String?, computer: String): String? {
    val was = ruleList(old ?: return null) ?: return null
    // Fewer count too, and so do those that wait. What else can change them only that computer knows, and says.
    if (policiesUsing(was.name).none { it.isHiss } || sameMitm(was.domains, new.domains)) return null
    return tr("This changes the MITM rules of policies that use the list, and those can be changed only on {0} itself.", computer)
}

/**
 * Puts what was downloaded in the list was, as it was when the download began.
 * It keeps its name and its address. computer: the name of another computer
 * that the settings are of.
 */
fun Config.refreshList(was: RuleList, read: RuleListImport, computer: String? = null): RuleListRefresh {
    if (ruleList(was.name) != was) return RuleListRefresh.OtherList
    val list = read.list.copy(name = was.name, source = was.source, description = read.list.description.ifEmpty { was.description }, rest = was.rest + read.list.rest)
    // As text: a rule of several lines is one entry or several.
    if (list.text == was.text && list.description == was.description) return RuleListRefresh.Same
    listProblem(list, was.name)?.let { return RuleListRefresh.Refused(it) }
    val new = copy(ruleLists = ruleLists.map { if (it.name == was.name) list else it })
    if (computer != null) return listOnlyThere(list, was.name, computer)?.let { RuleListRefresh.Refused(it) } ?: RuleListRefresh.Changed(new)
    // What came by itself asks each policy, but where the person takes all that comes.
    return if (mitm?.acceptIncoming == true) RuleListRefresh.Changed(new)
    else RuleListRefresh.Changed(new.holdingFor(list), openingMore(list, was.name))
}

/**
 * Takes a list away. One a policy uses stays (null): without its rules the
 * policy would cover less than it says, or everything of its apps.
 */
fun Config.withoutList(name: String): Config? =
    if (policiesUsing(name).isEmpty()) copy(ruleLists = ruleLists.filter { it.name != name }) else null

/**
 * Downloads a rule list. The app does, not the core: so the download
 * follows the person's policies as any other connection does.
 */
object RuleListDownload {
    private const val MEGABYTES = 5
    const val MAX_BYTES = MEGABYTES shl 20
    private const val MAX_REDIRECTS = 5
    private const val LIMIT_MS = 120_000L

    /** The address, when it is one a list can come from. */
    fun address(text: String): URL? = try {
        URL(text.trim()).takeIf { it.protocol.equals("https", ignoreCase = true) && it.host.isNotEmpty() }
    } catch (e: MalformedURLException) {
        null
    }

    /** A name for the list of an address: its file's. */
    fun nameOf(url: URL): String = url.path.trimEnd('/').substringAfterLast('/').substringBeforeLast('.').ifEmpty { url.host }

    /** The text of a file; throws why it is none. */
    fun text(data: ByteArray): String {
        if (data.size > MAX_BYTES) throw Exception(tr("the file is larger than {0} MB", MEGABYTES))
        return try {
            // Refuses what is not UTF-8 instead of replacing it.
            Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(data)).toString()
        } catch (e: CharacterCodingException) {
            throw Exception(tr("the file is not a text file"))
        }
    }

    /** Where a redirect leads: only to another https address. */
    fun redirect(from: URL, location: String?): URL {
        val to = try {
            location?.let { URL(from, it) }
        } catch (e: MalformedURLException) {
            null
        }
        return to?.let { address(it.toString()) } ?: throw Exception(tr("the site sends the download on to an address that is not https"))
    }

    /** Downloads the text (not on the main thread). Nothing is kept, and no cookies are sent. */
    fun text(from: URL): String {
        val until = System.nanoTime() + LIMIT_MS * 1_000_000
        var url = from
        repeat(MAX_REDIRECTS + 1) {
            val c = url.openConnection() as HttpURLConnection
            try {
                c.connectTimeout = 30_000
                c.readTimeout = 30_000
                c.useCaches = false
                // Each step is looked at here.
                c.instanceFollowRedirects = false
                val code = c.responseCode
                if (code in 300..399) {
                    url = redirect(url, c.getHeaderField("Location"))
                    return@repeat
                }
                if (code != HttpURLConnection.HTTP_OK) throw Exception(tr("the site answered {0}", code))
                val out = java.io.ByteArrayOutputStream()
                val part = ByteArray(1 shl 16)
                c.inputStream.use { input ->
                    while (out.size() <= MAX_BYTES) {
                        if (System.nanoTime() > until) throw Exception(tr("the download took too long"))
                        val n = input.read(part)
                        if (n < 0) break
                        out.write(part, 0, n)
                    }
                }
                return text(out.toByteArray())
            } finally {
                c.disconnect()
            }
        }
        throw Exception(tr("the site sends the download on too many times"))
    }
}
