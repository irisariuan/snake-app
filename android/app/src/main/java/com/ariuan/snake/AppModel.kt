package com.ariuan.snake

import android.app.Application
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.drawable.Drawable
import android.net.Uri
import android.provider.DocumentsContract
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.compose.runtime.MutableState
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap

/**
 * What the screens show: the core's state, read through its local API.
 * there: not this phone's, but that of a computer this phone manages. Its
 * calls then go to that computer, and it is no screen's model: it lives in
 * its ComputerModel.
 */
class AppModel(app: Application, val there: ComputerModel?) : AndroidViewModel(app) {
    /** This phone's: what the screen's ViewModelProvider makes. */
    constructor(app: Application) : this(app, null)

    /** Of a computer: with the process, as a change on its way there must arrive. */
    val scope: CoroutineScope = there?.scope ?: viewModelScope
    private val calls: CoreCalls = there?.calls ?: CoreCalls({ Snake.core(getApplication()) })

    /** The device this is about, inside a sentence. */
    val here: String get() = there?.here ?: tr("this device")

    /** The title of one of its pages. */
    fun title(page: String): String = there?.let { tr("{0} on {1}", page, it.computer.value.name) } ?: page

    /** Where a page of it is. */
    fun page(name: String): String = there?.let { tr("{0} page of {1}", name, it.here) } ?: tr("{0} page", name)

    val status = MutableStateFlow(Status())
    val config = MutableStateFlow(Config())
    val records = MutableStateFlow<List<Record>>(emptyList())

    /** The records were read once: an empty list then means that there are none. */
    val recordsRead = MutableStateFlow(false)

    /** Why the activity could not be read the last time; null: it was. */
    val activityProblem = MutableStateFlow<String?>(null)

    /** The configuration was read at least once. */
    val loaded = MutableStateFlow(false)

    /** Shown once, at the bottom of the screen. */
    val message: MutableStateFlow<String?> = there?.owner?.message ?: MutableStateFlow(null)

    /**
     * The open editor's unsaved input. Kept here, not in the composition,
     * so that rotating the phone or another configuration change, which
     * makes the activity again, does not lose what was typed.
     */
    val drafts = com.ariuan.snake.ui.Drafts()

    /** A tunnel was added with no form left to open it. In a dialog when the next screen has to say so. */
    private fun tellAdded(name: String) {
        val text = tr("Added \u201c{0}\u201d. Its page shows the pin for the server's owner.", name)
        val on = if (there != null) this else Snake.screen
        if (on != null) on.message.value = text else tellLater(Problem(name, text))
    }

    /** Shows a problem on the screen there is, or on the next one. */
    private fun tellLater(p: Problem) {
        if (there != null || Snake.screen === this) report(p) else Snake.computerProblems.trySend(p)
    }

    /** The dialog on screen; more wait in line (a second refusal does not replace the first). */
    val problem = MutableStateFlow<Problem?>(null)
    private val waitingProblems = java.util.concurrent.ConcurrentLinkedQueue<Problem>()

    /** Shows a problem, after the ones already shown or waiting. */
    fun report(p: Problem) {
        if (there != null) {
            val again = p.edit?.let { e -> { there.owner.reopen(there, e, p.typed) } }
            return there.tell(tr("{0}. {1}", p.title, p.text), again)
        }
        synchronized(waitingProblems) {
            if (problem.value == null) problem.value = p else waitingProblems.add(p)
        }
    }

    /** The shown problem was read: the next one in line comes up. */
    fun dismissProblem() {
        synchronized(waitingProblems) { problem.value = waitingProblems.poll() }
    }

    /** Files and downloads that are being read into rule lists. */
    val lists = RuleListWork(this)

    /** The same for MITM rule lists, and the looks at their addresses. */
    val mitmLists = MitmListWork(this)

    val demo: Boolean get() = there == null && calls.core().demo

    /** Other computers with Snake that this phone manages. */
    val computers: ComputersModel get() = there?.owner ?: Snake.computers(getApplication())

    /** This phone's sync with other devices; a computer syncs by itself. */
    val sync: SyncModel? = if (there == null) Snake.sync(app) else null

    /** The Sync page is offered. */
    val showsSync: Boolean get() = sync != null && (SHOWS_SYNC || demo)
    private val clearDrafts: () -> Unit = { drafts.clear() }

    init {
        if (there == null) {
            Snake.screen = this
            computers.clearDrafts = clearDrafts
            scope.launch { for (p in Snake.computerProblems) report(p) }
        }
    }

    override fun onCleared() {
        if (Snake.screen === this) Snake.screen = null
        // Unless a new screen is there already.
        if (there != null || computers.clearDrafts !== clearDrafts) return
        computers.clearDrafts = {}
        computers.closed()
    }

    private val labels = ConcurrentHashMap<String, String>()
    private val icons = ConcurrentHashMap<String, Drawable>()

    /** What went wrong the last time the state was read: told once, not every two seconds. */
    private val refreshTrouble = Trouble()

    /** Reads this phone's state again. Called every two seconds while the app is on screen. */
    suspend fun refresh(): Unit = withContext(Dispatchers.IO) {
        // Not over an action's result that is newer than the reading, or
        // still on its way, nor over a newer reading (see StatusLine):
        // rounds overlap (the regular one, a reread after an answer).
        val asked = statusLine.mark()
        // Before the settings are there to be changed: a save must know whether this phone syncs.
        val replaced = withContext(Dispatchers.Main) {
            sync?.replacedByNow().orEmpty().also { sync?.refresh() }
        }
        val why = try {
            val s = calls.raw("GET", "/status")
            val now = if (s.ok) Status.parse(s.body) else null
            if (now != null) statusLine.take(asked, now)
            readSettings(if (now != null) now.configRevision ?: sync?.known?.revision else revisions.newest(config.value.revision))
        } catch (e: Throwable) {
            e.message ?: e.toString()
        }
        // An older round's word (a failure, or that all went well) does
        // not replace a newer round's.
        // In one step, so a newer round cannot slip in between.
        val tell = synchronized(refreshTrouble) {
            val newest = if (why != null) statusLine.failed(asked) else statusLine.isNewestReading(asked)
            if (newest) refreshTrouble.round(why) else null
        }
        if (tell != null) message.value = sentence(tell)
        if (why == null) withContext(Dispatchers.Main) {
            // With a save in line they were not read.
            if (!saves.busy) sync?.settingsRead(replaced)
            useExits()
            mitmLists.lookIfDue()
        }
    }

