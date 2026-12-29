package com.ariuan.snake

import android.app.Application
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

// Managing Snake on computers from this phone (snake-core
// daemon/control.go and daemon/computers.go). Both are on one network and
// were paired by icons. The core keeps the keys and makes the calls:
// /v1/remote/{id}/… is the call /v1/… on that computer. A phone only
// manages; nothing manages it.

/**
 * A computer this device may manage; addr is host:port. The rest is what it
 * said of itself, only to show it as one device; an older Snake says nothing.
 */
data class Computer(
    val id: String,
    val name: String,
    val addr: String,
    /** "darwin", "windows" or "linux". */
    val system: String = "",
    val router: Boolean = false,
    /** The key a saved router is known by. */
    val routerKey: String = "",
    /** The pin that tunnels to its server have. */
    val serverPin: String = "",
) {
    companion object {
        fun from(o: JSONObject) = Computer(
            o.optString("id"), o.optString("name"), o.optString("addr"), o.optString("system"), o.optBoolean("router"), o.optString("router_key"), o.optString("server_pin"),
        )

        fun list(text: String): List<Computer> = objects(text).map(::from)
    }
}

/** A policy's switch on a computer, as it counts now (the running profile's). */
data class PolicySwitch(val id: Int, val name: String, val on: Boolean, val folderOff: Boolean = false, val text: String = "") {
    /** How its connections go. Just switched, the computer's words are about the other position. */
    val detail: String
        get() = when {
            folderOff -> tr("Its folder is off")
            on == (text != "Off") -> said(text)
            on -> tr("Turning on\u2026")
            else -> tr("Off")
        }

    companion object {
        fun list(text: String): List<PolicySwitch> = objects(text).map {
            PolicySwitch(it.optInt("id"), it.optString("name"), it.optBoolean("on"), it.optBoolean("folder_off"), it.optString("text"))
        }
    }
}

/** A list the core answers ("null" when it is empty). */
private fun objects(text: String): List<JSONObject> {
    if (text.isBlank() || text.trim() == "null") return emptyList()
    val a = JSONArray(text)
    return (0 until a.length()).map { a.getJSONObject(it) }
}

/** What the QR code of a computer that can be managed starts with. */
const val SNAKE_CONTROL_PREFIX = "snake-control:"

/** As snakeyPairTarget, for a computer. */
fun snakeControlTarget(text: String): String? = pairTarget(text, SNAKE_CONTROL_PREFIX)

/** Calls of the core's API that throw the core's reason when it refuses. */
class CoreCalls(val core: () -> CoreApi, private val prefix: String = "/v1") {
    /** The same calls, on that computer. */
    fun remote(id: String) = CoreCalls(core, "/v1/remote/${pathPart(id)}")

    /** path without /v1; waits for the answer, whatever it says. */
    fun raw(method: String, path: String, body: String? = null): ApiResult = core().call(method, prefix + path, body)

    /** path without /v1; the answer's text. */
    suspend fun call(method: String, path: String, body: JSONObject? = null): String = withContext(Dispatchers.IO) {
        val r = raw(method, path, body?.toString())
        if (!r.ok) throw Exception(apiError(r.body).trim().ifEmpty { tr("no answer ({0})", r.status) })
        r.body
    }
}

/** Runs a block of the model and answers its result, or why it failed. */
internal suspend fun <T> outcomeOf(block: suspend () -> T): Result<T> = try {
    Result.success(block())
} catch (e: CancellationException) {
    throw e
} catch (e: Throwable) {
    Result.failure(e)
}

internal val Throwable.reason: String get() = sentence(message ?: toString())

/**
 * The computers this device manages, and the pages opened about them. One
 * for the whole process (Snake.computers): a change on its way, a wait to
 * be ended and a VPN profile that exists nowhere else outlive the screen.
 * Main thread only.
 */
