package com.ariuan.snake

import android.content.Context
import androidx.core.content.edit
import java.io.IOException
import java.net.URL
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

// MITM rule lists: named lines for sites, as in a policy's MITM tab, that
// several policies can use. One can follow a web address. What that has later
// waits for the person's yes (waiting), unless they accept all that comes in:
// such a list decides whose traffic Snake opens, and what it changes in it.

data class MitmList(
    val name: String,
    val description: String = "",
    /** The web address it came from; "": none. */
    val source: String = "",
    val lines: List<String> = emptyList(),
    /** What the address has now, when that is something else. */
    val waiting: MitmUpdate? = null,
    /** The mark of what the person did not want: it is not offered again. */
    val skipped: String = "",
    /** What this app does not know, kept as it came. */
    val rest: Map<String, String> = emptyMap(),
) {
    /** Its rules: comments do not count. */
    val count: Int get() = lines.count { !it.startsWith("#") }

    val tooLongToEdit: Boolean get() = lines.size > RuleList.EDIT_MAX

    val text: String get() = lines.joinToString("\n")

    /** Where it came from, short: the site of its address. */
    val site: String? get() = RuleListDownload.address(source)?.host

    /** Its name for the screen: other devices may have written it. */
    val shownName: String get() = shownListName(name)

    /**
     * With a new version waiting for the person's yes: not when it is the
     * one in use, or was turned down (config.MITMList.Offer in snake-core).
     */
    fun offered(new: MitmUpdate): MitmList = when {
        new.lines == lines -> copy(waiting = null, skipped = "")
        new.mark == skipped -> copy(waiting = null)
        else -> copy(waiting = new)
    }

    /** With the person's yes to what waits, or their no. */
    fun answered(yes: Boolean): MitmList {
        val new = waiting ?: return this
        return if (yes) copy(lines = new.lines, waiting = null, skipped = "") else copy(waiting = null, skipped = new.mark)
    }

    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        put("name", name)
        if (description.isNotEmpty()) put("description", description)
        if (source.isNotEmpty()) put("source", source)
        if (lines.isNotEmpty()) put("lines", JSONArray(lines))
        waiting?.let { put("waiting", JSONObject().put("lines", JSONArray(it.lines)).put("mark", it.mark)) }
        if (skipped.isNotEmpty()) put("skipped", skipped)
    }

    companion object {
        private val known = setOf("name", "description", "source", "lines", "waiting", "skipped")

        fun from(o: JSONObject) = MitmList(
            name = o.optString("name"),
            description = o.optString("description"),
            source = o.optString("source"),
            lines = o.strings("lines"),
            waiting = o.optJSONObject("waiting")?.let { MitmUpdate(it.strings("lines"), it.optString("mark")) },
            skipped = o.optString("skipped"),
            rest = o.rest(known),
        )
    }
}

fun shownListName(name: String): String = name.take(100).controlsShown()

/** A version of a list that waits. mark tells it apart from others; the core makes it. */
data class MitmUpdate(val lines: List<String>, val mark: String)

/** How two versions of a list differ. */
class MitmChanges(from: List<String>, to: List<String>) {
    val added: List<String>
    val removed: List<String>

    /**
     * What stays is in another order, or there more or less often. The first
     * line that fits counts, so this matters too.
     */
    val reordered: Boolean

    init {
        val was = from.toHashSet()
        val now = to.toHashSet()
        added = to.filter { it !in was }
        removed = from.filter { it !in now }
        reordered = from.filter { it in now } != to.filter { it in was }
    }

    /** Sites that were left alone and no longer are. */
    val opened: Int get() = removed.count { it.startsWith("!") }
}

/** What the core read from a text (config.ReadMITM). note: what was left out, null when nothing was. */
data class MitmListImport(val list: MitmList, val mark: String, val note: String? = null) {
    companion object {
        fun parse(text: String): MitmListImport {
            val o = JSONObject(text)
            return MitmListImport(MitmList.from(o.getJSONObject("list")), o.getString("mark"), RuleListImport.parse(text).note)
        }
    }
}