    /**
     * Reads the settings when they are not known yet or were changed
     * there: revision is the state's. This phone's core has none while it is
     * stopped, and the settings read then have none either, unless it syncs:
     * it may have changed a followed router's policies just before it stopped.
     * Answers why it failed. Waits for the core.
     */
    fun readSettings(revision: String?): String? {
        if (loaded.value && !reread && revisions.newest(config.value.revision) == revision) return null
        // Not over a change that is newer than the reading (a save in
        // line, or one made while the core was asked): then the next
        // round reads again.
        val mark = saves.mark() ?: return null
        val c = calls.raw("GET", "/config")
        if (!c.ok) return apiError(c.body)
        if (saves.showRead(mark, parsed(c.body))) {
            reread = false
            loaded.value = true
        }
        return null
    }

    /**
     * Once: this phone's own settings go by exits from now on. The core makes
     * them of what the policies said themselves. A refusal leaves all as it
     * was, and the Exits page offers it again.
     */
    private fun useExits() {
        if (there != null || triedExits || !loaded.value || config.value.useExits || saves.busy) return
        triedExits = true
        saveThen(config.value.copy(useExits = true), null, quiet = true) { _, _ -> }
    }

    private var triedExits = false

    private fun parsed(text: String): Config = (if (there == null) Config.parse(text) else Config.answer(text)).adoptProfileSwitches()

    /** The number of a round that is to read the activity; forgetRecords makes it void. */
    fun recordsRound(): Long = synchronized(recordsLock) { ++recordsAsked }

    /** Reads this phone's activity: up to 500 connections, so only while the Activity tab shows. */
    suspend fun readActivity(): Unit = withContext(Dispatchers.IO) { readRecords() }

    /** Reads the activity, or why it cannot be read. Waits for the core. */
    fun readRecords(round: Long = recordsRound()) {
        var why: String? = null
        val list = try {
            val r = calls.raw("GET", "/records")
            if (r.ok) {
                Record.parseList(r.body).sortedByDescending { it.time }
            } else {
                why = apiError(r.body)
                null
            }
        } catch (e: Exception) {
            why = e.message ?: e.toString()
            null
        }
        // Numbered as asked: the answer of a slower, older round does
        // not replace that of a newer one.
        synchronized(recordsLock) {
            if (round <= recordsShown) return
            recordsShown = round
            activityProblem.value = why?.let(::sentence)
            if (list != null) {
                records.value = list
                recordsRead.value = true
            }
        }
    }

    /** What a computer's apps connected to is not kept once the page is left, nor shown when it still comes. */
    fun forgetRecords() = synchronized(recordsLock) {
        recordsShown = recordsAsked
        records.value = emptyList()
        recordsRead.value = false
        activityProblem.value = null
    }

    /** Rounds of refresh that asked for the records, and the newest of them whose records are shown (both under recordsLock). */
    private val recordsLock = Any()
    private var recordsAsked = 0L
    private var recordsShown = 0L

    /** Tunnels being restarted: shown as "Restarting…" at once, until the core answers. */
    val restarting = MutableStateFlow<Set<String>>(emptySet())

    /**
     * Restarts one tunnel: its connection is dropped and made again.
     * The list says "Restarting…" at once; a refusal says why.
     */
    fun restartTunnel(id: String, name: String) {
        if (id in restarting.value) return
        // Shown at once; the core then reports "restarting" itself until the tunnel is back.
        restarting.value = restarting.value + id
        scope.launch {
            val why = inTurn {
                try {
                    val sent = statusLine.mark()
                    val r = calls.raw("POST", restartPath(id).removePrefix("/v1"))
                    if (r.ok) {
                        runCatching { Status.parse(r.body) }.getOrNull()?.takeIf { it.version.isNotEmpty() }
                            ?.let { statusLine.answer(sent, it) }
                        null
                    } else if (r.status == 409) {
                        // Not running: no policy uses it, it is switched off, or Snake is stopping.
                        apiError(r.body).trim().ifEmpty { tr("this tunnel is not running") }
                    } else if (r.status == 404 && !r.body.trimStart().startsWith("{")) {
                        // A plain "404 page not found": the route does not exist in this core.
                        tr("this version of {0} cannot restart a tunnel yet", if (there == null) tr("the app's core") else tr("Snake there"))
                    } else {
                        apiError(r.body)
                    }
                } catch (e: Throwable) {
                    e.message ?: e.toString()
                }
            }
            restarting.value = restarting.value - id
            if (why != null) report(Problem(tr("Could not restart \u201c{0}\u201d", name), sentence(why)))
        }
    }

    /** The tunnels being checked now: their rows say "Checking…". */
    val checking = MutableStateFlow<Set<String>>(emptySet())

    /**
     * Asks through a tunnel whether it answers and where it comes out;
     * its row then says what was found. It can take a while, so it does
     * not wait for its turn, nor do others for it.
     */
    fun checkTunnel(id: String, name: String) {
        if (id in checking.value) return
        checking.value = checking.value + id
        scope.launch {
            val why = try {
                val r = withContext(Dispatchers.IO) { calls.raw("POST", checkPath(id).removePrefix("/v1")) }
                when {
                    r.ok -> null
                    // A plain "404 page not found": the route does not exist there.
                    r.status == 404 && !r.body.trimStart().startsWith("{") ->
                        tr("the running helper is older and cannot check a tunnel; update Snake there")
                    else -> apiError(r.body)
                }
            } catch (e: Throwable) {
                e.message ?: e.toString()
            }
            // A computer's own round: it reads no more than the page on screen shows.
            if (why == null) there?.refresh() ?: refresh()
            checking.value = checking.value - id
            if (why != null) report(Problem(tr("Could not check \u201c{0}\u201d", name), sentence(why)))
        }
    }

