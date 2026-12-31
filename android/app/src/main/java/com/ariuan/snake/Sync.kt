package com.ariuan.snake

import android.content.Context
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant

// Keeping this phone's policies the same as those of the person's other
// Windows and Android devices, through a home device (snake-core
// shared/homesync and daemon/devicesync.go). The core does it, also while no
// screen is there; the app shows how it goes and pairs.

/** The page is not finished: only the demo shows it. The rest works for a phone that syncs, which none does before it can be paired. */
const val SHOWS_SYNC = false

/** Something the person should know about a sync (snake-core policysync.Notice). */
data class SyncNote(val id: String, val at: Instant?, val kind: String, val name: String = "", val copy: String = "", val names: List<String> = emptyList()) {
    /** null: this version of the app does not know what it is about. */
    val text: String?
        get() {
            val name = name.controlsShown()
            val copy = copy.controlsShown()
            return when (kind) {
                "policy_twice" -> tr("\u201c{0}\u201d was changed on two devices at the same time. The other device\u2019s version is used, and the version of this device is kept as \u201c{1}\u201d, switched off.", name, copy)
                "list_twice" -> tr("The rule list \u201c{0}\u201d was changed on two devices at the same time. The other device\u2019s version is used, and the version of this device is kept as \u201c{1}\u201d.", name, copy)
                "extension_twice" -> tr("The extension \u201c{0}\u201d was changed on two devices at the same time. The other device\u2019s version is used, and the version of this device is kept as \u201c{1}\u201d.", name, copy)
                "folder" -> tr("The settings of the folder \u201c{0}\u201d were changed on two devices at the same time. The other device\u2019s are used.", name)
                "exit" -> tr("The exit \u201c{0}\u201d was changed on two devices at the same time. The other device\u2019s settings are used.", name)
                "defaults" -> tr("The settings that all policies share were changed on two devices at the same time. The other device\u2019s are used.")
                "order" -> tr("The order of the policies was changed on two devices at the same time. The other device\u2019s is used.")
                "default_profile_deleted" -> tr("The profile \u201c{0}\u201d was deleted on another device. It was the default profile here, so this device has none now. Check which policies are on.", name)
                "tunnel" -> tr("The tunnel \u201c{0}\u201d was changed on two devices at the same time. The other device\u2019s version is used.", name)
                "tunnel_apart" -> tr("The tunnel \u201c{0}\u201d is not the same on this device and on the others, so this device keeps its own and does not share it.", name)
                "rules_kept" -> tr("\u201c{0}\u201d was deleted on another device. The rules that you added to it on this device are kept as \u201c{1}\u201d, switched off.", name, copy)
                "rules_apart" -> tr("The rules of \u201c{0}\u201d were changed to version 2 on another device. The rules that you added to it on this device are kept as \u201c{1}\u201d, switched off.", name, copy)
                "list_kept" -> tr("The rule list \u201c{0}\u201d was changed to version 2 on another device. A policy in version 1 uses it and cannot read that, so it goes on with the list as it was, kept as \u201c{1}\u201d.", name, copy)
                "tunnels_removed" -> tr("Another device removed the tunnels that your devices shared, so they are no longer synced. The tunnels on this device stay.")
                "arrived_off" ->
                    if (names.size == 1) {
                        tr("\u201c{0}\u201d is a new policy from another device. It is switched off here, because this device does not sync which policies are on.", names[0].controlsShown())
                    } else {
                        tr("These policies are new from other devices: {0}. They are switched off here, because this device does not sync which policies are on.", names.take(10).joinToString(", ") { it.controlsShown() } + if (names.size > 10) "\u2026" else "")
                    }
                else -> null
            }
        }

    companion object {
        fun from(o: JSONObject) = SyncNote(o.optString("id"), time(o.optString("at")), o.optString("kind"), o.optString("name"), o.optString("copy"), o.strings("names"))
    }
}

