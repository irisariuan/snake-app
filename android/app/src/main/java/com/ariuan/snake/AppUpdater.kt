package com.ariuan.snake

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.os.Build
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL
import kotlin.coroutines.coroutineContext

/**
 * Finds a newer Snake on GitHub and installs it over this one.
 *
 * It looks once a day while the app is open, and downloads only when the
 * person asks: the app is over 100 MB. The download goes straight into an
 * install session of Android, which takes it only when it is this package,
 * signed with this app's key, and not older: where it came from proves
 * nothing. Main thread only, but for what says otherwise.
 * https://developer.android.com/reference/android/content/pm/PackageInstaller
 */
object AppUpdater {
    enum class Work { LOOKING, DOWNLOADING, INSTALLING }

    /**
     * newest: what GitHub had the last time. done: how much is downloaded,
     * 0 to 1. ask: Android's own question, to be shown while the app is on
     * screen. problem: of the last thing the person asked for.
     */
    data class State(
        val newest: AppRelease? = null,
        val checked: Long? = null,
        val work: Work? = null,
        val done: Float = 0f,
        val ask: Intent? = null,
        val problem: String? = null,
    )

    val state = MutableStateFlow(State())

    /** This app's versionCode; null: built by hand, so nothing can replace it. */
    var mine: Long? = null
        private set

    val behind: AppRelease? get() = state.value.newest?.takeIf { it.code > (mine ?: Long.MAX_VALUE) }

    private const val PREFS = "updates"
    private const val DAY_MS = 86_400_000L
    private const val LOOKS = "looks"
    private const val CHECKED = "checked"
    private const val NUMBER = "number"
    private const val SIZE = "size"

    // The install that waits for its end.
    private const val SESSION = "session"

    // An install was handed to Android. Stays after a failure, as what Android says does not always settle it.
    private const val TRIED = "tried"

    // For the app that replaces this one: this versionCode, and whether routing is on.
    private const val FROM = "from"
    private const val ROUTING = "routing"
    private var opened = false
    private var following: Job? = null

    /** Android's question about the install that waits, and its version: it can be asked again without a download. */
    private var question: Pair<Intent, AppRelease>? = null

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun open(context: Context) {
        if (opened) return
        opened = true
        mine = context.packageManager.getPackageInfo(context.packageName, 0).longVersionCode.takeIf(AppRelease::isRelease)
        val p = prefs(context)
        val number = p.getString(NUMBER, null)?.takeIf { AppRelease.codeOf(it) != null }
        state.value = State(
            newest = number?.let { AppRelease(it, p.getLong(SIZE, 0)) },
            checked = p.getLong(CHECKED, 0).takeIf { it > 0 },
        )
        // Just replaced: the receiver reads what the old app noted first (finished).
        val from = p.getLong(FROM, 0)
        if (from != 0L && from != mine) return
        // An earlier process handed an install to Android, which may still end well.
        if (waiting(context)?.let { standing(context, it) } == null) {
            forget(context)
            p.edit().remove(TRIED).apply()
        }
        follow(context.applicationContext)
    }

    private fun waiting(context: Context): Int? = prefs(context).getInt(SESSION, 0).takeIf { it != 0 }

    private fun standing(context: Context, session: Int): PackageInstaller.SessionInfo? = context.packageManager.packageInstaller.getSessionInfo(session)

    /**
     * Notes whether routing is on, as long as this process lives: what
     * Android said about an install does not always settle it, and the
     * person may switch routing off while Android's question waits.
     * commit(), not apply(): Android ends this process without a word.
     */
    private fun follow(app: Context) {
        val code = mine ?: return
        if (following != null) return
        following = Snake.scope.launch {
            Snake.routing.collect { prefs(app).edit().putLong(FROM, code).putBoolean(ROUTING, it).commit() }
        }
    }

    private fun forget(context: Context) {
        question = null
        prefs(context).edit().remove(SESSION).apply()
    }

    /** Looks by itself once a day: on unless the person turned it off. */
    fun looks(context: Context): Boolean = prefs(context).getBoolean(LOOKS, true)

    fun setLooks(context: Context, on: Boolean) = prefs(context).edit().putBoolean(LOOKS, on).apply()

    /** Also when the clock was set back. */
    fun due(checked: Long?, now: Long): Boolean = checked == null || now - checked !in 0 until DAY_MS

    suspend fun lookIfDue(context: Context) {
        open(context)
        if (looks(context) && due(state.value.checked, System.currentTimeMillis())) look(context, asked = false)
    }