class ComputersModel(
    private val app: Application,
    private val calls: CoreCalls,
    private val scope: CoroutineScope,
    /** Gets what could not be done, to show in a dialog. */
    private val report: (Problem) -> Unit,
) {
    /** Called for another page: nothing is typed in it yet. The screen's model sets it. */
    var clearDrafts: () -> Unit = {}

    val list = MutableStateFlow<List<Computer>?>(null)
    val problem = MutableStateFlow<String?>(null)

    /** Shown once, at the bottom of the screen. */
    val message = MutableStateFlow<String?>(null)

    /** The pages opened over the list, the last one on screen. Kept here, so a rotation keeps them. */
    val pages = MutableStateFlow<List<ComputerPlace>>(emptyList())

    /** The page on screen waits for a computer to take what was typed. */
    val working = MutableStateFlow(false)

    /** Why it did not. */
    val complaint = MutableStateFlow<String?>(null)

    /** Counts the pages shown: an answer for a page that is gone is told in a dialog. */
    private var visit = 0

    fun show(places: List<ComputerPlace>) {
        visit++
        working.value = false
        complaint.value = null
        clearDrafts()
        remotes.values.forEach { it.left(places.lastOrNull()) }
        pages.value = places
    }

    fun open(place: ComputerPlace) = show(pages.value + place)

    fun back() = show(pages.value.dropLast(1))

    /** Opens an editor of a computer's settings with what was typed when its save was refused. */
    fun reopen(there: ComputerModel, editing: Editing, typed: Map<String, Any?>) {
        val id = there.computer.value.id
        val page = when (editing) {
            is Editing.OfTunnel, is Editing.OfExit -> ComputerPage.EXITS
            is Editing.OfRouter, is Editing.OfFollow -> ComputerPage.ROUTERS
            else -> ComputerPage.POLICIES
        }
        val over = when {
            editing is Editing.OfProfile -> Editing.OfProfiles
            editing is Editing.OfList || editing is Editing.OfMitmList -> Editing.OfLists
            editing is Editing.OfFolder && editing.fromSettings || editing == Editing.OfDnsLists -> Editing.OfSettings
            else -> null
        }
        show(listOfNotNull(ComputerPlace.Device(DeviceCard.ofComputer(id)), ComputerPlace.Page(id, page), over?.let { ComputerPlace.Editor(id, it) }, ComputerPlace.Editor(id, editing)))
        there.pages.drafts.restore(typed)
    }

    /** Saves what the page on screen has typed; the page closes once that is done. */
    fun saveFromPage(there: ComputerModel, what: String, change: (ServerConfig) -> ServerConfig) =
        fromPage(there, back = true) { done -> there.editServer(what, change, done) }

    /** Adds a client of a VPN server from the page on screen, which stays: it shows the profile. */
    fun addClient(there: ComputerModel, vpn: ServerVpn, name: String, host: String) =
        fromPage(there, back = false) { done -> there.addClient(vpn, name, host, done) }

    private fun fromPage(there: ComputerModel, back: Boolean, start: ((String?) -> Unit) -> Unit) {
        val mine = visit
        working.value = true
        complaint.value = null
        start { why ->
            when {
                visit != mine -> if (why != null) there.tell(why)
                why == null && back -> back()
                else -> {
                    working.value = false
                    complaint.value = why
                }
            }
        }
    }

    /** The ones a tunnel is being made to. */
    val joining = MutableStateFlow<Set<String>>(emptySet())

    /** Asks the ones that have not said yet what they are: a computer says it only when it is asked. */
    suspend fun ask() = list.value.orEmpty().filter { it.system.isEmpty() }.forEach { c ->
        outcomeOf { calls.remote(c.id).call("GET", "/status") }
    }

    private val remotes = HashMap<String, ComputerModel>()

    private val line = EditLine<List<Computer>>(
        scope,
        show = { new ->
            list.value = new
            if (new != null) {
                new.forEach { c -> remotes[c.id]?.computer?.value = c }
                // A removed computer's keys and activity are not kept.
                val gone = remotes.filter { (id, m) -> new.none { it.id == id } && !m.isWaiting }
                gone.values.forEach { it.pairing.close() }
                remotes -= gone.keys
            }
        },
        read = { Computer.list(calls.call("GET", "/computers")) },
    )

    suspend fun refresh() {
        val why = line.refresh()
        problem.value = if (list.value != null) null else why?.reason ?: problem.value
    }

    /** Whether a computer is on the list; a list that could not be read says nothing about it. */
    fun has(id: String): Boolean = list.value?.any { it.id == id } ?: true

    /** The model of a computer on the list. */
    fun model(id: String): ComputerModel? = remotes[id]?.takeIf { has(id) } ?: list.value?.firstOrNull { it.id == id }?.let { c ->
        ComputerModel(app, c, calls.remote(id), scope, this, report).also { remotes[id] = it }
    }

    /** The screen is gone for good: no computer is left open to pairing, and an answer on its way is told by the next screen. */
    fun closed() {
        remotes.values.forEach {
            it.pairing.close()
            it.pages.drafts.clear()
            it.pages.forgetRecords()
        }
        visit++
        working.value = false
    }

    /** Just paired: on the list at once. */
    fun added(c: Computer) = line.took(list.value.orEmpty().filter { it.id != c.id } + c)

    fun change(c: Computer) = line.add(
        edit = { l -> l.map { if (it.id == c.id) c else it } },
        send = {
            calls.call("PUT", "/computers/${pathPart(c.id)}", JSONObject().put("name", c.name).put("addr", c.addr))
            Computer.list(calls.call("GET", "/computers"))
        },
        done = { told(it, tr("Changing \u201c{0}\u201d", c.name)) },
    )

    fun remove(c: Computer) = line.add(
        edit = { l -> l.filter { it.id != c.id } },
        send = { Computer.list(calls.call("DELETE", "/computers/${pathPart(c.id)}")) },
        done = { told(it, tr("Removing \u201c{0}\u201d", c.name)) },
    )

    private fun told(outcome: EditLine.Outcome, what: String) {
        complaintOf(outcome, what)?.let { report(Problem(tr("Could not save"), it)) }
    }

    /** Connects to a waiting computer (address or "snake-control:" line); then the person enters its 5 icons, or compares them. */
    suspend fun join(where: String, deviceName: String): Result<PairJoin> = outcomeOf {
        PairJoin.parse(calls.call("POST", "/computers/pair", PairJoin.request(where, deviceName)))
    }

    /** The person's answer to a pairing: the computer, or why it was not paired. */
    suspend fun answer(id: String, answer: PairAnswer): Result<Computer> = outcomeOf {
        val o = JSONObject(calls.call("POST", "/computers/pair/${pathPart(id)}/answer", answer.json()))
        if (o.has("error")) throw Exception(o.optString("error"))
        Computer.from(o)
    }
}