    /**
     * Which of the core's answers may replace the state on screen: none
     * while an action (pause, resume, a profile switch) waits for its
     * answer, and none that was asked for before the newest action was
     * shown (see StatusLine).
     */
    internal val statusLine: StatusLine<Status> = StatusLine(
        shown = { status.value },
        show = {
            status.value = it
            there?.status?.value = it.takeIf { s -> s.version.isNotEmpty() }
        },
        reread = { scope.launch { there?.refresh() ?: refresh() } },
    )

    private val turn = Mutex()

    /** Pause, resume and restarts of a computer go out one after another. Off the main thread. */
    private suspend fun <T> inTurn(call: () -> T): T {
        suspend fun run() = withContext(Dispatchers.IO) { call() }
        return if (there == null) run() else turn.withLock { run() }
    }

    /** The state the core answered the save now running with (saves run one at a time, under `saving`). */
    @Volatile
    private var saveAnswer: Status? = null

    /**
     * One save at a time, in the order they were made: "The mutex created
     * is fair: lock is granted in first come, first served order"
     * (kotlinx.coroutines Mutex).
     */
    private val saving = Mutex()

    /** Which changes on screen the core has not answered yet, and their order (see SaveQueue). */
    private val saves: SaveQueue<Config> = SaveQueue(
        shown = { config.value },
        show = { config.value = it },
        send = { new ->
            try {
                val sent = statusLine.mark()
                val on = revisions.newest(new.revision)
                lastSent = new
                val r = calls.raw("PUT", "/config" + named(on, new), new.sent().toString())
                if (r.ok) {
                    // Taken, whatever the answer reads like: the next refresh shows the state.
                    // Its state is not shown over an action's result that is newer than the save.
                    runCatching { Status.parse(r.body) }.onSuccess {
                        saveAnswer = it
                        revisions.saved(on, it.revision)
                        statusLine.answer(sent, it)
                    }
                    null
                } else {
                    apiError(r.body)
                }
            } catch (e: Throwable) {
                e.message ?: e.toString()
            }
        },
        saved = {
            try {
                calls.raw("GET", "/config").takeIf { it.ok }?.let { parsed(it.body) }?.also { has ->
                    // Also when only the answer to the save was lost: the
                    // changes made since are to be saved on top of it.
                    lastSent?.let { if (has.holds(it)) revisions.saved(revisions.newest(it.revision), has.revision) }
                }
            } catch (e: Throwable) {
                // The next refresh shows the core's state.
                null
            }
        },
        holds = { has, sent -> has.holds(sent) },
        unsure = { reread = true },
    )

    /** What a save says of the settings it was made from. This phone's own core is told nothing unless it may change them by itself (see Revisions). */
    private fun named(revision: String?, new: Config): String = revision?.takeIf { sync?.mayPair != false || Snake.routing.value && new.goesByClock }?.let { "?revision=" + pathPart(it) } ?: ""

    /** Which settings this app's saves made (see Revisions). */
    private val revisions = Revisions()

    /** The newest save sent (saves run one at a time). */
    @Volatile
    private var lastSent: Config? = null

    /** A change of the settings waits for the core's word. */
    val isSaving: Boolean get() = saves.busy

    /** After a refusal the core could not say what it has: the next refresh reads its configuration again. */
    @Volatile
    private var reread = false

    /**
     * Saves a configuration. The screens show it at once (the person's
     * rule: interactions give an instant, optimistic result); the core
     * then checks and applies it. When the core refuses, the change is
     * undone and a "Could not save" dialog says why; the changes made
     * after the refused one are undone with it and not sent. done gets
     * the core's answer. edit is the editor that made the change: the
     * dialog then offers "Edit again", which reopens it with what was
     * typed.
     */
    fun save(new: Config, edit: Editing? = null, done: (Boolean) -> Unit = {}) =
        saveThen(new, edit) { outcome, _ -> done(outcome is SaveQueue.Outcome.Saved) }

    /**
     * The same; ended hears whether the core took the change, refused
     * it, or it went with a refused one before it, and the state the
     * core answered with (null when it gave none).
     */
    private fun saveThen(new: Config, edit: Editing?, quiet: Boolean = false, ended: (SaveQueue.Outcome, Status?) -> Unit) {
        val typed = if (edit != null) drafts.copy() else emptyMap()
        if (new.newer) {
            report(Problem(tr("Could not save"), tr("The settings of {0} hold something this version of Snake does not know and would remove. Update Snake on this phone.", here), edit, typed))
            return ended(SaveQueue.Outcome.Undone, null)
        }
        val ticket = saves.add(new.settleExits())
        // Not in viewModelScope: a change on its way is saved also when the screen goes.
        (there?.scope ?: Snake.scope).launch {
            val (outcome, answer) = saving.withLock {
                withContext(Dispatchers.IO) {
                    saveAnswer = null
                    val how = saves.run(ticket)
                    how to saveAnswer
                }
            }
            when (outcome) {
                is SaveQueue.Outcome.Saved -> Unit
                is SaveQueue.Outcome.Refused -> if (!quiet) tellLater(
                    Problem(
                        tr("Could not save"),
                        sentence(outcome.why) + tr(" The change was undone.") + SaveQueue.alsoUndone(outcome.later),
                        edit, typed,
                    ),
                )
                is SaveQueue.Outcome.Unknown -> if (!quiet) tellLater(
                    Problem(tr("This may not have been saved"), sentence(outcome.why) + SaveQueue.alsoUndone(outcome.later), edit, typed),
                )
                // The refusal before it already said so; an editor's
                // draft gets its own dialog, so it can be opened again.
                is SaveQueue.Outcome.Undone -> if (edit != null) {
                    tellLater(Problem(tr("Could not save"), SaveQueue.UNDONE_WITH_EARLIER, edit, typed))
                }
            }
            ended(outcome, answer)
        }
    }

