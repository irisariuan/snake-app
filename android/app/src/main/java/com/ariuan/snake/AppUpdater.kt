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
    private const val INSTALLING = "installing"
    private var opened = false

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
        state.value = state.value.copy(work = Work.DOWNLOADING, done = 0f, ask = null, problem = null)
        Snake.scope.launch {
            try {
                val session = withContext(Dispatchers.IO) { fetch(app, release) }
                state.value = state.value.copy(work = Work.INSTALLING)
                // Before the commit: Android may end this process right after it.
                Restart.remember(app)
                prefs(app).edit().putBoolean(INSTALLING, true).commit()
                withContext(Dispatchers.IO) {
                    app.packageManager.packageInstaller.openSession(session).use { it.commit(answerTo(app, session).intentSender) }
                }
            } catch (e: Exception) {
                failed(app, e.message ?: e.toString())
            }
        }
    }

    private fun failed(context: Context, why: String?) {
        Restart.forget(context)
        prefs(context).edit().remove(INSTALLING).apply()
        state.value = state.value.copy(work = null, ask = null, problem = why)
    }

    /** In the new app: it came from Update, not from outside the app. True once. */
    fun finished(context: Context): Boolean {
        val p = prefs(context)
        if (!p.getBoolean(INSTALLING, false)) return false
        p.edit().remove(INSTALLING).apply()
        return true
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
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_SUCCESS -> {}
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val ask = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                state.value = state.value.copy(work = Work.INSTALLING, ask = ask)
            }
            // The person said no to Android's question.
            PackageInstaller.STATUS_FAILURE_ABORTED -> failed(context, null)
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

    /**
     * The app is on screen again and Android's question is gone: an answer
     * may never come (the question was left with Home), so the button is
     * offered again. The next try ends the session that waits.
     */
    fun back() {
        if (state.value.work == Work.INSTALLING && state.value.ask == null) state.value = state.value.copy(work = null)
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
                Restart.resumeIfAsked(context)
                if (AppUpdater.finished(context)) tell(context)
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