/** A page about routers and computers. id: the computer; draft: what a refused save had typed. */
sealed interface ComputerPlace {
    data class Add(val atOnce: String? = null) : ComputerPlace
    data class Edit(val computer: Computer) : ComputerPlace

    /** A router or computer; card: one of its DeviceCard.ids. */
    data class Device(val card: String) : ComputerPlace {
        /**
         * What it was found by the last time: a part of the device can go
         * while another page is over this one. Not part of what is compared.
         */
        var ids: List<String> = listOf(card)
    }

    /** An editor of this phone's own settings, opened from a device's page. */
    data class Own(val editing: Editing) : ComputerPlace
    data class Server(val id: String) : ComputerPlace
    /** draft: what the page starts with; first: what it held before anything was typed. */
    data class Settings(val id: String, val draft: ServerSettings, val first: ServerSettings = draft) : ComputerPlace
    data class Pair(val id: String) : ComputerPlace
    data class Invite(val id: String) : ComputerPlace
    data class Gateway(val id: String) : ComputerPlace
    data class Client(val id: String, val vpn: ServerVpn) : ComputerPlace

    /** One of the pages this phone has for itself too. */
    data class Page(val id: String, val page: ComputerPage) : ComputerPlace

    /** An editor of its settings. */
    data class Editor(val id: String, val editing: Editing) : ComputerPlace
}

