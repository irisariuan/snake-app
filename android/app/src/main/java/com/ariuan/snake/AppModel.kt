package com.ariuan.snake

import android.app.Application
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.drawable.Drawable
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

/** What the screens show: the core's state, read through its local API. */
class AppModel(app: Application) : AndroidViewModel(app) {
    private val core: CoreApi get() = Snake.core(getApplication())

    val status = MutableStateFlow(Status())
    val config = MutableStateFlow(Config())
    val records = MutableStateFlow<List<Record>>(emptyList())

    /** The configuration was read at least once. */
    val loaded = MutableStateFlow(false)

    /** Shown once, at the bottom of the screen. */
    val message = MutableStateFlow<String?>(null)

    /**
     * The open editor's unsaved input. Kept here, not in the composition,
     * so that rotating the phone or another configuration change, which
     * makes the activity again, does not lose what was typed.
     */
    val drafts = com.ariuan.snake.ui.Drafts()

    /** A refused editor's typed configuration, shown again by "Edit again" until that editor closes. */
    val refused = MutableStateFlow<Config?>(null)

    /** Shown in a dialog until it is closed: something could not be done. */
    /** The dialog on screen; more wait in line (a second refusal does not replace the first). */
    val problem = MutableStateFlow<Problem?>(null)
    private val waitingProblems = java.util.concurrent.ConcurrentLinkedQueue<Problem>()

    /** Shows a problem, after the ones already shown or waiting. */
    fun report(p: Problem) {
        synchronized(waitingProblems) {
            if (problem.value == null) problem.value = p else waitingProblems.add(p)
        }
    }

    /** The shown problem was read: the next one in line comes up. */
    fun dismissProblem() {
        synchronized(waitingProblems) { problem.value = waitingProblems.poll() }
    }

    val demo: Boolean get() = core.demo

    /** Other computers with Snake that this phone manages. */
    val computers = Snake.computers(app)
    private val clearDrafts: () -> Unit = { drafts.clear() }

    init {
        computers.clearDrafts = clearDrafts
        viewModelScope.launch { for (p in Snake.computerProblems) report(p) }
    }

    override fun onCleared() {
        // Unless a new screen is there already.
        if (computers.clearDrafts !== clearDrafts) return
        computers.clearDrafts = {}
        computers.closed()
    }

    private val labels = ConcurrentHashMap<String, String>()
    private val icons = ConcurrentHashMap<String, Drawable>()

    /** What went wrong the last time the state was read: told once, not every two seconds. */
    private val refreshTrouble = Trouble()