/** The tunnels that the devices share, with their keys (snake-core homesync.Tunnels). */
data class SyncTunnels(
    /** This phone has what is saved for all devices. */
    val on: Boolean = false,
    /** This phone's tunnels that are saved for all devices, also while it is off here. */
    val saved: List<String> = emptyList(),
    /** By an exit's uid, where it is something else than SAVED. */
    val shares: Map<String, String> = emptyMap(),
    /** Why the tunnels are not the same everywhere, though the policies are. */
    val problem: String = "",
) {
    /** The other devices can have it from this phone, and it is on here. */
    fun isSaved(tunnel: String): Boolean = on && tunnel in saved

    /** Of these tunnels, those that the other devices cannot have: also what was saved before it was switched off here is with them. */
    fun onlyHere(ids: List<String>, tunnels: List<Tunnel>): List<String> = tunnels.map { it.id }.filter { it in ids && it !in saved }

    /** Which tunnels of an exit the devices share. */
    fun shareOf(exit: Exit): String = shares[exit.uid] ?: SAVED

    /** After the person saved these, or took them out. */
    fun saving(ids: Collection<String>, save: Boolean) =
        if (save) copy(on = on || ids.isNotEmpty(), saved = (saved + ids).distinct()) else if (on) copy(saved = saved - ids.toSet()) else this

    /**
     * What to ask about before new is saved in the place of old: tunnels added
     * to an exit that shares its whole list, but not saved.
     */
    fun toAsk(new: Exit, old: Exit?, tunnels: List<Tunnel>): List<String> =
        if (old == null || old.uid.isEmpty() || old.onlyHere || shareOf(old) != ALL) emptyList() else onlyHere(new.tunnels - old.tunnels.toSet(), tunnels)

    companion object {
        const val SAVED = "saved"
        const val OWN = "own"
        const val ALL = "all"

        fun from(o: JSONObject): SyncTunnels {
            val shares = o.optJSONObject("shares") ?: JSONObject()
            return SyncTunnels(o.optBoolean("on"), o.strings("saved"), shares.keys().asSequence().associateWith { shares.optString(it) }, o.optString("problem"))
        }
    }
}

/** How the sync of this phone goes (snake-core homesync.View). */
data class SyncView(
    /** The home device's name; "": this phone does not sync. */
    val home: String = "",
    val addr: String = "",
    val on: Boolean = false,
    val busy: Boolean = false,
    /** This phone can read what the devices share, and hand the key for it to another one. */
    val hasKey: Boolean = false,
    /** When a round last went through. */
    val last: Instant? = null,
    /** Why the last round did not. */
    val problem: String = "",
    /** What the person can do about it: one of the NEEDS_ words, or "". */
    val needs: String = "",
    /** Another device waits to hand over its key. */
    val keyFrom: String = "",
    /** The device that joins these devices with iCloud. */
    val linkName: String = "",
    /** Which policies are on is up to this phone, and so are the settings for encrypted DNS. */
    val ownSwitches: Boolean = false,
    val ownDns: Boolean = false,
    val tunnels: SyncTunnels = SyncTunnels(),
    val notes: List<SyncNote> = emptyList(),
    /** What the core remembers of the sync could not be read. */
    val fileError: String = "",
    /** The settings' revision, also while routing is stopped (see Revisions). */
    val revision: String? = null,
) {
    /** This phone is paired with a home device. Also when that could not be read: then it may be. */
    val paired: Boolean get() = home.isNotEmpty() || fileError.isNotEmpty()

    /** It syncs, or would if nothing were in the way. */
    val syncs: Boolean get() = on && home.isNotEmpty() && fileError.isEmpty()

    companion object {
        const val NEEDS_KEY = "key"
        const val NEEDS_NEW = "new"
        const val NEEDS_PAIRING = "pairing"

        fun parse(text: String): SyncView {
            val o = JSONObject(text)
            return SyncView(
                o.optString("home"), o.optString("addr"), o.optBoolean("on"), o.optBoolean("busy"), o.optBoolean("has_key"),
                time(o.optString("last")), o.optString("problem"), o.optString("needs"), o.optString("key_from"), o.optString("link_name"),
                o.optBoolean("own_switches"), o.optBoolean("own_dns"),
                SyncTunnels.from(o.optJSONObject("tunnels") ?: JSONObject()), o.objects("notes").map(SyncNote::from), o.optString("file_error"), o.optString("revision").ifEmpty { null },
            )
        }
    }
}