/** A list in its editor, and what was left out when it was read. */
data class MitmListDraft(val list: MitmList, val note: String? = null) {
    companion object {
        /** A new list from an address: the one the person typed, not one that the text names. */
        fun of(read: MitmListImport, name: String, source: String) =
            MitmListDraft(read.list.copy(name = read.list.name.ifEmpty { name }, source = source), read.note)
    }
}

fun Config.mitmList(name: String): MitmList? = mitmLists.firstOrNull { it.name == name }

/** The lines of the lists with these names: they count behind a policy's own. */
fun Config.mitmLines(names: List<String>): List<String> = names.flatMap { mitmList(it)?.lines.orEmpty() }

/** The policies that use a MITM rule list. */
fun Config.policiesUsingMitm(list: String): List<Policy> = policies.filter { list in it.mitmLists }

/** The lists whose new version waits for a yes. */
val Config.updatesWaiting: List<String> get() = mitmLists.filter { it.waiting != null }.map { it.name }

/** It has MITM rules, of its own or of MITM rule lists. */
val Policy.hasMitm: Boolean get() = hasSites || content.isNotEmpty() || mitmLists.isNotEmpty()

/** The same, with those that its rule lists have. */
fun Config.hasMitm(p: Policy): Boolean = p.hasMitm || listsOpening(p).isNotEmpty()

/** The rule lists of a policy that have MITM rules. A policy in version 1 cannot use these. */
fun Config.listsOpening(p: Policy): List<String> = if (p.isHiss) p.lists.filter { ruleList(it)?.opensSites == true } else emptyList()

fun Policy.usingMitm(list: String, on: Boolean): Policy {
    val p = copy(mitmLists = mitmLists - list + if (on) listOf(list) else emptyList())
    return if (p.hasMitm || p.mitmAuto) p else p.copy(mitmHeld = false)
}

/** Why a list cannot be saved in the place of the one named old (null: as a new one), or null. */
fun Config.mitmListProblem(new: MitmList, old: String?): String? {
    val name = new.name.trim()
    val source = new.source.trim()
    return when {
        name.isEmpty() -> tr("The list needs a name.")
        isHiss(new.lines) -> tr("MITM rule lists are in version 1 of the rules. Take the line {0} out, or write these rules in the MITM tab of a policy in version 2.", HISS_HEAD)
        source.isNotEmpty() && RuleListDownload.address(source) == null -> tr("The web address must start with https://.")
        name != old && mitmList(name) != null -> tr("There is a rule list named \u201c{0}\u201d already.", shownListName(name))
        else -> null
    }
}

/** The configuration with that list (see mitmListProblem); the policies follow a new name. */
fun Config.withMitmList(new: MitmList, old: String?): Config {
    val list = new.copy(name = new.name.trim(), source = new.source.trim(), waiting = null, skipped = "")
    val was = old?.let { mitmList(it) } ?: return copy(mitmLists = mitmLists + list)
    // What waits, and what was turned down, is about the address.
    val kept = if (list.source != was.source) list else list.copy(waiting = was.waiting, skipped = was.skipped).let { l -> was.waiting?.let(l::offered) ?: l }
    return copy(
        mitmLists = mitmLists.map { if (it.name == old) kept else it },
        policies = if (old == list.name) policies else policies.map { p -> if (old in p.mitmLists) p.copy(mitmLists = p.mitmLists.map { if (it == old) list.name else it }) else p },
    )
}

/**
 * Offers what was downloaded from the address of a list, or uses it at once
 * where the person said so for all that comes in. Not while an earlier
 * version waits: that one is still theirs to look at.
 */
fun Config.offerMitmList(name: String, from: String, read: MitmListImport): RuleListRefresh {
    val was = mitmList(name)?.takeIf { it.source == from } ?: return RuleListRefresh.OtherList
    val new = was.offered(MitmUpdate(read.list.lines, read.mark))
    val now = when {
        mitm?.acceptIncoming != true -> new
        // What was turned down would come back without a question.
        else -> (if (was.waiting == null) new.answered(true) else new).let { it.copy(skipped = it.skipped.ifEmpty { was.skipped }) }
    }
    return if (now == was) RuleListRefresh.Same else RuleListRefresh.Changed(copy(mitmLists = mitmLists.map { if (it.name == name) now else it }))
}