    /**
     * A call about a followed router (POST /v1/follow…, Follow.kt). It can
     * change the settings at the core, so it takes its turn between the
     * saves. expected and change are what is shown of it at once; ended
     * hears why it was refused (null: it was made); the screen is then back
     * as it was.
     */
    fun follow(path: String, body: JSONObject, expected: (Status) -> Status, change: ((Config) -> Config)?, ended: (String?) -> Unit) =
        followThen("/follow$path", body, expected, change) { ended(complaint(it)) }

    /** Why a call was not made (null: it was). */
    private fun complaint(end: SaveQueue.CallEnd): String? = when (end) {
        is SaveQueue.CallEnd.Made -> null
        is SaveQueue.CallEnd.Refused -> sentence(end.why) + SaveQueue.alsoUndone(end.later)
        is SaveQueue.CallEnd.Unknown -> tr("This may not have been saved. ") + sentence(end.why) + SaveQueue.alsoUndone(end.later)
        SaveQueue.CallEnd.Undone -> SaveQueue.UNDONE_WITH_EARLIER
    }

    /** How many calls about followed routers have ended: what was read of them before is old. */
    val followCalls = MutableStateFlow(0)

    private fun followThen(
        path: String, body: JSONObject, expected: (Status) -> Status, change: ((Config) -> Config)?,
        ended: (SaveQueue.CallEnd) -> Unit,
    ) {
        val mark = statusLine.begin(expected)
        val call = saves.addCall(change)
        (there?.scope ?: Snake.scope).launch {
            var answer: Status? = null
            val end = saving.withLock {
                withContext(Dispatchers.IO) {
                    saves.runCall(call) { built ->
                        // As with a save: what the core has after it is compared with this.
                        lastSent = built
                        try {
                            val r = calls.raw("POST", path, body.toString())
                            when {
                                r.ok -> {
                                    answer = runCatching { Status.parse(r.body) }.getOrNull()
                                    null
                                }
                                // A plain "404 page not found": the route does not exist there.
                                r.status == 404 && !r.body.trimStart().startsWith("{") -> NO_FOLLOWING
                                else -> apiError(r.body)
                            }
                        } catch (e: Throwable) {
                            e.message ?: e.toString()
                        }
                    }
                }
            }
            val said = answer
            when {
                said != null -> statusLine.took(mark, said)
                end is SaveQueue.CallEnd.Made -> statusLine.dropped(mark)
                else -> statusLine.refused(mark)
            }
            // Made, but the core has a word about it.
            if (end is SaveQueue.CallEnd.Made && end.note != null) tellLater(Problem(tr("Saved, with a problem"), sentence(end.note)))
            ended(end)
            followCalls.update { it + 1 }
            there?.refresh(settings = true) ?: refresh()
        }
    }

    /** What is followed; null: it cannot be asked. */
    suspend fun following(): FollowInfo? = outcomeOf { FollowInfo.parse(asked("GET", "/follow", null, NO_FOLLOWING)) }.getOrNull()

    /** A refusal that no page can show any more. */
    fun followRefused(why: String) = tellLater(Problem(tr("Could not change what is followed"), why))

    fun storageKept(extension: String, why: String) = tellLater(Problem(tr("Could not empty the storage of \u201c{0}\u201d", extension), why))

    fun extensionRefused(name: String, why: String) = tellLater(Problem(tr("Could not allow the extension \u201c{0}\u201d", name), why))

    /** Makes a followed policy the person's own, instead of the router's or (keep) beside it. */
    fun makeOwn(p: Policy, keep: Boolean) =
        follow("/own", JSONObject().put("id", p.id).put("keep", keep), { it }, { it.makeOwn(p.id, keep) }) { why ->
            if (why != null) followRefused(tr("\u201c{0}\u201d still follows the router. ", p.name) + why)
        }

    /** Deletes a followed profile: its policies go too, and the router is not followed any more. */
    fun deleteFollowed(router: String) =
        follow("/stop", JSONObject().put("router", router).put("remove", true), { it.notFollowing(router) }, { it.stopFollowing(router, remove = true) }) { why ->
            if (why != null) followRefused(why)
        }

    /** Changes a followed policy, which its router does. was: as the editor read it. */
    fun editFollowed(was: Policy, new: Policy, edit: Editing) {
        val typed = drafts.copy()
        val change = { c: Config -> c.copy(policies = c.policies.map { if (it.id == new.id) new.keepingOwn(it) else it }) }
        followThen("/follow/edit", JSONObject().put("base", was.toJson()).put("policy", new.toJson()), { it }, change) { end ->
            when (end) {
                is SaveQueue.CallEnd.Made -> {}
                is SaveQueue.CallEnd.Refused ->
                    tellLater(Problem(tr("Could not save"), sentence(end.why) + tr(" The change was undone.") + SaveQueue.alsoUndone(end.later), edit, typed))
                is SaveQueue.CallEnd.Unknown ->
                    tellLater(Problem(tr("This may not have been saved"), sentence(end.why) + SaveQueue.alsoUndone(end.later), edit, typed))
                SaveQueue.CallEnd.Undone -> tellLater(Problem(tr("Could not save"), SaveQueue.UNDONE_WITH_EARLIER, edit, typed))
            }
        }
    }

    /**
     * Switches profile (0: automatically, by router). The profile and the
     * policy switches change on screen at once; a refusal puts both back
     * and says why.
     */
    fun pickProfile(id: Int) {
        val c = config.value
        if (c.profilePick == id) return
        val new = c.copy(profilePick = id)
        val before = status.value
        val key = before.homeRouterKey()
        val p = new.profileAt(key)
        val why = when {
            p == null -> ""
            id != 0 -> PROFILE_PICKED
            key != null && key in p.routers -> PROFILE_BY_ROUTER
            else -> PROFILE_DEFAULT
        }
        // Shown at once; nothing replaces it until the core answers (see StatusLine).
        val mark = statusLine.begin { s -> s.copy(profile = p?.let { ProfileStatus(it.id, it.name, why) }) }
        saveThen(new, null) { outcome, answer ->
            when {
                // Switched: the core's state came with the save's answer.
                outcome is SaveQueue.Outcome.Saved && answer != null -> statusLine.took(mark, answer)
                // Switched, but the answer could not be read: the core is asked.
                outcome is SaveQueue.Outcome.Saved -> statusLine.dropped(mark)
                // Not switched (refused, or undone with a change before
                // it): the guess goes off the screen, and the core is read.
                else -> statusLine.refused(mark)
            }
        }
    }

