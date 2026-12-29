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
    val notes: List<SyncNote> = emptyList(),
    /** What the core remembers of the sync could not be read. */
    val fileError: String = "",
    /** The settings' revision, also while routing is stopped (see Revisions). */
    val revision: String? = null,
) {
    /** This phone is paired with a home device. Also when that could not be read: then it may be. */
    val paired: Boolean get() = home.isNotEmpty() || fileError.isNotEmpty()

    companion object {
        const val NEEDS_KEY = "key"
        const val NEEDS_NEW = "new"
        const val NEEDS_PAIRING = "pairing"

        fun parse(text: String): SyncView {
            val o = JSONObject(text)
            return SyncView(
                o.optString("home"), o.optString("addr"), o.optBoolean("on"), o.optBoolean("busy"), o.optBoolean("has_key"),
                time(o.optString("last")), o.optString("problem"), o.optString("needs"), o.optString("key_from"), o.optString("link_name"),
                o.objects("notes").map(SyncNote::from), o.optString("file_error"), o.optString("revision").ifEmpty { null },
            )
        }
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
    fun disconnect() = line.add(
        edit = { SyncView() },
        send = { SyncView.parse(calls.call("DELETE", "/sync")) },
        done = ::told,
    )

    fun clearNotes() = line.add(
        edit = { it.copy(notes = emptyList()) },
        send = { SyncView.parse(calls.call("POST", "/sync/notes/clear")) },
        done = ::told,
    )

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