/** Something that can be only on this phone (snake-core policysync.KeptItem). */
data class SyncItem(
    /** policy, profile, folder, list, mitm_list, extension or exit. */
    val kind: String,
    val id: String,
    val name: String,
    val here: Boolean = false,
    /** The folder that keeps it here; "": it is kept by itself. */
    val folder: String = "",
    /** The other devices have a version of their own. */
    val there: Boolean = false,
    /** Theirs comes with the next round. */
    val taking: Boolean = false,
) {
    companion object {
        fun from(o: JSONObject) = SyncItem(o.optString("kind"), o.optString("id"), o.optString("name"), o.optBoolean("here"), o.optString("folder"), o.optBoolean("there"), o.optBoolean("taking"))
    }
}

/** A policy on all devices whose changes here do not go to the others (snake-core policysync.Waiting). */
data class SyncWaiting(val id: String, val name: String, val why: List<Why>) {
    /** uses: the thing that it uses, null for another reason. */
    data class Why(val kind: String, val name: String, val uses: SyncItem?) {
        val text: String
            get() {
                val name = name.controlsShown()
                return when (kind) {
                    "uses" -> tr("\u201c{0}\u201d is only on this device, and this policy uses it. Your other devices keep the version of the policy that they have.", name)
                    "all_sites" -> tr("Without the rules that are only on this device, the policy would take every site of its apps. Your other devices keep the version of the policy that they have.")
                    "all_apps" -> tr("Without the apps that are only on this device, the policy would count for every app. Your other devices keep the version of the policy that they have.")
                    "mitm" -> tr("Without the rules that are only on this device, the MITM rules of the policy would count for traffic that no policy takes. Your other devices keep the version of the policy that they have.")
                    "tag" -> tr("A rule uses the app name \u201c{0}\u201d, and the app with that name is only on this device. Your other devices keep the version of the policy that they have.", name)
                    else -> tr("Your other devices keep the version of the policy that they have.")
                }
            }
    }

    companion object {
        fun from(o: JSONObject) = SyncWaiting(
            o.optString("id"), o.optString("name"),
            o.objects("why").map { w ->
                val name = w.optString("name")
                Why(w.optString("kind"), name, w.optJSONObject("item")?.let { SyncItem(it.optString("kind"), it.optString("id"), name, here = true) })
            },
        )
    }
}

/** What can be only on this phone, and what waits because of it (snake-core policysync.KeptHere). */
data class SyncItems(val items: List<SyncItem> = emptyList(), val waits: List<SyncWaiting> = emptyList()) {
    /** With this one in the place of what has its id. */
    fun with(item: SyncItem) = copy(items = items.map { if (it.kind == item.kind && it.id == item.id) item else it })

    companion object {
        fun parse(text: String): SyncItems = JSONObject(text).let { o -> SyncItems(o.objects("items").map(SyncItem::from), o.objects("waits").map(SyncWaiting::from)) }
    }
}

/** A switch that is not the same here and on the other devices (snake-core policysync.SwitchChange). */
data class SwitchChange(val name: String, val folder: Boolean, val profile: String, val on: Boolean, val id: String) {
    fun toJson(): JSONObject = JSONObject().put("name", name).put("folder", folder).put("profile", profile).put("on", on).put("id", id)

    /** What becomes of it here. */
    val text: String
        get() {
            val name = name.controlsShown()
            val profile = profile.controlsShown()
            return when {
                folder -> if (on) tr("The folder \u201c{0}\u201d: on", name) else tr("The folder \u201c{0}\u201d: off", name)
                profile.isNotEmpty() -> if (on) tr("\u201c{0}\u201d in the profile \u201c{1}\u201d: on", name, profile) else tr("\u201c{0}\u201d in the profile \u201c{1}\u201d: off", name, profile)
                else -> if (on) tr("\u201c{0}\u201d: on", name) else tr("\u201c{0}\u201d: off", name)
            }
        }