    /**
     * For an editor about to save: whether what it was opened with (base)
     * is still what the settings have (now). Another app may have changed
     * it meanwhile: that is said once, and the next save goes through.
     */
    fun <T> unchanged(base: MutableState<T>, now: T): Boolean {
        if (base.value == now) return true
        base.value = now
        report(Problem(tr("Not saved yet"), tr("This was changed or removed while it was open here. Save again to replace that change, or go back to keep it.")))
        return false
    }

    /** The same for something new: known holds the names there were when its editor opened. */
    fun isNewName(known: MutableState<Set<String>>, now: List<String>, name: String): Boolean {
        if (name in known.value || name !in now) return true
        known.value += name
        report(Problem(tr("Not saved yet"), tr("\u201c{0}\u201d is on the list already. Save again to add another one, or go back to keep that one.", name)))
        return false
    }

    /** Connected mode: look at the network again now. */
    fun checkHome() {
        scope.launch {
            withContext(Dispatchers.IO) {
                try {
                    val sent = statusLine.mark()
                    val r = calls.raw("POST", "/home/check")
                    if (r.ok) statusLine.answer(sent, Status.parse(r.body))
                } catch (e: Throwable) {
                    message.value = said(e.message ?: e.toString())
                }
            }
        }
    }

    /**
     * The names of the policies the router of this network lets this
     * device copy, or how many icons it asks for first. The router must
     * be a saved one and run a snake version that offers them. icons:
     * the ones its page shows, once the person has entered them.
     */
    suspend fun routerCopies(icons: List<Int>? = null): Result<RouterCopies> = withContext(Dispatchers.IO) {
        try {
            val r = if (icons == null) calls.raw("GET", "/home/copies?icons=1")
            else calls.raw("POST", "/home/copies/icons", JSONObject().put("icons", JSONArray(icons)).toString())
            if (r.ok) Result.success(RouterCopies.parse(r.body))
            else Result.failure(Exception(apiError(r.body)))
        } catch (e: Throwable) {
            Result.failure(e)
        }
    }

    /** Pauses routing for this many minutes (0: until resumed): everything goes out directly. */
    fun pause(minutes: Int) = pauseOrResume(
        shown = Paused(if (minutes == 0) "" else java.time.Instant.now().plusSeconds(minutes * 60L).toString()),
        failed = tr("Could not pause"),
    ) { if (there == null) Pause.pause(getApplication(), minutes) else pauseThere("/pause", pauseBody(minutes)) }

    fun resume() = pauseOrResume(shown = null, failed = tr("Could not resume")) {
        if (there == null) Pause.resume(getApplication()) else pauseThere("/resume", null)
    }

    private fun pauseThere(path: String, body: String?): Result<Status> = try {
        val r = calls.raw("POST", path, body)
        if (r.ok) Result.success(Status.parse(r.body)) else Result.failure(Exception(apiError(r.body)))
    } catch (e: Throwable) {
        Result.failure(e)
    }

    /** Shows the paused state at once; the core's answer replaces it, or a refusal puts back what was shown. */
    private fun pauseOrResume(shown: Paused?, failed: String, call: () -> Result<Status>) {
        val mark = statusLine.begin { it.copy(paused = shown) }
        scope.launch {
            inTurn { call() }
                .onSuccess { statusLine.took(mark, it) }
                .onFailure {
                    statusLine.refused(mark)
                    report(Problem(failed, sentence(it.message ?: it.toString())))
                }
        }
    }

    /**
     * Makes this device's snakey key and a tunnel's settings from a
     * server's invite (POST /v1/snakey/import). Nothing is saved yet.
     */
    suspend fun importSnakey(invite: String, deviceName: String): Result<SnakeyImport> = withContext(Dispatchers.IO) {
        try {
            val r = calls.raw("POST", "/snakey/import", JSONObject().put("invite", invite).put("name", deviceName).toString())
            if (r.ok) Result.success(SnakeyImport.parse(r.body)) else Result.failure(Exception(apiError(r.body)))
        } catch (e: Throwable) {
            Result.failure(e)
        }
    }

    /**
     * Before something made with a server is added, which exists nowhere
     * else: a computer's settings may have changed since they were read,
     * and it would refuse them.
     */
    suspend fun readBeforeAdding() {
        there?.refresh(settings = true)
    }

    /**
     * Adds the tunnel of a pairing: the server has let this device in, so
     * it must be saved, also when this model's screen is gone by now.
     * done gets its id, or null when it was not saved (a dialog says why).
     */
    suspend fun addPaired(name: String, made: SnakeyImport, done: (String?) -> Unit) {
        readBeforeAdding()
        // This phone's settings belong to the model on screen: it would
        // save its own over a change made past it.
        var on = if (there != null) this else Snake.screen
        while (on != null && on !== this && !on.loaded.value) {
            delay(100)
            on = Snake.screen
        }
        if (on != null) {
            val (next, t) = on.config.value.withSnakey(name, made)
            on.save(next) { ok -> done(t.id.takeIf { ok }) }
            return
        }
        var id: String? = null
        val why = withContext(Dispatchers.IO) {
            try {
                val has = calls.raw("GET", "/config")
                if (!has.ok) return@withContext apiError(has.body)
                val from = parsed(has.body)
                val (next, t) = from.withSnakey(name, made)
                val r = calls.raw("PUT", "/config" + named(from.revision, from), next.sent().toString())
                if (!r.ok) return@withContext apiError(r.body)
                id = t.id
                null
            } catch (e: Throwable) {
                e.message ?: e.toString()
            }
        }
        // A screen that came meanwhile may have read the settings before.
        Snake.screen?.reread = true
        if (why != null) Snake.computerProblems.trySend(Problem(tr("Could not save"), tr("The server let this phone in, but the tunnel \u201c{0}\u201d was not saved. {1}", name, sentence(said(why)))))
        done(id)
    }