    /** asked: the person did, and hears why it failed. */
    suspend fun look(context: Context, asked: Boolean = true) {
        open(context)
        if (mine == null || state.value.work != null) return
        state.value = state.value.copy(work = Work.LOOKING, problem = if (asked) null else state.value.problem)
        var problem = state.value.problem
        try {
            val found = withContext(Dispatchers.IO) {
                val c = ask(AppRelease.LIST)
                try {
                    AppRelease.newest(c.inputStream.use { String(it.readUpTo(4 shl 20)) })
                } finally {
                    c.disconnect()
                }
            }
            val now = System.currentTimeMillis()
            prefs(context).edit().putLong(CHECKED, now).putString(NUMBER, found?.number).putLong(SIZE, found?.size ?: 0).apply()
            state.value = state.value.copy(newest = found, checked = now)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (asked) problem = e.message ?: e.toString()
        } finally {
            state.value = state.value.copy(work = null, problem = problem)
        }
    }

    /** Android lets this app install apps: the person allows it once, in Android's settings. */
    fun mayInstall(context: Context): Boolean = context.packageManager.canRequestPackageInstalls()

    /** Downloads the newest version and hands it to Android. Goes on when the screen is left. */
    fun update(context: Context) {
        val app = context.applicationContext
        val release = behind ?: return
        if (state.value.work != null) return
        val session = waiting(app)
        val asked = question
        if (session != null && asked != null && asked.second == release && standing(app, session) != null) {
            state.value = state.value.copy(work = Work.INSTALLING, ask = asked.first, problem = null)
            return
        }
        // The answer to an earlier one counts no more.
        forget(app)
        state.value = state.value.copy(work = Work.DOWNLOADING, done = 0f, ask = null, problem = null)
        Snake.scope.launch {
            try {
                val made = withContext(Dispatchers.IO) { fetch(app, release) }
                state.value = state.value.copy(work = Work.INSTALLING)
                // Before the commit: Android may end this process right after it.
                prefs(app).edit().putInt(SESSION, made).putBoolean(TRIED, true).commit()
                withContext(Dispatchers.IO) {
                    app.packageManager.packageInstaller.openSession(made).use { it.commit(answerTo(app, made).intentSender) }
                }
            } catch (e: Exception) {
                failed(app, e.message ?: e.toString())
            }
        }
    }

    private fun failed(context: Context, why: String?) {
        forget(context)
        state.value = state.value.copy(work = null, ask = null, problem = why)
    }

    /**
     * In the new app, once: whether to switch routing on again, and whether
     * it came from Update. Not after an APK installed by hand: what was
     * noted may be from before the phone restarted.
     */
    fun finished(context: Context): Pair<Boolean, Boolean> {
        open(context)
        val p = prefs(context)
        val found = (p.getBoolean(TRIED, false) && p.getBoolean(ROUTING, false)) to (waiting(context) != null)
        p.edit().remove(FROM).remove(ROUTING).remove(TRIED).apply()
        forget(context)
        follow(context.applicationContext)
        return found
    }