    /** Reads the state again. Called every two seconds while the app is on screen. */
    suspend fun refresh(): Unit = withContext(Dispatchers.IO) {
        // Not over an action's result that is newer than the reading, or
        // still on its way, nor over a newer reading (see StatusLine):
        // rounds overlap (the regular one, a reread after an answer).
        val asked = statusLine.mark()
        val why = try {
            var refused: String? = null
            val s = core.call("GET", "/v1/status")
            if (s.ok) statusLine.take(asked, Status.parse(s.body))
            // Numbered as asked: the records of a slower, older round do
            // not replace those of a newer one.
            val round = synchronized(recordsLock) { ++recordsAsked }
            val r = core.call("GET", "/v1/records")
            if (r.ok) {
                val list = Record.parseList(r.body).sortedByDescending { it.time }
                synchronized(recordsLock) {
                    if (round > recordsShown) {
                        recordsShown = round
                        records.value = list
                    }
                }
            }
            // Not over a change that is newer than the reading (a save in
            // line, or one made while the core was asked): then the next
            // round reads again.
            val mark = if (!loaded.value || reread) saves.mark() else null
            if (mark != null) {
                val c = core.call("GET", "/v1/config")
                if (!c.ok) {
                    refused = apiError(c.body)
                } else if (saves.showRead(mark, Config.parse(c.body).adoptProfileSwitches())) {
                    reread = false
                    loaded.value = true
                }
            }
            refused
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
        if (tell != null) message.value = tell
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
        viewModelScope.launch {
            val why = withContext(Dispatchers.IO) {
                try {
                    val sent = statusLine.mark()
                    val r = core.call("POST", restartPath(id))
                    if (r.ok) {
                        runCatching { Status.parse(r.body) }.getOrNull()?.takeIf { it.version.isNotEmpty() }
                            ?.let { statusLine.answer(sent, it) }
                        null
                    } else if (r.status == 409) {
                        // Not running: no policy uses it, it is switched off, or Snake is stopping.
                        apiError(r.body).trim().ifEmpty { "this tunnel is not running" }
                    } else if (r.status == 404 && !r.body.trimStart().startsWith("{")) {
                        // A plain "404 page not found": the route does not exist in this core.
                        "this version of the app's core cannot restart a tunnel yet"
                    } else {
                        apiError(r.body)
                    }
                } catch (e: Throwable) {
                    e.message ?: e.toString()
                }
            }
            restarting.value = restarting.value - id
            if (why != null) report(Problem("Could not restart \u201c$name\u201d", sentence(why)))
        }
    }

    /**
     * Which of the core's answers may replace the state on screen: none
     * while an action (pause, resume, a profile switch) waits for its
     * answer, and none that was asked for before the newest action was
     * shown (see StatusLine).
     */
    private val statusLine: StatusLine<Status> = StatusLine(
        shown = { status.value },
        show = { status.value = it },
        reread = { viewModelScope.launch { refresh() } },
    )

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
    private val saves = SaveQueue(
        shown = { config.value },
        show = { config.value = it },
        send = { new ->
            try {
                val sent = statusLine.mark()
                val r = core.call("PUT", "/v1/config", new.toJson().toString())
                if (r.ok) {
                    // Taken, whatever the answer reads like: the next refresh shows the state.
                    // Its state is not shown over an action's result that is newer than the save.
                    runCatching { Status.parse(r.body) }.onSuccess {
                        saveAnswer = it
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
                core.call("GET", "/v1/config").takeIf { it.ok }?.let { Config.parse(it.body).adoptProfileSwitches() }
            } catch (e: Throwable) {
                // The next refresh shows the core's state.
                null
            }
        },
        unsure = { reread = true },
    )

    /** After a refusal the core could not say what it has: the next refresh reads its configuration again. */
    @Volatile
    private var reread = false

    /**
     * Saves a configuration. The screens show it at once (the person's
     * rule: interactions give an instant, optimistic result); the core
     * then checks and applies it. When the core refuses, the change is
     * undone and a "Could not save" dialog says why; the changes made
     * after the refused one are undone with it and not sent. done gets
     * the core's answer. edit names the editor that made the change
     * ("policy:3"): the dialog then offers "Edit again", which reopens
     * it with what was typed.
     */
    fun save(new: Config, edit: String? = null, done: (Boolean) -> Unit = {}) =
        saveThen(new, edit) { outcome, _ -> done(outcome is SaveQueue.Outcome.Saved) }

    /**
     * The same; ended hears whether the core took the change, refused
     * it, or it went with a refused one before it, and the state the
     * core answered with (null when it gave none).
     */
    private fun saveThen(new: Config, edit: String?, ended: (SaveQueue.Outcome, Status?) -> Unit) {
        val ticket = saves.add(new)
        viewModelScope.launch {
            val (outcome, answer) = saving.withLock {
                withContext(Dispatchers.IO) {
                    saveAnswer = null
                    val how = saves.run(ticket)
                    how to saveAnswer
                }
            }
            when (outcome) {
                is SaveQueue.Outcome.Saved -> Unit
                is SaveQueue.Outcome.Refused -> report(
                    Problem(
                        "Could not save",
                        sentence(outcome.why) + " The change was undone." + SaveQueue.alsoUndone(outcome.later),
                        edit = edit, draft = new.takeIf { edit != null },
                    ),
                )
                // The refusal before it already said so; an editor's
                // draft gets its own dialog, so it can be opened again.
                is SaveQueue.Outcome.Undone -> if (edit != null) {
                    report(Problem("Could not save", SaveQueue.UNDONE_WITH_EARLIER, edit = edit, draft = new))
                }
            }
            ended(outcome, answer)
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

    /** Connected mode: look at the network again now. */
    fun checkHome() {
        viewModelScope.launch {
            withContext(Dispatchers.IO) {
                try {
                    val sent = statusLine.mark()
                    val r = core.call("POST", "/v1/home/check")
                    if (r.ok) statusLine.answer(sent, Status.parse(r.body))
                } catch (e: Throwable) {
                    message.value = e.message ?: e.toString()
                }
            }
        }
    }

    /**
     * The names of the policies the router of this network lets this
     * device copy. The router must be a saved one and run a snake
     * version that offers them.
     */
    suspend fun routerCopies(): Result<List<String>> = withContext(Dispatchers.IO) {
        try {
            val r = core.call("GET", "/v1/home/copies")
            if (r.ok) Result.success(JSONObject(r.body).objects("policies").map { it.optString("name") })
            else Result.failure(Exception(apiError(r.body)))
        } catch (e: Throwable) {
            Result.failure(e)
        }
    }

    /** Pauses routing for this many minutes (0: until resumed): everything goes out directly. */
    fun pause(minutes: Int) = pauseOrResume(
        shown = Paused(if (minutes == 0) "" else java.time.Instant.now().plusSeconds(minutes * 60L).toString()),
        failed = "Could not pause",
    ) { Pause.pause(it, minutes) }

    fun resume() = pauseOrResume(shown = null, failed = "Could not resume") { Pause.resume(it) }

    /** Shows the paused state at once; the core's answer replaces it, or a refusal puts back what was shown. */
    private fun pauseOrResume(shown: Paused?, failed: String, call: (android.content.Context) -> Result<Status>) {
        val mark = statusLine.begin { it.copy(paused = shown) }
        viewModelScope.launch {
            withContext(Dispatchers.IO) { call(getApplication<Application>()) }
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
            val r = core.call("POST", "/v1/snakey/import", JSONObject().put("invite", invite).put("name", deviceName).toString())
            if (r.ok) Result.success(SnakeyImport.parse(r.body)) else Result.failure(Exception(apiError(r.body)))
        } catch (e: Throwable) {
            Result.failure(e)
        }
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
     * Makes a snakey tunnel from a server's invite and saves it. Runs
     * in viewModelScope, not in the screen's scope: rotating the phone
     * makes the activity again, and a cancelled import could leave the
     * server holding a key for a tunnel that was never saved. The form
     * shows "Adding…" at once; the save itself is optimistic
     * (AppModel.save), and a refusal there is undone with a dialog.
     */
    fun addSnakey(invite: String, deviceName: String, name: String) {
        if (inviting.value) return
        inviting.value = true
        inviteComplaint.value = null
        invited.value = null
        viewModelScope.launch {
            importSnakey(invite, deviceName).fold(
                onSuccess = { made ->
                    val (next, t) = config.value.withSnakey(name, made)
                    save(next) { ok ->
                        inviting.value = false
                        if (ok) {
                            if (inviteForms > 0) invited.value = t.id
                            else message.value = "Added \u201c${t.name}\u201d. Its page shows the pin for the server's owner."
                        }
                    }
                },
                onFailure = {
                    inviting.value = false
                    val why = it.message ?: it.toString()
                    if (inviteForms > 0) inviteComplaint.value = why
                    else report(Problem("Could not add the tunnel", sentence(why)))
                },
            )
        }
    }

    /**
     * Snakey servers on this network that wait for a device to pair: found
     * with the system's DNS-SD (PairNearby), the demo asks its sample core.
     * toManage: computers that wait for a device to manage them.
     */
    suspend fun pairNearby(toManage: Boolean = false): Result<List<PairServer>> = withContext(Dispatchers.IO) {
        try {
            if (demo) {
                val r = core.call("GET", if (toManage) "/v1/computers/nearby" else "/v1/snakey/pair/nearby")
                val a = JSONArray(r.body)
                Result.success((0 until a.length()).map { a.getJSONObject(it).let { o -> PairServer(o.optString("name"), o.optString("addr")) } })
            } else {
                Result.success(PairNearby.find(getApplication(), if (toManage) PairNearby.CONTROL_TYPE else PairNearby.SERVICE_TYPE))
            }
        } catch (e: Throwable) {
            Result.failure(e)
        }
    }

    /** Connects to a waiting server (address or "snakey-pair:" line); answers the 7 icons to compare. */
    suspend fun pairJoin(where: String, deviceName: String): Result<PairJoin> = withContext(Dispatchers.IO) {
        try {
            val r = core.call("POST", "/v1/snakey/pair/join", JSONObject().put("where", where).put("name", deviceName).toString())
            if (r.ok) Result.success(PairJoin.parse(r.body)) else Result.failure(Exception(apiError(r.body)))
        } catch (e: Throwable) {
            Result.failure(e)
        }
    }

    /**
     * The person's answer to the icons. On a match on both sides the result
     * is the tunnel to add (nothing is saved); otherwise why not. The call
     * waits for the server's owner to answer too.
     */
    suspend fun pairAnswer(id: String, match: Boolean): Result<SnakeyImport> = withContext(Dispatchers.IO) {
        try {
            val r = core.call("POST", "/v1/snakey/pair/join/${android.net.Uri.encode(id)}/answer", JSONObject().put("match", match).toString())
            val o = JSONObject(r.body)
            when {
                !r.ok -> Result.failure(Exception(apiError(r.body)))
                o.has("error") -> Result.failure(Exception(o.optString("error")))
                o.optString("conf").isEmpty() -> Result.failure(Exception("the server did not answer"))
                else -> Result.success(SnakeyImport.parse(r.body))
            }
        } catch (e: Throwable) {
            Result.failure(e)
        }
    }

    /** Copies the router's policies with these names into this device's list (rules only; in a folder named after the router). */
    fun copyFromRouter(names: List<String>, done: (Boolean) -> Unit = {}) {
        viewModelScope.launch {
            val made = withContext(Dispatchers.IO) {
                try {
                    val r = core.call("POST", "/v1/home/copies", JSONObject().put("names", JSONArray(names)).toString())
                    if (r.ok) {
                        JSONObject(r.body).objects("policies").map(Policy::from)
                    } else {
                        message.value = apiError(r.body)
                        null
                    }
                } catch (e: Throwable) {
                    message.value = e.message ?: e.toString()
                    null
                }
            }
            if (made == null) {
                done(false)
            } else {
                val now = config.value
                save(now.copy(policies = now.policies + made), done = done)
            }
        }
    }

    /** The name the person knows an app by; the package name when it is not installed. */
    fun label(packageName: String): String {
        if (packageName.isEmpty()) return "Unknown app"
        return labels.getOrPut(packageName) {
            val pm = getApplication<Application>().packageManager
            try {
                pm.getApplicationLabel(pm.getApplicationInfo(packageName, 0)).toString()
            } catch (e: PackageManager.NameNotFoundException) {
                packageName
            }
        }
    }

    fun icon(packageName: String): Drawable? {
        if (packageName.isEmpty()) return null
        icons[packageName]?.let { return it }
        return try {
            getApplication<Application>().packageManager.getApplicationIcon(packageName).also { icons[packageName] = it }
        } catch (e: PackageManager.NameNotFoundException) {
            null
        }
    }

    /**
     * The core's check of rule text: colours, problems and suggestions
     * at the cursor (null: none). null when the core cannot check (an
     * older core): the editor then shows plain text.
     */
    suspend fun checkRules(text: String, mode: String, cursor: Int?, apps: String? = null): RuleCheck? = withContext(Dispatchers.IO) {
        try {
            val r = core.call("POST", "/v1/rules/check", RuleCheck.body(text, mode, cursor, apps))
            if (r.ok) RuleCheck.parse(r.body) else null
        } catch (e: Throwable) {
            null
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