    /** An invite is being turned into a tunnel: the invite form says "Adding…" until it is done. */
    val inviting = MutableStateFlow(false)

    /** Why the last invite could not be used, for the invite form; null when nothing went wrong. */
    val inviteComplaint = MutableStateFlow<String?>(null)

    /** The tunnel an invite made and saved, for the invite form to open; null once opened. */
    val invited = MutableStateFlow<String?>(null)

    /** Invite forms on screen (main thread only). With none, the outcome is told in a message or dialog. */
    var inviteForms = 0

    /**
     * Makes a snakey tunnel from a server's invite and saves it. Not in
     * the model's scope: with the import cancelled when the screen goes,
     * the server would hold a key for a tunnel that was never saved. The form
     * shows "Adding…" at once; the save itself is optimistic
     * (AppModel.save), and a refusal there is undone with a dialog.
     */
    fun addSnakey(invite: String, deviceName: String, name: String) {
        if (inviting.value) return
        inviting.value = true
        inviteComplaint.value = null
        invited.value = null
        (there?.scope ?: Snake.scope).launch {
            importSnakey(invite, deviceName).fold(
                onSuccess = { made ->
                    addPaired(name, made) { id ->
                        inviting.value = false
                        if (id != null) {
                            if (inviteForms > 0) invited.value = id
                            else tellAdded(name)
                        }
                    }
                },
                onFailure = {
                    inviting.value = false
                    val why = it.message ?: it.toString()
                    if (inviteForms > 0) inviteComplaint.value = said(why)
                    else tellLater(Problem(tr("Could not add the tunnel"), sentence(why)))
                },
            )
        }
    }

    /**
     * Makes a tunnel to the Snake Server of a computer this phone manages:
     * it was paired once, so nothing is paired again. Not in the model's
     * scope, as addSnakey.
     */
    fun useAsTunnel(there: ComputerModel, deviceName: String) {
        val computers = computers
        val c = there.computer.value
        if (c.id in computers.joining.value) return
        computers.joining.value += c.id
        Snake.scope.launch {
            val why = try {
                makeTunnel(c, there, deviceName)
            } finally {
                computers.joining.value -= c.id
            }
            if (why != null) tellLater(Problem(tr("There is no tunnel to \u201c{0}\u201d yet", c.name), sentence(why)))
        }
    }

    /** Returns why not; null also when the dialog of addPaired says it. */
    private suspend fun makeTunnel(c: Computer, there: ComputerModel, deviceName: String): String? {
        there.refreshServer()
        val server = there.server.value ?: return there.serverProblem.value ?: tr("Its Snake Server did not answer")
        if (server.invite.isEmpty()) return tr("Its Snake Server is off, or has no address for devices. Set that up on its Snake Server page first.")
        val made = importSnakey(server.invite, deviceName).getOrElse { return said(it.message ?: it.toString()) }
        val device = (server.config ?: ServerConfig()).newDevice(deviceName, made)
        fun ServerConfig.has() = devices.any { it.pin == device.pin }
        val answer = CompletableDeferred<String?>()
        // It may be made again on a list that has it.
        there.editServer(tr("Adding \u201c{0}\u201d", device.name), { if (it.has()) it else it.copy(devices = it.devices + device) }) { answer.complete(it) }
        answer.await()?.let { why ->
            // Its answer may be what got lost.
            there.refreshServer()
            if (there.serverProblem.value != null || there.server.value?.config?.has() != true) return why
        }
        // It is told once the save ended, which can be after addPaired returns.
        val id = CompletableDeferred<String?>()
        addPaired(c.name, made) { id.complete(it) }
        if (id.await() == null) {
            // Taken back only when it is known that the tunnel is not there:
            // one more device on the server does no harm.
            val kept = withContext(Dispatchers.IO) {
                runCatching { calls.raw("GET", "/config").let { !it.ok || parsed(it.body).tunnels.any { t -> t.snakeyDevice?.second == made.pin } } }.getOrDefault(true)
            }
            if (!kept) there.changeServer(tr("Removing \u201c{0}\u201d", device.name)) { it.copy(devices = it.devices.filter { d -> d.pin != device.pin }) }
        }
        return null
    }

    /**
     * Snakey servers on this network that wait for a device to pair: found
     * with the system's DNS-SD (PairNearby), the demo asks its sample core.
     * toManage: computers that wait for a device to manage them.
     */
    suspend fun pairNearby(toManage: Boolean = false): Result<List<PairServer>> = withContext(Dispatchers.IO) {
        try {
            // A computer looks around itself: its network counts, not this phone's.
            if (there != null || demo) {
                val r = calls.raw("GET", if (toManage) "/computers/nearby" else "/snakey/pair/nearby")
                if (!r.ok) return@withContext Result.failure(Exception(apiError(r.body)))
                val a = JSONArray(r.body.ifBlank { "null" }.takeIf { it.trim() != "null" } ?: "[]")
                Result.success((0 until a.length()).map { a.getJSONObject(it).let { o -> PairServer(o.optString("name"), o.optString("addr")) } })
            } else {
                Result.success(PairNearby.find(getApplication(), if (toManage) PairNearby.CONTROL_TYPE else PairNearby.SERVICE_TYPE))
            }
        } catch (e: Throwable) {
            Result.failure(e)
        }
    }

    /** Connects to a waiting server (address or "snakey-pair:" line); then the person enters its 5 icons, or compares them. */
    suspend fun pairJoin(where: String, deviceName: String): Result<PairJoin> = withContext(Dispatchers.IO) {
        try {
            val r = calls.raw("POST", "/snakey/pair/join", PairJoin.request(where, deviceName).toString())
            if (r.ok) Result.success(PairJoin.parse(r.body)) else Result.failure(Exception(apiError(r.body)))
        } catch (e: Throwable) {
            Result.failure(e)
        }
    }