/** With the person's yes or no to the version mark of a list; null: that one no longer waits. */
fun Config.answerMitmList(name: String, mark: String, yes: Boolean): Config? {
    if (mitmList(name)?.waiting?.mark != mark) return null
    return copy(mitmLists = mitmLists.map { if (it.name == name) it.answered(yes) else it })
}

/** Takes a list away. One a policy uses stays (null): it may say which sites are left alone. */
fun Config.withoutMitmList(name: String): Config? =
    if (policiesUsingMitm(name).isEmpty()) copy(mitmLists = mitmLists.filter { it.name != name }) else null

/** Connections go by the policies now. */
val Status.routes: Boolean get() = running && paused == null

/**
 * When the lists' addresses were last looked at, by address. It is kept on
 * this phone and not in the settings: each device looks for itself.
 */
data class MitmListTimes(private val looks: Map<String, Look> = emptyMap()) {
    /** failed: looks in a row that did not reach the address. */
    data class Look(val next: Long, val failed: Int = 0)

    /** The lists to look at now. A time further away than the pause is from a clock that was wrong. */
    fun due(lists: List<MitmList>, now: Long): List<MitmList> = lists.filter { l ->
        val next = looks[l.source]?.next
        RuleListDownload.address(l.source) != null && (next == null || next <= now || next > now + PAUSE)
    }

    fun failed(source: String): Int = looks[source]?.failed ?: 0

    /** answered: the address said something, also when it was nothing of use. before: how many looks in a row had failed. */
    fun looked(source: String, answered: Boolean, now: Long, before: Int = failed(source)): MitmListTimes {
        val failed = if (answered) 0 else minOf(before + 1, 10)
        val wait = if (answered) PAUSE else minOf(AGAIN shl (failed - 1), PAUSE)
        return MitmListTimes(looks + (source to Look(now + wait, failed)))
    }

    /** Without the addresses that are gone. */
    fun keeping(lists: List<MitmList>): MitmListTimes {
        val used = lists.mapTo(HashSet()) { it.source }
        return MitmListTimes(looks.filterKeys { it in used })
    }

    fun toJson(): JSONObject = JSONObject().also { o -> looks.forEach { (source, l) -> o.put(source, JSONObject().put("next", l.next).put("failed", l.failed)) } }

    companion object {
        const val PAUSE = 24 * 3600_000L

        /** After a look that did not reach the address; twice as long each time. */
        const val AGAIN = 3600_000L

        fun parse(text: String): MitmListTimes = try {
            val o = JSONObject(text)
            MitmListTimes(o.keys().asSequence().associateWith { k -> o.getJSONObject(k).let { Look(it.getLong("next"), it.optInt("failed").coerceIn(0, 10)) } })
        } catch (e: JSONException) {
            MitmListTimes()
        }
    }
}

/**
 * The looks at the lists' addresses, by hand and about once a day while the
 * app is open, and the lists that were read. The app downloads, not the core,
 * so it follows the person's policies as any other connection does. Kept with
 * the model, as RuleListWork is. Main thread only.
 */
class MitmListWork(private val model: AppModel) {
    /** What is being read, by number. */
    val reading = MutableStateFlow<Map<Int, String>>(emptyMap())
    private var readings = 0

    /** The lists that are being looked at. */
    val refreshing = MutableStateFlow<Set<String>>(emptySet())

    /** How the last look at a list went. */
    val said = MutableStateFlow<Map<String, String>>(emptyMap())

    /** New lists that were read, for the page to open one after another. */
    val ready = MutableStateFlow<List<MitmListDraft>>(emptyList())

    private var opening: MitmListDraft? = null
    private var round = false

    private val prefs by lazy { model.getApplication<android.app.Application>().getSharedPreferences("mitm-lists", Context.MODE_PRIVATE) }
    private var times: MitmListTimes? = null
    private fun times(): MitmListTimes = times ?: MitmListTimes.parse(prefs.getString("times", null) ?: "{}").also { times = it }

    /** The editor of a new list opens next, with this in it (null: nothing). */
    fun open(draft: MitmListDraft?) {
        opening = draft
        ready.update { all -> all.filter { it !== draft } }
    }