    companion object {
        fun from(o: JSONObject) = SwitchChange(o.optString("name"), o.optBoolean("folder"), o.optString("profile"), o.optBoolean("on"), o.optString("id"))
    }
}

/**
 * It is only on this phone, by its own mark (made by the core) or that of a
 * folder it is in. As config.OnlyHere in snake-core; the marks stay when the
 * phone no longer syncs.
 */
fun Config.onlyHere(p: Policy): Boolean =
    p.from == null && (p.rest.marked() || folderChain(p.folder).any { it.from == null && it.settings.rest.marked() })

private fun Map<String, String>.marked() = this["only_here"]?.let { JSONObject(it).optBoolean("v") } == true

val Exit.onlyHere: Boolean get() = rest.marked()

/** What the synced devices know it by; "": it was not synced yet. */
val Exit.uid: String get() = rest.word("uid")

/** What the synced devices know a missing tunnel by. */
val Missing.id: String get() = rest.word("id")

private fun Map<String, String>.word(key: String) = this[key]?.let { JSONObject(it).optString("v") } ?: ""

/** The tunnels of other devices that the exits name and this one lacks, each once. */
val Config.missingTunnels: List<Missing>
    get() = exits.flatMap { it.missing }.filter { it.kind == Missing.TUNNEL && !it.isElsewhere && it.id.isNotEmpty() }.distinctBy { it.id }

/** What the core asks before it makes a choice of the person. */
sealed interface SyncAsk {
    /** What it is about: a newer choice about the same thing takes its place. */
    val about: String

    /** These switches change here when this phone syncs them again. */
    data class Switches(val changes: List<SwitchChange>) : SyncAsk {
        override val about: String get() = SWITCHES
    }

    /** The settings for encrypted DNS are not the same here and there. */
    data object Dns : SyncAsk {
        override val about: String get() = DNS
    }

    /** snake-core policysync.Ask. */
    data class Item(val item: SyncItem, val asks: String, val usedBy: List<String>, val alone: List<String>, val both: Boolean) : SyncAsk {
        override val about: String get() = aboutItem(item)

        companion object {
            fun from(item: SyncItem, o: JSONObject) = Item(item, o.optString("asks"), o.strings("used_by"), o.strings("alone"), o.optBoolean("both"))
        }
    }

    companion object {
        const val SWITCHES = "/sync/switches"
        const val DNS = "/sync/dns"
        fun aboutItem(item: SyncItem) = item.kind + " " + item.id

        const val HERE = "here"
        const val THERE = "there"

        const val ASK_KEEP = "keep"
        const val ASK_WHICH = "which"

        const val KEEP = "keep"
        const val REMOVE = "remove"
        const val SHARE = "share"
        const val SHARE_ALL = "share_all"
        const val TAKE = "take"
        const val BOTH = "both"
    }
}

/** What the QR code of a home device that waits starts with. */
const val SNAKE_SYNC_PREFIX = "snake-sync:"

/** As snakeyPairTarget, for a home device. */
fun snakeSyncTarget(text: String): String? = pairTarget(text, SNAKE_SYNC_PREFIX)

/** Pairing with a home device, or taking the key from another device: the same steps. */
sealed interface SyncJoin {
    /** The key is taken, not the home device paired. */
    val key: Boolean

    data class Connecting(override val key: Boolean) : SyncJoin

    /** The person enters the icons that the other side shows. */
    data class Icons(override val key: Boolean, val id: String, val entry: PairEntry = PairEntry.ofServer()) : SyncJoin

    data class Checking(override val key: Boolean, val entry: PairEntry) : SyncJoin
}

/**
 * This phone's sync, as the screens show it. One for the whole process
 * (Snake.sync): a pairing under way outlives a rotation. Main thread only.
 */