    /**
     * The person's answer to a pairing. With the right icons the result is
     * the tunnel to add (nothing is saved); otherwise why not. When icons
     * are compared, the call waits for the server's owner to answer too.
     */
    suspend fun pairAnswer(id: String, answer: PairAnswer): Result<SnakeyImport> = withContext(Dispatchers.IO) {
        try {
            val r = calls.raw("POST", "/snakey/pair/join/${android.net.Uri.encode(id)}/answer", answer.json().toString())
            val o = JSONObject(r.body)
            when {
                !r.ok -> Result.failure(Exception(apiError(r.body)))
                o.has("error") -> Result.failure(Exception(o.optString("error")))
                o.optString("conf").isEmpty() -> Result.failure(Exception(tr("the server did not answer")))
                else -> Result.success(SnakeyImport.parse(r.body))
            }
        } catch (e: Throwable) {
            Result.failure(e)
        }
    }

    /** Copies the router's policies with these names into this device's list (rules only; in a folder named after the router). id: RouterCopies.id. */
    fun copyFromRouter(names: List<String>, id: String, done: (Boolean) -> Unit = {}) {
        scope.launch {
            val made = withContext(Dispatchers.IO) {
                try {
                    val r = calls.raw("POST", "/home/copies", JSONObject().put("names", JSONArray(names)).put("id", id.ifEmpty { null }).toString())
                    if (r.ok) {
                        JSONObject(r.body).objects("policies").map { Policy.from(it) }
                    } else {
                        message.value = said(apiError(r.body))
                        null
                    }
                } catch (e: Throwable) {
                    message.value = said(e.message ?: e.toString())
                    null
                }
            }
            if (made == null) {
                done(false)
            } else {
                readBeforeAdding()
                val now = config.value
                // The numbers may have been taken meanwhile.
                val next = (now.policies.maxOfOrNull { it.id } ?: 0) + 1
                save(now.copy(policies = now.policies + made.mapIndexed { i, p -> p.copy(id = next + i) }), done = done)
            }
        }
    }

    /** The name the person knows an app by; the package name when it is not installed. */
    fun label(packageName: String): String {
        if (packageName.isEmpty()) return tr("Unknown app")
        if (there != null) return packageName
        return labels.getOrPut(packageName) {
            val pm = getApplication<Application>().packageManager
            try {
                pm.getApplicationLabel(pm.getApplicationInfo(packageName, 0)).toString()
            } catch (e: PackageManager.NameNotFoundException) {
                packageName
            }
        }
    }

    /** The app of a connection, as label. */
    fun label(r: Record): String = if (there == null) label(r.app) else r.programName.ifEmpty { tr("Unknown app") }

    fun icon(packageName: String): Drawable? {
        if (packageName.isEmpty() || there != null) return null
        icons[packageName]?.let { return it }
        return try {
            getApplication<Application>().packageManager.getApplicationIcon(packageName).also { icons[packageName] = it }
        } catch (e: PackageManager.NameNotFoundException) {
            null
        }
    }

    /** What the core reads from a rule list's file, in one of the common formats. */
    suspend fun readList(text: String): RuleListImport {
        val got = listCall("/lists/read", JSONObject().put("text", text))
        // A list can have megabytes: not on the main thread.
        return withContext(Dispatchers.Default) { RuleListImport.parse(got) }
    }

    /** A list as the text of a .rules file. */
    suspend fun listText(list: RuleList): String {
        val got = listCall("/lists/text", list.toJson())
        return withContext(Dispatchers.Default) { JSONObject(got).getString("text") }
    }

    private suspend fun listCall(path: String, body: JSONObject): String =
        asked("POST", path, body, tr("the running helper is older and cannot read rule lists; update Snake there"))

    /** The core's answer; throws its refusal, or older when it does not know the call yet. */
    private suspend fun asked(method: String, path: String, body: JSONObject?, older: String): String = withContext(Dispatchers.IO) {
        val r = calls.raw(method, path, body?.toString())
        // A plain "404 page not found": the route does not exist there.
        if (r.status == 404 && !r.body.trimStart().startsWith("{")) throw Exception(older)
        if (!r.ok) throw Exception(apiError(r.body))
        r.body
    }

    /** What the core reported after a line of its log (0: all it has). */
    suspend fun logs(after: Long): List<LogLine> =
        LogLine.list(asked("GET", "/logs?after=$after", null, tr("the running helper is older and does not show its log; update Snake there")))

    /** Asks DNS one question. */
    suspend fun lookup(q: LookupQuestion): LookupAnswer =
        LookupAnswer.parse(asked("POST", "/lookup", q.toJson(), tr("the running helper is older and cannot look up a name; update Snake there")))

    /** The built-in lists of encrypted DNS servers. */
    suspend fun presetDnsLists(): DnsLists = DnsLists.from(JSONObject(asked("GET", "/dns/lists", null, olderLists)))

    /** The lists as the settings keep them: checked, and without those that are the built-in ones. Nothing is saved. */
    suspend fun checkDnsLists(l: DnsLists): DnsLists = DnsLists.from(JSONObject(asked("POST", "/dns/lists", l.toJson(), olderLists)))

    private val olderLists: String get() = tr("The Snake that runs the policies is older and would not keep this. Update it first.")

    /** The extensions of this phone. */
    val extensions = ExtensionWork { method, path, body ->
        asked(method, "/extensions$path", body, tr("The Snake that runs the policies is older and has no extensions. Update it first."))
    }

    /** One call about HTTPS interception ("/live?after=3"); its answer's text. */
    suspend fun mitm(method: String, path: String = "", body: JSONObject? = null): String =
        asked(method, "/mitm$path", body, tr("the running helper is older and cannot intercept HTTPS; update Snake there"))

    /** What the core reads from the text of a MITM rule list. Nothing is saved. */
    suspend fun readMitmList(text: String): MitmListImport {
        val got = asked("POST", "/mitm/lists/read", JSONObject().put("text", text), tr("the running helper is older and cannot read rule lists; update Snake there"))
        return withContext(Dispatchers.Default) { MitmListImport.parse(got) }
    }

