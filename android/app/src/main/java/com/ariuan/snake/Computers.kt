package com.ariuan.snake

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

// Managing Snake on computers from this phone (snake-core
// daemon/control.go and daemon/computers.go). Both are on one network and
// were paired by icons. The core keeps the keys and makes the calls:
// /v1/remote/{id}/… is the call /v1/… on that computer. A phone only
// manages; nothing manages it.

/** A computer this device may manage; addr is host:port. */
data class Computer(val id: String, val name: String, val addr: String) {
    companion object {
        fun from(o: JSONObject) = Computer(o.optString("id"), o.optString("name"), o.optString("addr"))

        fun list(text: String): List<Computer> = objects(text).map(::from)
    }
}

/** A policy's switch on a computer, as it counts now (the running profile's). */
data class PolicySwitch(val id: Int, val name: String, val on: Boolean, val folderOff: Boolean = false, val text: String = "") {
    /** How its connections go. Just switched, the computer's words are about the other position. */
    val detail: String
        get() = when {
            folderOff -> "Its folder is off"
            on == (text != "Off") -> text
            on -> "Turning on\u2026"
            else -> "Off"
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

/** One text as a part of a path. */
internal fun pathPart(text: String): String = java.net.URLEncoder.encode(text, "UTF-8").replace("+", "%20")

/** Calls of the core's API that throw the core's reason when it refuses. */
class CoreCalls(private val core: () -> CoreApi, private val prefix: String = "/v1") {
    /** The same calls, on that computer. */
    fun remote(id: String) = CoreCalls(core, "/v1/remote/${pathPart(id)}")

    /** path without /v1; the answer's text. */
    suspend fun call(method: String, path: String, body: JSONObject? = null): String = withContext(Dispatchers.IO) {
        val r = core().call(method, prefix + path, body?.toString())
        if (!r.ok) throw Exception(apiError(r.body).trim().ifEmpty { "no answer (${r.status})" })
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
    private val calls: CoreCalls,
    private val scope: CoroutineScope,
    /** Gets what could not be done, to show in a dialog. */
    private val report: (Problem) -> Unit,
) {
    /** Called for another page: nothing is typed in it yet. The screen's model sets it. */
    var clearDrafts: () -> Unit = {}

    val list = MutableStateFlow<List<Computer>?>(null)
    val problem = MutableStateFlow<String?>(null)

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
        pages.value = places
    }

    fun open(place: ComputerPlace) = show(pages.value + place)

    fun back() = show(pages.value.dropLast(1))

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

    private val remotes = HashMap<String, ComputerModel>()

    private val line = EditLine<List<Computer>>(
        scope,
        show = { new ->
            list.value = new
            new?.forEach { c -> remotes[c.id]?.computer?.value = c }
        },
        read = { Computer.list(calls.call("GET", "/computers")) },
    )

    suspend fun refresh() {
        val why = line.refresh()
        problem.value = if (list.value != null) null else why?.reason ?: problem.value
    }

    /** The model of a computer on the list. */
    fun model(id: String): ComputerModel? = remotes[id] ?: list.value?.firstOrNull { it.id == id }?.let { c ->
        ComputerModel(c, calls.remote(id), scope, report).also { remotes[id] = it }
    }

    /** The screen is gone for good: no computer is left open to pairing, and an answer on its way is told by the next screen. */
    fun closed() {
        remotes.values.forEach { it.pairing.close() }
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
        done = { told(it, "Changing \u201c${c.name}\u201d") },
    )

    fun remove(c: Computer) = line.add(
        edit = { l -> l.filter { it.id != c.id } },
        send = { Computer.list(calls.call("DELETE", "/computers/${pathPart(c.id)}")) },
        done = { told(it, "Removing \u201c${c.name}\u201d") },
    )

    private fun told(outcome: EditLine.Outcome, what: String) {
        complaintOf(outcome, what)?.let { report(Problem("Could not save", it)) }
    }

    /** Connects to a waiting computer (address or "snake-control:" line); answers the 7 icons to compare. */
    suspend fun join(where: String, deviceName: String): Result<PairJoin> = outcomeOf {
        PairJoin.parse(calls.call("POST", "/computers/pair", JSONObject().put("where", where).put("name", deviceName)))
    }

    /** The person's answer to the icons: the computer, or why it was not paired. */
    suspend fun answer(id: String, match: Boolean): Result<Computer> = outcomeOf {
        val o = JSONObject(calls.call("POST", "/computers/pair/${pathPart(id)}/answer", JSONObject().put("match", match)))
        if (o.has("error")) throw Exception(o.optString("error"))
        Computer.from(o)
    }
}

/** A page about computers. id: the computer; draft: what a refused save had typed. */
sealed interface ComputerPlace {
    data class Add(val atOnce: String? = null) : ComputerPlace
    data class Edit(val computer: Computer) : ComputerPlace
    data class Of(val id: String) : ComputerPlace
    data class Server(val id: String) : ComputerPlace
    data class Settings(val id: String, val draft: ServerSettings) : ComputerPlace
    data class Pair(val id: String) : ComputerPlace
    data class Invite(val id: String) : ComputerPlace
    data class Gateway(val id: String) : ComputerPlace
    data class Client(val id: String, val vpn: ServerVpn) : ComputerPlace
}

private fun complaintOf(outcome: EditLine.Outcome, what: String): String? = when (outcome) {
    EditLine.Outcome.Made, is EditLine.Outcome.Trouble -> null
    is EditLine.Outcome.Refused -> "$what was undone. ${outcome.why.reason}"
    is EditLine.Outcome.Unknown -> "$what may not have worked. ${outcome.why.reason}"
}

/** A VPN app's client being added (no profile yet), or its profile until the person is done with it. */
data class NewClient(val vpn: ServerVpn, val profile: VpnProfile? = null, /** To a file: nothing is lost any more. */ val saved: Boolean = false)

/**
 * One of them. A Wi-Fi may lose a call: what is known stays on screen
 * while a few readings in a row do not come back. Main thread only.
 */
class ComputerModel(computer: Computer, private val calls: CoreCalls, private val scope: CoroutineScope, private val report: (Problem) -> Unit) {
    val computer = MutableStateFlow(computer)
    val status = MutableStateFlow<Status?>(null)

    /** Why the computer cannot be reached. */
    val problem = MutableStateFlow<String?>(null)
    val policies = MutableStateFlow<List<PolicySwitch>?>(null)
    val server = MutableStateFlow<ServerView?>(null)
    val serverProblem = MutableStateFlow<String?>(null)

    /** Its profile exists nowhere else. */
    val newClient = MutableStateFlow<NewClient?>(null)

    private var misses = 0

    /** Pause, resume and restarts go out one after another. */
    private val turn = Mutex()

    /** The computer inside a sentence. */
    val here: String get() = "\u201c${computer.value.name}\u201d"

    /** Before the first answer the status is not known, which the line shows as this. */
    private val statusLine = StatusLine(
        shown = { status.value ?: UNKNOWN },
        show = { s: Status -> if (s !== UNKNOWN) status.value = s },
        reread = { scope.launch { refresh() } },
    )
    private val policyLine = EditLine(scope, { policies.value = it }, { PolicySwitch.list(calls.call("GET", "/policies")) }, PATIENCE)
    private val serverLine = EditLine(scope, { server.value = it }, { ServerView.parse(calls.call("GET", "/server")) }, PATIENCE)

    fun tell(text: String, again: (() -> Unit)? = null) = report(Problem("On $here", text, again = again))

    suspend fun refresh() {
        val mark = statusLine.mark()
        val s = outcomeOf { Status.parse(calls.call("GET", "/status")) }
        s.onSuccess {
            statusLine.take(mark, it)
            if (!statusLine.isNewestReading(mark)) return
            problem.value = null
            misses = 0
            policyLine.refresh()
        }.onFailure {
            if (!statusLine.failed(mark)) return
            problem.value = it.reason
            if (++misses > PATIENCE) {
                status.value = null
                policies.value = null
            }
        }
    }

    /** An action, shown at once; a refusal takes it back with a message. */
    private fun act(guess: (Status) -> Status, failed: String, path: String, body: JSONObject? = null) {
        val mark = statusLine.begin(guess)
        scope.launch {
            turn.withLock {
                outcomeOf { Status.parse(calls.call("POST", path, body)) }
                    .onSuccess { statusLine.took(mark, it) }
                    .onFailure {
                        statusLine.refused(mark)
                        tell("$failed ${it.reason}")
                    }
            }
        }
    }

    /** 0 minutes: until resumed. */
    fun pause(minutes: Int) {
        val until = if (minutes == 0) "" else java.time.Instant.now().plusSeconds(minutes * 60L).toString()
        act({ it.copy(paused = Paused(until)) }, "Could not pause.", "/pause", JSONObject().put("minutes", minutes))
    }

    fun resume() = act({ it.copy(paused = null) }, "Could not resume.", "/resume")

    fun restartTunnel(id: String, name: String) = act(
        { s -> s.copy(tunnels = s.tunnels.map { if (it.id == id) it.copy(error = "restarting", lastHandshake = "") else it }) },
        "Could not restart \u201c$name\u201d.", "/tunnels/${pathPart(id)}/restart",
    )

    fun switchPolicy(p: PolicySwitch, on: Boolean) = policyLine.add(
        edit = { l -> l.map { if (it.id == p.id) it.copy(on = on) else it } },
        send = { PolicySwitch.list(calls.call("POST", "/policies/${p.id}", JSONObject().put("on", on))) },
        done = { o -> complaintOf(o, "Turning \u201c${p.name}\u201d ${if (on) "on" else "off"}")?.let { tell(it) } },
    )

    // Its server

    suspend fun refreshServer() {
        val why = serverLine.refresh()?.reason
        serverProblem.value = when {
            server.value != null -> null
            why == null -> serverProblem.value
            // The status says so in a moment.
            why.contains("routing is stopped", ignoreCase = true) -> null
            else -> why
        }
    }

    /**
     * Shows a change of the server at once and saves it on top of what
     * the computer has then: its helper changes the setup by itself too
     * (a device that pairs is added). done hears the complaint; null:
     * saved. Saved without starting is no complaint: the part that has
     * the trouble says so on the page for as long as it lasts.
     */
    fun editServer(what: String, change: (ServerConfig) -> ServerConfig, done: (String?) -> Unit) = serverLine.add(
        edit = { v -> v.copy(config = change(v.config ?: ServerConfig())) },
        send = {
            val has = ServerView.parse(calls.call("GET", "/server")).config ?: ServerConfig()
            ServerView.parse(calls.call("PUT", "/server", change(has).toJson()))
        },
        done = { done(complaintOf(it, what)) },
    )

    /** again: opens the editor with what was typed. */
    fun changeServer(what: String, again: (() -> Unit)? = null, change: (ServerConfig) -> ServerConfig) =
        editServer(what, change) { why -> if (why != null) tell(why, again) }

    fun removeClient(c: VpnClient) = serverLine.add(
        edit = { v -> v.copy(config = v.config?.without(c)) },
        send = { ServerView.parse(calls.call("DELETE", "/server/${c.vpn.key}/clients/${pathPart(c.name)}")) },
        done = { o -> complaintOf(o, "Removing \u201c${c.name}\u201d")?.let { tell(it) } },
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
                    was || (now != null && !now.config.has()) -> "\u201c$name\u201d was not added."
                    now != null -> "\u201c$name\u201d was added, but its profile did not arrive. Remove it and add it again."
                    else -> "\u201c$name\u201d may have been added, but its profile did not arrive. If it is on the list, remove it and add it again."
                }
                done("$what ${it.reason}")
            }
            refreshServer()
        }
    }

    /** The computer waiting for a device to pair with its server. */
    val pairing = PairWait(calls, scope) { refreshServer() }

    private companion object {
        const val PATIENCE = 2
        val UNKNOWN = Status()
    }
}