enum class ComputerPage(private val words: String) {
    POLICIES(mark("Policies")), EXITS(mark("Exits")), ROUTERS(mark("Routers")), ACTIVITY(mark("Activity"));

    val title: String get() = tr(words)
}

private fun complaintOf(outcome: EditLine.Outcome, what: String): String? = when (outcome) {
    EditLine.Outcome.Made, is EditLine.Outcome.Trouble -> null
    is EditLine.Outcome.Refused -> tr("{0} was undone. {1}", what, outcome.why.reason)
    is EditLine.Outcome.Unknown -> tr("{0} may not have worked. {1}", what, outcome.why.reason)
}

/** A VPN app's client being added (no profile yet), or its profile until the person is done with it. */
data class NewClient(val vpn: ServerVpn, val profile: VpnProfile? = null, /** To a file: nothing is lost any more. */ val saved: Boolean = false)

/**
 * One of them. A Wi-Fi may lose a call: what is known stays on screen
 * while a few readings in a row do not come back. Main thread only.
 */
class ComputerModel(
    app: Application,
    computer: Computer,
    internal val calls: CoreCalls,
    internal val scope: CoroutineScope,
    internal val owner: ComputersModel,
    private val report: (Problem) -> Unit,
) {
    val computer = MutableStateFlow(computer)

    /** Its state as pages has it; null: not known. */
    val status = MutableStateFlow<Status?>(null)

    /** The model behind the pages that this phone has for itself too: its state, settings and activity. */
    val pages = AppModel(app, this)

    /** Why the computer cannot be reached. */
    val problem = MutableStateFlow<String?>(null)

    /** Why its settings, not read yet, cannot be. */
    val settingsProblem = MutableStateFlow<String?>(null)

    /** The switches of an older Snake, which lets others change nothing else of its policies. */
    val policies = MutableStateFlow<List<PolicySwitch>?>(null)
    val server = MutableStateFlow<ServerView?>(null)
    val serverProblem = MutableStateFlow<String?>(null)

    /** Its profile exists nowhere else. */
    val newClient = MutableStateFlow<NewClient?>(null)

    private var misses = 0

    /** The computer inside a sentence. */
    val here: String get() = "\u201c${computer.value.name}\u201d"

    private val policyLine = EditLine(scope, { policies.value = it }, { PolicySwitch.list(calls.call("GET", "/policies")) }, PATIENCE)
    private val serverLine = EditLine(scope, { server.value = it }, { ServerView.parse(calls.call("GET", "/server")) }, PATIENCE)

    fun tell(text: String, again: (() -> Unit)? = null) =
        report(Problem(tr("On {0}", here), text, again = again, canAgain = { owner.has(computer.value.id) }))

    /** Changes it has not answered yet, or a profile that exists nowhere else. */
    val isWaiting: Boolean get() = pages.isSaving || policyLine.busy || serverLine.busy || newClient.value != null

    /** Another page than its own ones may be on screen now: nothing is typed in it, and its activity is not kept. */
    internal fun left(now: ComputerPlace?) {
        pages.drafts.clear()
        if (now != ComputerPlace.Page(computer.value.id, ComputerPage.ACTIVITY)) pages.forgetRecords()
    }

    /** Reads its state, and what the page on screen shows of it besides. */
    suspend fun refresh(settings: Boolean = false, activity: Boolean = false) {
        val line = pages.statusLine
        val mark = line.mark()
        // Taken now: leaving the page while the answers below are on their way makes it void.
        val round = if (activity) pages.recordsRound() else 0L
        val s = outcomeOf { Status.parse(calls.call("GET", "/status")) }.getOrElse {
            if (!line.failed(mark)) return
            problem.value = it.reason
            if (++misses > PATIENCE) {
                pages.status.value = Status()
                status.value = null
                policies.value = null
                pages.forgetRecords()
            }
            return
        }
        line.take(mark, s)
        if (!line.isNewestReading(mark)) return
        problem.value = null
        misses = 0
        if (s.configRevision == null) {
            if (s.running) policyLine.refresh()
            return
        }
        policies.value = null
        if (settings || activity) {
            val why = outcomeOf { withContext(Dispatchers.IO) { pages.readSettings(s.configRevision) } }
            settingsProblem.value = why.fold({ it?.let(::sentence) }, { it.reason })
        }
        if (activity) outcomeOf { withContext(Dispatchers.IO) { pages.readRecords(round) } }
    }

    fun switchPolicy(p: PolicySwitch, on: Boolean) = policyLine.add(
        edit = { l -> l.map { if (it.id == p.id) it.copy(on = on) else it } },
        send = { PolicySwitch.list(calls.call("POST", "/policies/${p.id}", JSONObject().put("on", on))) },
        done = { o -> complaintOf(o, tr("Turning \u201c{0}\u201d {1}", p.name, if (on) tr("on") else tr("off")))?.let { tell(it) } },
    )

    // Its server

    suspend fun refreshServer() {
        val trouble = serverLine.refresh()
        serverProblem.value = when {
            server.value != null -> null
            trouble == null -> serverProblem.value
            // The status says so in a moment.
            trouble.message.orEmpty().contains("routing is stopped", ignoreCase = true) -> null
            else -> trouble.reason
        }
    }

    /**
     * Shows a change of the server at once and saves it on top of what
     * the computer has then: its helper changes the setup by itself too
     * (a device that pairs is added). Where it did so in between, the
     * change is made again on the newer setup. done hears the complaint; null:
     * saved. Saved without starting is no complaint: the part that has
     * the trouble says so on the page for as long as it lasts.
     */
    fun editServer(what: String, change: (ServerConfig) -> ServerConfig, done: (String?) -> Unit) = serverLine.add(
        edit = { v -> v.copy(config = change(v.config ?: ServerConfig())) },
        send = { saveServer(change) },
        done = { done(complaintOf(it, what)) },
    )

    private suspend fun saveServer(change: (ServerConfig) -> ServerConfig): ServerView {
        var left = TRIES
        while (true) {
            left--
            val from = ServerView.parse(calls.call("GET", "/server"))
            val path = "/server" + (from.revision?.let { "?revision=" + pathPart(it) } ?: "")
            val answer = outcomeOf { calls.call("PUT", path, change(from.config ?: ServerConfig()).toJson()) }
            if (left > 0 && answer.exceptionOrNull()?.message.orEmpty().contains("settings changed meanwhile")) continue
            return ServerView.parse(answer.getOrThrow())
        }
    }

    /** again: opens the editor with what was typed. */
    fun changeServer(what: String, again: (() -> Unit)? = null, change: (ServerConfig) -> ServerConfig) =
        editServer(what, change) { why -> if (why != null) tell(why, again) }

    fun removeClient(c: VpnClient) = serverLine.add(
        edit = { v -> v.copy(config = v.config?.without(c)) },
        send = { ServerView.parse(calls.call("DELETE", "/server/${c.vpn.key}/clients/${pathPart(c.name)}")) },
        done = { o -> complaintOf(o, tr("Removing \u201c{0}\u201d", c.name))?.let { tell(it) } },
    )

    /**
     * Adds a client of the OpenVPN or the WireGuard server. In the
     * model's scope: the answer holds the only copy of the profile, which
     * stays in newClient until the person is done with it. done hears
     * the complaint; null: added.
     */
    fun addClient(vpn: ServerVpn, name: String, host: String, done: (String?) -> Unit) {
        if (newClient.value != null) return
        newClient.value = NewClient(vpn)
        fun ServerConfig?.has() = this?.clients(vpn)?.any { it.name.equals(name, ignoreCase = true) } == true
        val was = server.value?.config.has()
        scope.launch {
            outcomeOf {
                val o = JSONObject(calls.call("POST", "/server/${vpn.key}/clients", JSONObject().put("name", name).put("host", host)))
                VpnProfile(vpn, o.optString("name"), o.optString("profile"))
            }.onSuccess {
                newClient.value = NewClient(vpn, it)
                done(null)
            }.onFailure {
                // Its answer may be what got lost, and the profile with it.
                val now = outcomeOf { ServerView.parse(calls.call("GET", "/server")) }.getOrNull()
                newClient.value = null
                val what = when {
                    was || (now != null && !now.config.has()) -> tr("\u201c{0}\u201d was not added.", name)
                    now != null -> tr("\u201c{0}\u201d was added, but its profile did not arrive. Remove it and add it again.", name)
                    else -> tr("\u201c{0}\u201d may have been added, but its profile did not arrive. If it is on the list, remove it and add it again.", name)
                }
                done("$what ${it.reason}")
            }
            refreshServer()
        }
    }

    /** The computer waiting for a device to pair with its server. */
    val pairing = PairWait(calls, scope, "/server/pair") { refreshServer() }

    private companion object {
        const val PATIENCE = 2

        /** How often a change of the server is made at most while its setup changes under it. */
        const val TRIES = 4
    }
}