class SyncModel(
    private val calls: CoreCalls,
    private val scope: CoroutineScope,
    /** Gets what could not be done, to show in a dialog. */
    private val report: (Problem) -> Unit,
) {
    /** null: not read yet, or this core cannot sync. */
    val view = MutableStateFlow<SyncView?>(null)

    private val line = EditLine(scope, { view.value = it }, { SyncView.parse(calls.call("GET", "/sync")) }, PATIENCE)

    /**
     * What the core said last: a switch on screen may still wait for its
     * answer. A save then names the revision it was made from, also when the
     * core could not be asked yet.
     */
    val known: SyncView? get() = line.known
    val mayPair: Boolean get() = known?.paired != false

    /** Hands this phone's key over to another device, whose person enters the icons. */
    val giving = PairWait(calls, scope, "/sync/key/give", { tr("The key was not handed over. ") }) { refresh() }

    /** What can be only on this phone; null: not read. */
    val items = MutableStateFlow<SyncItems?>(null)

    private val itemLine = EditLine(scope, { items.value = it }, { SyncItems.parse(calls.call("GET", "/sync/items")) }, PATIENCE)

    /** Why they could not be read. */
    val itemTrouble = MutableStateFlow<String?>(null)

    /** What the person has to say before a choice is made; more of them wait in asks. */
    val ask = MutableStateFlow<SyncAsk?>(null)
    private val asks = mutableListOf<SyncAsk>()

    /** How often something was chosen, by SyncAsk.about: only the last choice may still ask. */
    private val choices = HashMap<String, Int>()

    /** A new choice about it: a question about an older one is over. */
    private fun chosen(about: String): Int {
        asks.removeAll { it.about == about }
        ask.value = asks.firstOrNull()
        return (choices[about] ?: 0).plus(1).also { choices[about] = it }
    }

    private fun asked(q: SyncAsk, choice: Int) {
        if (choices[q.about] != choice) return
        asks += q
        ask.value = asks.first()
    }

    /** The person leaves it as it was. */
    fun dismiss(q: SyncAsk) {
        chosen(q.about)
    }

    val join = MutableStateFlow<SyncJoin?>(null)

    /** Why the last pairing came to nothing. */
    val complaint = MutableStateFlow<String?>(null)

    /** The pairing that counts; what an older one still brings is told no. */
    private var round = 0

    /** Reads the state again. */
    suspend fun refresh() {
        line.refresh()
    }

    fun switch(on: Boolean) = line.add(
        edit = { it.copy(on = on) },
        send = { SyncView.parse(calls.call("PUT", "/sync", JSONObject().put("on", on))) },
        done = ::told,
    )

    /** Where the home device is now. */
    fun move(addr: String) = line.add(
        edit = { it.copy(addr = addr) },
        send = { SyncView.parse(calls.call("PUT", "/sync", JSONObject().put("addr", addr))) },
        done = ::told,
    )

    fun syncNow() = line.add(
        edit = { it.copy(busy = true) },
        send = { SyncView.parse(calls.call("POST", "/sync/now")) },
        done = ::told,
    )

    /** Puts what this phone has in the place of what the devices share. */
    fun beginAnew() = line.add(
        edit = { it.copy(busy = true, problem = "", needs = "") },
        send = { SyncView.parse(calls.call("POST", "/sync/anew")) },
        done = ::told,
    )

    /** Forgets the home device, and the key. The policies stay. It waits for a round under way, and until then the phone still syncs (known). */
    fun disconnect() {
        // What was still to be asked is over.
        for (about in choices.keys.toList()) chosen(about)
        line.add(
            edit = { SyncView() },
            send = { SyncView.parse(calls.call("DELETE", "/sync")) },
            done = ::told,
        )
    }

    fun clearNotes() = line.add(
        edit = { it.copy(notes = emptyList()) },
        send = { SyncView.parse(calls.call("POST", "/sync/notes/clear")) },
        done = ::told,
    )

    /** Whether this phone syncs which policies are on. agreed: what the person saw that this changes here. */
    fun syncSwitches(on: Boolean, agreed: List<SwitchChange> = emptyList()) = choose(
        { it.copy(ownSwitches = !on) },
        SyncAsk.SWITCHES,
        JSONObject().put("own", !on).put("agreed", JSONArray(agreed.map { it.toJson() })),
    ) { o -> o.objects("changes").map(SwitchChange::from).takeIf { it.isNotEmpty() }?.let { SyncAsk.Switches(it) } }

    /** Whether it syncs the settings for encrypted DNS. which: those that count, SyncAsk.HERE or THERE. */
    fun syncDns(on: Boolean, which: String = "") = choose(
        { it.copy(ownDns = !on) },
        SyncAsk.DNS,
        JSONObject().put("own", !on).put("which", which),
    ) { o -> if (o.optBoolean("differs")) SyncAsk.Dns else null }

    private fun choose(edit: (SyncView) -> SyncView, path: String, body: JSONObject, asks: (JSONObject) -> SyncAsk?) {
        val choice = chosen(path)
        line.add(
            edit,
            send = {
                val text = calls.call("PUT", path, body)
                // The switch goes back until the person said more.
                asks(JSONObject(text))?.let { asked(it, choice) }
                SyncView.parse(text)
            },
            done = ::told,
        )
    }

    /** Whether this phone has the tunnels that are saved for all devices. remove, with off: nobody shares them any more. */
    fun shareTunnels(on: Boolean, remove: Boolean = false) = tunnels(
        { it.copy(on = on, saved = if (remove) emptyList() else it.saved) },
        "PUT", "/sync/tunnels", JSONObject().put("on", on).put("remove", remove),
    )

    /** Saves tunnels of this phone for all devices, with their keys, or takes them out. */
    fun saveTunnels(ids: List<String>, on: Boolean) = tunnels(
        { it.saving(ids, on) },
        "POST", "/sync/tunnels/save", JSONObject().put("tunnels", JSONArray(ids)).put("on", on),
    )

    /** Which tunnels of an exit (its uid) the devices share. saving: those that the person also wants saved for all devices. */
    fun setShare(exit: String, share: String, saving: List<String> = emptyList()) = tunnels(
        // The core leaves out what is as usual.
        { it.saving(saving, true).copy(shares = if (share == SyncTunnels.SAVED) it.shares - exit else it.shares + (exit to share)) },
        "PUT", "/sync/tunnels/share", JSONObject().put("exit", exit).put("share", share).put("save", JSONArray(saving)),
    )

    private fun tunnels(edit: (SyncTunnels) -> SyncTunnels, method: String, path: String, body: JSONObject) = line.add(
        edit = { it.copy(tunnels = edit(it.tunnels)) },
        send = { SyncView.parse(calls.call(method, path, body)) },
        done = ::told,
    )

    /**
     * Missing tunnels (their ids) that got one of this phone in their place.
     * true: the core has it, and the settings on screen are still to be read.
     */
    val replaced = MutableStateFlow<Map<String, Boolean>>(emptyMap())

    /** Uses a tunnel of this phone in the place of one that its exits lack. */
    fun useFor(tunnel: String, missing: String) {
        replaced.value += missing to false
        line.add(
            edit = { it },
            send = { SyncView.parse(calls.call("POST", "/sync/tunnels/use", JSONObject().put("tunnel", tunnel).put("missing", missing))) },
            done = {
                if (it is EditLine.Outcome.Made) replaced.value += missing to true else replaced.value -= missing
                // Nothing of it is in the state, so a refusal looks like one that was made.
                told(if (it is EditLine.Outcome.Trouble) EditLine.Outcome.Refused(it.why) else it)
            },
        )
    }

    /** Those of replaced that a reading of the settings begun now shows; settingsRead takes them out. */
    fun replacedByNow(): Set<String> = replaced.value.filterValues { it }.keys

    fun settingsRead(shown: Set<String>) {
        replaced.value -= shown
    }

    suspend fun refreshItems() {
        itemTrouble.value = itemLine.refresh()?.reason?.controlsShown()
    }

    /** Has it be only on this phone, or on all devices again. answer: one of SyncAsk's. */
    fun keepHere(item: SyncItem, here: Boolean, answer: String = "") {
        val choice = chosen(SyncAsk.aboutItem(item))
        itemLine.add(
            // Theirs comes with the next round: until then it is still this phone's.
            edit = { all -> all.with(item.copy(here = here || answer == SyncAsk.TAKE, taking = answer == SyncAsk.TAKE)) },
            send = {
                val body = JSONObject().put("kind", item.kind).put("id", item.id).put("here", here).put("answer", answer)
                val text = calls.call("PUT", "/sync/items", body)
                JSONObject(text).optJSONObject("ask")?.let { asked(SyncAsk.Item.from(item, it), choice) }
                line.took(SyncView.parse(text))
                SyncItems.parse(calls.call("GET", "/sync/items"))
            },
            done = ::told,
        )
    }

    private fun told(outcome: EditLine.Outcome) {
        val why = when (outcome) {
            EditLine.Outcome.Made, is EditLine.Outcome.Trouble -> return
            is EditLine.Outcome.Refused -> outcome.why
            is EditLine.Outcome.Unknown -> outcome.why
        }
        report(Problem(tr("That did not work"), why.reason.controlsShown()))
    }

    /** Home devices on this network that wait for a device. The demo has its own. */
    suspend fun nearby(context: Context): Result<List<PairServer>> = outcomeOf {
        if (!calls.core().demo) return@outcomeOf PairNearby.find(context, PairNearby.SYNC_TYPE)
        val a = JSONArray(calls.call("GET", "/sync/nearby"))
        (0 until a.length()).map { a.getJSONObject(it).let { o -> PairServer(o.optString("name"), o.optString("addr")) } }
    }

    /** Connects to a home device; name is what it calls this phone. */
    fun pair(where: String, name: String) = begin(false, "/sync/pair", PairJoin.request(where, name))

    /** Connects to the device that waits to hand over its key. */
    fun takeKey(name: String) = begin(true, "/sync/key/take", JSONObject().put("name", name))

    private fun begin(key: Boolean, path: String, body: JSONObject) {
        stopJoining()
        val mine = round
        join.value = SyncJoin.Connecting(key)
        scope.launch {
            val made = outcomeOf { PairJoin.parse(calls.call("POST", path, body)) }
            if (round != mine) {
                // Stopped meanwhile: the other side is not left waiting.
                made.onSuccess { refuse(key, it.id) }
                return@launch
            }
            made.onSuccess { join.value = SyncJoin.Icons(key, it.id) }.onFailure { failed(key, it.reason) }
        }
    }

    fun change(edit: (PairEntry) -> PairEntry) {
        (join.value as? SyncJoin.Icons)?.let { join.value = it.copy(entry = edit(it.entry)) }
    }

    /** Sends the icons. Wrong ones end it: a new pairing has new icons. */
    fun send() {
        val s = join.value as? SyncJoin.Icons ?: return
        if (!s.entry.isFull) return
        val mine = round
        join.value = SyncJoin.Checking(s.key, s.entry)
        scope.launch {
            outcomeOf {
                val text = calls.call("POST", answerPath(s.key, s.id), PairAnswer.Entered(s.entry.picks).json())
                JSONObject(text).optString("error").takeIf { it.isNotEmpty() }?.let { throw Exception(it) }
                SyncView.parse(text)
            }.onSuccess {
                // Also when the page is gone meanwhile: it is so.
                line.took(it)
                if (round == mine) join.value = null
            }.onFailure {
                refresh()
                if (round == mine) failed(s.key, it.reason)
            }
        }
    }

    /** The person goes back, or leaves the page. */
    fun stopJoining() {
        val s = join.value
        round++
        join.value = null
        complaint.value = null
        if (s is SyncJoin.Icons) scope.launch { refuse(s.key, s.id) }
    }

    private fun failed(key: Boolean, why: String) {
        join.value = null
        // It can hold words of the home device, or a policy's name from another one.
        complaint.value = (if (key) tr("The key was not handed over. ") else tr("Not paired. ")) + why.controlsShown()
    }

    private suspend fun refuse(key: Boolean, id: String) {
        outcomeOf { calls.call("POST", answerPath(key, id), PairAnswer.Stop.json()) }
    }

    private fun answerPath(key: Boolean, id: String) = (if (key) "/sync/key/take/" else "/sync/pair/") + pathPart(id) + "/answer"

    private companion object {
        const val PATIENCE = 2
    }
}