/** One wait of a computer's server for a device, from the page's opening to its closing. */
class PairWait(private val calls: CoreCalls, private val scope: CoroutineScope, private val paired: suspend () -> Unit) {
    val state = MutableStateFlow<ServerPairing?>(null)
    val complaint = MutableStateFlow<String?>(null)

    /** The person's answer, until the computer's state has it too. */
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
        val first = outcomeOf { ServerPairing.parse(calls.call("POST", "/server/pair", JSONObject().put("name", ""))) }.getOrElse {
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
            val look = outcomeOf { ServerPairing.parse(calls.call("GET", "/server/pair")) }
            if (!going()) break
            look.onSuccess { p ->
                misses = 0
                over = p.isOver || p.id != first.id
                when {
                    p.id != first.id -> stop("Pairing was started somewhere else.")
                    p.state == ServerPairing.DONE -> {
                        state.value = p
                        paired()
                    }
                    p.isOver -> stop(p.error.ifEmpty { "Pairing was stopped." })
                    else -> state.value = p
                }
            }.onFailure { if (++misses > 3) stop(it.reason) }
        }
        if (!over) outcomeOf { calls.call("POST", "/server/pair/${pathPart(first.id)}/cancel") }
    }

    private fun stop(why: String) {
        if (complaint.value == null) complaint.value = "Not paired. " + sentence(why)
    }

    fun answer(match: Boolean) {
        val p = state.value ?: return
        val mine = round
        // At once; the computer's state follows.
        if (match) matched.value = true else stop("The icons differed, so nothing was shared.")
        scope.launch {
            outcomeOf { calls.call("POST", "/server/pair/${pathPart(p.id)}/answer", JSONObject().put("match", match)) }
                // It may have arrived there all the same: the next look says
                // so, and until then it can be given again.
                .onFailure { if (match && round == mine) matched.value = false }
        }
    }
}
