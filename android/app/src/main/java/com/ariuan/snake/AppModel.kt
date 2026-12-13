package com.ariuan.snake

import android.app.Application
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.drawable.Drawable
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

/** An installed app, for choosing apps in a policy. */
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

    /** Shown in a dialog until it is closed: something could not be done. */
    val problem = MutableStateFlow<Problem?>(null)

    val demo: Boolean get() = core.demo

    private val labels = ConcurrentHashMap<String, String>()
    private val icons = ConcurrentHashMap<String, Drawable>()

    /** Reads the state again. Called every two seconds while the app is on screen. */
    suspend fun refresh() = withContext(Dispatchers.IO) {
        try {
            val s = core.call("GET", "/v1/status")
            if (s.ok) status.value = Status.parse(s.body)
            val r = core.call("GET", "/v1/records")
            if (r.ok) records.value = Record.parseList(r.body).sortedByDescending { it.time }
            if (!loaded.value) {
                val c = core.call("GET", "/v1/config")
                if (c.ok) {
                    config.value = Config.parse(c.body)
                    loaded.value = true
                } else {
                    message.value = apiError(c.body)
                }
            }
        } catch (e: Throwable) {
            message.value = e.message ?: e.toString()
        }
    }

    /** Saves a configuration; the core checks it and applies it at once. */
    fun save(new: Config, done: (Boolean) -> Unit = {}) {
        viewModelScope.launch {
            val ok = withContext(Dispatchers.IO) {
                try {
                    val r = core.call("PUT", "/v1/config", new.toJson().toString())
                    if (r.ok) {
                        // The core may complete what it was given (an
                        // older form moved, a folder added), so its
                        // copy is the one shown.
                        val c = core.call("GET", "/v1/config")
                        config.value = if (c.ok) Config.parse(c.body) else new
                        status.value = Status.parse(r.body)
                    } else {
                        problem.value = Problem("Could not save", sentence(apiError(r.body)))
                    }
                    r.ok
                } catch (e: Throwable) {
                    problem.value = Problem("Could not save", sentence(e.message ?: e.toString()))
                    false
                }
            }
            done(ok)
        }
    }

    /** Connected mode: look at the network again now. */
    fun checkHome() {
        viewModelScope.launch {
            withContext(Dispatchers.IO) {
                try {
                    val r = core.call("POST", "/v1/home/check")
                    if (r.ok) status.value = Status.parse(r.body)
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
    fun pause(minutes: Int) = pauseOrResume { Pause.pause(it, minutes) }

    fun resume() = pauseOrResume { Pause.resume(it) }

    private fun pauseOrResume(call: (android.content.Context) -> Result<Status>) {
        viewModelScope.launch {
            withContext(Dispatchers.IO) { call(getApplication<Application>()) }
                .onSuccess { status.value = it }
                .onFailure { message.value = it.message ?: it.toString() }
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
                save(now.copy(policies = now.policies + made), done)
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
    suspend fun checkRules(text: String, mode: String, cursor: Int?): RuleCheck? = withContext(Dispatchers.IO) {
        try {
            val r = core.call("POST", "/v1/rules/check", RuleCheck.body(text, mode, cursor))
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