    /** What a new list's editor starts with. */
    fun take(): MitmListDraft = (opening ?: MitmListDraft(MitmList(name = ""))).also { opening = null }

    private suspend fun read(url: URL): MitmListImport = model.readMitmList(withContext(Dispatchers.IO) { RuleListDownload.text(url) })

    fun download(url: URL) {
        val mine = ++readings
        reading.value += mine to url.host
        model.scope.launch {
            outcomeOf { MitmListDraft.of(read(url), RuleListDownload.nameOf(url), url.toString()) }
                .onSuccess { ready.value += it }
                .onFailure { model.report(Problem(tr("Could not read \u201c{0}\u201d", url.host), it.reason)) }
            reading.value -= mine
        }
    }

    /**
     * Looks at what is due, while connections go by the policies: a look
     * nobody asked for must not go past them. It costs little when nothing is
     * due, so it can be called with each reading of the state.
     */
    fun lookIfDue() {
        fun may() = Snake.routing.value && model.status.value.let { it.routes && it.knows("mitm_lists") }
        // Another computer looks for itself.
        if (round || model.there != null || !model.loaded.value || !may()) return
        val due = times().due(model.config.value.mitmLists, System.currentTimeMillis())
        if (due.isEmpty()) return
        round = true
        model.scope.launch {
            try {
                // One after another: none of them is urgent.
                for ((n, l) in due.withIndex()) {
                    // The state is not read again while the app is not on screen, and it may be paused since.
                    if (n > 0) model.refresh()
                    if (may()) look(l)
                }
            } finally {
                round = false
            }
        }
    }

    fun refresh(list: MitmList) {
        model.scope.launch { look(list) }
    }

    private suspend fun look(list: MitmList) {
        val name = list.name
        val url = RuleListDownload.address(list.source) ?: return
        if (name in refreshing.value) return
        refreshing.value += name
        said.value -= name
        try {
            var changed: Config? = null
            var answered = true
            val why = outcomeOf { read(url) }.fold(
                onSuccess = { got ->
                    // The settings as they are now, not as they were when it began.
                    when (val r = model.config.value.offerMitmList(name, list.source, got)) {
                        is RuleListRefresh.Changed -> {
                            changed = r.config
                            val now = r.config.mitmList(name)
                            // The row says that a new version waits.
                            if (now?.waiting != null) got.note else if (now?.lines != model.config.value.mitmList(name)?.lines) got.note ?: tr("Refreshed") else tr("Nothing new")
                        }
                        RuleListRefresh.OtherList -> tr("Not refreshed: the list was changed meanwhile")
                        else -> if (model.config.value.mitmList(name)?.waiting != null) got.note else tr("Nothing new")
                    }
                },
                onFailure = {
                    answered = it !is IOException
                    tr("Not refreshed: {0}", it.reason)
                },
            )
            if (why != null && model.config.value.mitmList(name) != null) said.value += name to why
            val failed = times().failed(list.source)
            looked(list.source, answered)
            // Shown at once; a refusal undoes it with a message (AppModel.save).
            changed?.let { c ->
                model.save(c) { saved ->
                    if (saved) return@save
                    // What it has is not offered yet: asked again soon, and
                    // later each time.
                    said.value -= name
                    looked(list.source, false, failed)
                }
            }
        } finally {
            refreshing.value -= name
        }
    }

    private fun looked(source: String, answered: Boolean, before: Int = times().failed(source)) {
        times = times().keeping(model.config.value.mitmLists).looked(source, answered, System.currentTimeMillis(), before)
        prefs.edit { putString("times", times().toJson().toString()) }
    }

    /** The person's yes or no to the version mark. Only to what was on the screen: another one may wait by now. */
    fun answer(name: String, mark: String, yes: Boolean) {
        val c = model.config.value.answerMitmList(name, mark, yes)
            ?: return model.report(Problem(tr("Could not save"), tr("The list was changed meanwhile. Look at it again.")))
        said.value -= name
        model.save(c)
    }

    fun delete(name: String) {
        val c = model.config.value.withoutMitmList(name)
            ?: return model.report(Problem(tr("Could not save"), tr("A policy uses the rule list \u201c{0}\u201d now, so it stays.", shownListName(name))))
        said.value -= name
        model.save(c)
    }
}