/**
 * One wait for a device, from the page's opening to its closing: of a
 * computer's server, or of this phone that hands over its key. path: the
 * calls about it. failed: what came of it when it ended without a device.
 */
class PairWait(private val calls: CoreCalls, private val scope: CoroutineScope, private val path: String, private val failed: () -> String = { tr("Not paired. ") }, private val paired: suspend () -> Unit) {
    val state = MutableStateFlow<ServerPairing?>(null)
    val complaint = MutableStateFlow<String?>(null)

    /** The person chose to compare the icons of an older device. */
    val comparing = MutableStateFlow(false)

    /** Those icons match, until the computer's state says so too. */
    val matched = MutableStateFlow(false)

    /** The wait that counts (0: none); an older one ends itself. */
    private var round = 0
    private var rounds = 0

    /** The page shows: starts waiting, unless a rotation only made the page again. */
    fun open() {
        if (round == 0) again()
    }

    fun again() {
        state.value = null
        complaint.value = null
        comparing.value = false
        matched.value = false
        round = ++rounds
        val mine = round
        scope.launch { run(mine) }
    }

    /** The page is gone: the computer is not left open to pairing. */
    fun close() {
        round = 0
    }

    private suspend fun run(mine: Int) {
        fun going() = round == mine && complaint.value == null
        // Also when the page closes meanwhile: a wait that starts then must
        // be stopped again, which needs its id.
        val first = outcomeOf { ServerPairing.parse(calls.call("POST", path, JSONObject().put("name", "").put("colors", true))) }.getOrElse {
            if (going()) stop(it.reason)
            return
        }
        if (going()) state.value = first
        var over = false
        // Looks in a row that did not reach the computer.
        var misses = 0
        while (!over && going()) {
            delay(1000)
            if (!going()) break
            val look = outcomeOf { ServerPairing.parse(calls.call("GET", path)) }
            if (!going()) break
            look.onSuccess { p ->
                misses = 0
                over = p.isOver || p.id != first.id
                when {
                    p.id != first.id -> stop(tr("Pairing was started somewhere else."))
                    p.state == ServerPairing.DONE -> {
                        state.value = p
                        paired()
                    }
                    p.isOver -> stop(said(p.error).ifEmpty { tr("Pairing was stopped.") })
                    else -> state.value = p
                }
            }.onFailure { if (++misses > 3) stop(it.reason) }
        }
        if (!over) outcomeOf { calls.call("POST", "$path/${pathPart(first.id)}/cancel") }
    }

    private fun stop(why: String) {
        if (complaint.value == null) complaint.value = failed() + sentence(why).controlsShown()
    }

    /** The answer to icons that are compared; entered ones need none here. */
    fun answer(match: Boolean) {
        val p = state.value ?: return
        val mine = round
        // At once; the computer's state follows.
        if (match) matched.value = true else stop(tr("The icons differed, so nothing was shared."))
        scope.launch {
            outcomeOf { calls.call("POST", "$path/${pathPart(p.id)}/answer", (if (match) PairAnswer.Match else PairAnswer.Stop).json()) }
                // It may have arrived there all the same: the next look says
                // so, and until then it can be given again.
                .onFailure { if (match && round == mine) matched.value = false }
        }
    }
}