    /** Not on the main thread. Returns the install session that holds the whole APK. */
    private suspend fun fetch(context: Context, release: AppRelease): Int {
        val installer = context.packageManager.packageInstaller
        // What an earlier try left.
        installer.mySessions.forEach {
            try {
                installer.abandonSession(it.sessionId)
            } catch (e: SecurityException) {
                // Ended meanwhile.
            }
        }
        val id = installer.createSession(
            PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
                setAppPackageName(context.packageName)
                setSize(release.size)
                setInstallReason(PackageManager.INSTALL_REASON_USER)
                // The person pressed Update. Where Android still wants to ask, it says so (STATUS_PENDING_USER_ACTION).
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) setPackageSource(PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE)
            },
        )
        try {
            installer.openSession(id).use { session ->
                val c = ask(release.download)
                try {
                    session.openWrite("Snake.apk", 0, release.size).use { out ->
                        var got = 0L
                        val part = ByteArray(1 shl 16)
                        c.inputStream.use { input ->
                            while (true) {
                                coroutineContext.ensureActive()
                                val n = input.read(part)
                                if (n < 0) break
                                got += n
                                if (got > release.size) break
                                out.write(part, 0, n)
                                val done = (got * 100 / release.size) / 100f
                                if (done != state.value.done) withContext(Dispatchers.Main) { state.value = state.value.copy(done = done) }
                            }
                        }
                        if (got != release.size) throw Exception(tr("The download is not complete. Try again."))
                        session.fsync(out)
                    }
                } finally {
                    c.disconnect()
                }
            }
            return id
        } catch (e: Throwable) {
            try {
                installer.abandonSession(id)
            } catch (gone: SecurityException) {
                // Android ended it already.
            }
            throw e
        }
    }

    /** Asks GitHub, without an account or a cookie. It sends downloads on to another https address. */
    private fun ask(address: String): HttpURLConnection {
        val c = URL(address).openConnection() as HttpURLConnection
        c.connectTimeout = 30_000
        c.readTimeout = 30_000
        c.useCaches = false
        val code = try {
            c.responseCode
        } catch (e: Exception) {
            c.disconnect()
            throw e
        }
        if (code == HttpURLConnection.HTTP_OK) return c
        c.disconnect()
        throw Exception(
            if (code == 403 || code == 429) tr("GitHub takes no more questions from this network for now. Try again in an hour.")
            else tr("GitHub answered {0}.", code),
        )
    }

    /** Android puts its answer into the intent, so it must be mutable; it names the receiver, which only this app and Android reach. */
    private fun answerTo(context: Context, session: Int): PendingIntent = PendingIntent.getBroadcast(
        context, session, Intent(context, UpdateReceiver::class.java).setAction(UpdateReceiver.ANSWER),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
    )

    /** What Android says about the install. Not after a success: the old app is gone by then. */
    fun answered(context: Context, intent: Intent) {
        open(context)
        // An earlier try that was given up also answers.
        if (intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, 0) != waiting(context)) return
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_SUCCESS -> {}
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val ask = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                val release = behind
                question = if (ask != null && release != null) ask to release else null
                state.value = state.value.copy(work = Work.INSTALLING, ask = ask)
            }
            // Both come as one: the person said no, or Android's check of apps did.
            PackageInstaller.STATUS_FAILURE_ABORTED -> failed(context, tr("The update was not installed: it was cancelled, or Android blocked it."))
            PackageInstaller.STATUS_FAILURE_STORAGE -> failed(context, tr("There is not enough free space for the update."))
            PackageInstaller.STATUS_FAILURE_CONFLICT, PackageInstaller.STATUS_FAILURE_INVALID ->
                failed(context, tr("Android refused the update: it is damaged, or not signed by the developer of this app."))
            else -> failed(context, tr("Android did not install the update: {0}", intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "?"))
        }
    }

    /** Android's question was shown. */
    fun asked() {
        state.value = state.value.copy(ask = null)
    }

    /** Something else went wrong with what the person asked for. */
    fun trouble(why: String) {
        state.value = state.value.copy(problem = why)
    }

    /**
     * The app is on screen and Android's question is not. An answer may
     * never come (the question was left with Home), so the button is
     * offered again, and asks the same question. Not after a yes: a second
     * one disturbs the install. Since Android 14 the session is active from
     * the yes on; before, only the app opened anew tells (the question, in
     * the app's own task, is gone then).
     */
    fun back(context: Context, anew: Boolean = false) {
        if (state.value.work != Work.INSTALLING || state.value.ask != null) return
        val session = standing(context, waiting(context) ?: return)
        if (session == null) failed(context, null)
        else if (question != null && if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) !session.isActive else anew) {
            state.value = state.value.copy(work = null)
        }
    }
}

/** Hears Android's answer to an install, and that this app was replaced. */
class UpdateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ANSWER -> AppUpdater.answered(context, intent)
            // In the new app's process. From here Android lets it start the
            // VPN's service without a screen:
            // https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start#background-start-restriction-exemptions
            Intent.ACTION_MY_PACKAGE_REPLACED -> {
                Phrasebook.load(context)
                val (routing, asked) = AppUpdater.finished(context)
                if (routing) Restart.resume(context)
                if (asked) tell(context)
            }
        }
    }

    /** The old app closed in the middle of its page: says that the new one is there. */
    private fun tell(context: Context) {
        val nm = context.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CHANNEL, tr("Updates"), NotificationManager.IMPORTANCE_DEFAULT))
        nm.notify(
            NOTIFICATION,
            android.app.Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(tr("Snake was updated"))
                .setContentText(tr("Tap to open it."))
                .setAutoCancel(true)
                .setContentIntent(
                    PendingIntent.getActivity(
                        context, 0,
                        Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                        PendingIntent.FLAG_IMMUTABLE,
                    ),
                )
                .build(),
        )
    }

    companion object {
        const val ANSWER = "com.ariuan.snake.UPDATE_ANSWER"
        private const val CHANNEL = "updates"
        private const val NOTIFICATION = 2
    }
}