    /** Writes all that is kept of a body to a file the person chose, also when its page closes meanwhile. */
    fun saveBody(id: Long, sent: Boolean, to: Uri) {
        val files = getApplication<Application>().contentResolver
        scope.launch {
            outcomeOf {
                withContext(Dispatchers.IO) {
                    (files.openOutputStream(to, "wt") ?: throw Exception(tr("the file cannot be written"))).use { out ->
                        var from = 0L
                        do {
                            val piece = JSONObject(mitm("GET", "/live/$id/body?of=${if (sent) "request" else "answer"}&from=$from"))
                            out.write(Base64.getDecoder().decode(piece.optString("data")))
                            from = piece.optLong("next")
                        } while (from > 0)
                    }
                }
            }.onSuccess { message.value = tr("The body was saved.") }.onFailure {
                message.value = it.message
                // Half a body is not left behind as if it were whole.
                withContext(Dispatchers.IO) { runCatching { DocumentsContract.deleteDocument(files, to) } }
            }
        }
    }

    /**
     * The core's check of rule text: colours, problems and suggestions
     * at the cursor (null: none). null when the core cannot check (an
     * older core): the editor then shows plain text.
     */
    suspend fun checkRules(text: String, mode: String, cursor: Int?, apps: String? = null): RuleCheck? = withContext(Dispatchers.IO) {
        try {
            val r = calls.raw("POST", "/rules/check", RuleCheck.body(text, mode, cursor, apps))
            if (r.ok) RuleCheck.parse(r.body) else null
        } catch (e: Throwable) {
            null
        }
    }

    /** The colours of code; type as in a Content-Type header. null when the core has none (an older core). */
    suspend fun colours(text: String, type: String): CodeColours? = withContext(Dispatchers.IO) {
        try {
            val r = calls.raw("POST", "/colours", CodeColours.question(text, type))
            if (r.ok) CodeColours.parse(text, r.body) else null
        } catch (e: Throwable) {
            null
        }
    }

    /** Rules in version 2 in the usual form; what they say stays the same. */
    suspend fun formatRules(text: String): String = JSONObject(asked("POST", "/rules/format", JSONObject().put("text", text), olderLists)).getString("text")

    /** Rules of version 1 in version 2, for the person to look at. */
    suspend fun convertRules(apps: List<String>, text: String, allTraffic: Boolean, lists: Boolean): Conversion {
        val got = asked("POST", "/rules/convert", Conversion.question(apps, text, allTraffic, lists), olderLists)
        return withContext(Dispatchers.Default) { Conversion.parse(got) }
    }

    /** The same for the text of a MITM tab. */
    suspend fun convertTab(text: String): Conversion {
        val got = asked("POST", "/rules/convert", Conversion.question(text, RULES_INTERCEPT), olderLists)
        return withContext(Dispatchers.Default) { Conversion.parse(got) }
    }

    /** The rules of a policy and of its MITM tab, both in version 2, as one text in version 2.1. Nothing is saved. */
    suspend fun upgradeRules(text: String, tab: String): Conversion {
        val got = asked("POST", "/rules/upgrade", Conversion.upgrade(text, tab), olderLists)
        return withContext(Dispatchers.Default) { Conversion.parse(got) }
    }

    /** The sites of a policy, maybe one that is not saved, that need interception; null when the core does not say. */
    suspend fun neededSites(p: Policy): List<NeededSite>? = withContext(Dispatchers.IO) {
        try {
            val r = calls.raw("POST", "/mitm/needs", JSONObject().put("policy", p.toJson()).toString())
            if (r.ok) NeededSite.parse(r.body) else null
        } catch (e: Throwable) {
            null
        }
    }

    /** Where a connection would go. app: the package name here, the program's path on a computer. */
    suspend fun test(app: String, name: String, address: String): Result<Verdict> = withContext(Dispatchers.IO) {
        try {
            val q = JSONObject().put(if (there == null) "id" else "app", app.trim()).put("name", name.trim()).put("dst", address.trim())
            val r = calls.raw("POST", "/test", q.toString())
            if (r.ok) Result.success(Verdict.parse(r.body)) else Result.failure(Exception(sentence(apiError(r.body))))
        } catch (e: Throwable) {
            Result.failure(Exception(sentence(e.message ?: e.toString())))
        }
    }

    /** The servers a policy's, an exit's or a tunnel's connections pass (query: see ShownPath). */
    suspend fun path(query: String): Result<NetworkPath> = withContext(Dispatchers.IO) {
        try {
            val r = calls.raw("GET", "/path?$query")
            when {
                r.ok -> Result.success(NetworkPath.parse(r.body))
                // A plain "404 page not found": the route does not exist there. An older
                // computer that this phone manages words it as something not allowed.
                r.status == 404 && !r.body.trimStart().startsWith("{") || apiError(r.body) == "this can only be done on the computer itself" ||
                    // One from before the paths of exits looks for a policy.
                    query.startsWith("exit=") && apiError(r.body) == "no such policy" ->
                    Result.failure(Exception(sentence(tr("the running helper is older and cannot show the path; update Snake there"))))
                else -> Result.failure(Exception(sentence(apiError(r.body))))
            }
        } catch (e: Throwable) {
            Result.failure(Exception(sentence(e.message ?: e.toString())))
        }
    }

    /** Every installed app, apps the person can open first. */
    suspend fun installedApps(): List<InstalledApp> = withContext(Dispatchers.IO) {
        val pm = getApplication<Application>().packageManager
        pm.getInstalledApplications(0).map { info ->
            val label = pm.getApplicationLabel(info).toString()
            labels[info.packageName] = label
            InstalledApp(
                packageName = info.packageName,
                label = label,
                system = pm.getLaunchIntentForPackage(info.packageName) == null &&
                    (info.flags and ApplicationInfo.FLAG_SYSTEM) != 0,
            )
        }.sortedWith(compareBy<InstalledApp> { it.system }.thenBy { it.label.lowercase() })
    }
}

private val NO_FOLLOWING get() = tr("The Snake that runs the policies is older and cannot follow a router. Update it first.")
