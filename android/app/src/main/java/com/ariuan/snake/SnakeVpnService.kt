package com.ariuan.snake

import android.app.ForegroundServiceStartNotAllowedException
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import kotlin.concurrent.thread

/**
 * The VPN service: it asks the system for the virtual interface every
 * app's traffic is routed into, hands the interface to the core, and
 * answers what only an app can ask the system:
 *
 *  - protect(): keeps one of the core's own sockets out of the interface
 *    (VpnService.protect).
 *  - appOf(): the app behind a connection (ConnectivityManager
 *    .getConnectionOwnerUid, which only the active VPN app may call).
 *  - gateway and resolvers of the real network under the VPN.
 *
 * Android docs: https://developer.android.com/develop/connectivity/vpn
 */
class SnakeVpnService : VpnService() {
    private lateinit var cm: ConnectivityManager
    private lateinit var power: PowerManager
    private var callbackThread: HandlerThread? = null

    // The core is told of the network on a thread of its own, in the
    // order things happened: a call may wait for the core, and the
    // callback thread must stay free to follow the network.
    private var tellThread: HandlerThread? = null

    @Volatile
    private var tell: Handler? = null

    // The state is looked at on a thread of its own: a look may wait for
    // the core, and one thread that rests costs less than a new one for
    // every look.
    private var stateThread: HandlerThread? = null

    @Volatile
    private var states: Handler? = null
    private val rounds = StateRounds()
    private val report = NetworkReport(
        setOnline = { Snake.core(this).setOnline(it) },
        networkChanged = { Snake.core(this).let { core -> if (core.running) core.networkChanged() } },
    )

    /** The real network the VPN's own traffic leaves through. */
    @Volatile
    private var network: Network? = null

    @Volatile
    var gateway: String = ""
        private set

    @Volatile
    var resolvers: String = ""
        private set

    /** The networks the device is on, which "Route all traffic" leaves alone. */
    private var networks: String = ""

    /** Held while [network] and what is known of it change and the core is told, so the newest comes last. */
    private val networksLock = Any()

    /** Another real network became the best one; the core has not been told yet. Callback thread only. */
    private var moved = false

    /** Whether data costs on [network], and what the core was told. Callback thread only. */
    private var metered = true
    private var toldMetered: Boolean? = null

    private fun tellMetered() {
        if (metered == toldMetered) return
        toldMetered = metered
        val now = metered
        tell?.post { Snake.core(this).setMetered(now) }
    }

    private val names = AppNames(::nameOf)

    // Apps were installed, updated or removed: what was kept about the
    // apps behind user ids may be wrong now (AppNames). The three
    // broadcasts are "protected": only the system can send them.
    // https://developer.android.com/reference/android/content/Intent#ACTION_PACKAGE_ADDED
    private val appsChanged = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = names.forget()
    }

    // The looks that keep the notification true are rare while the
    // screen is off: one at once when it comes on. Only for a receiver
    // registered while running, and only the system can send it.
    // https://developer.android.com/reference/android/content/Intent#ACTION_SCREEN_ON
    private val screenOn = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = startPolling()
    }
    private val lock = Any()
    private var started = false

    /** Counts this service's starts (under [lock]): a failure stops only the start it belongs to. */
    private var begun = 0

    /** The newest start id Android delivered. Main thread only. */
    private var lastStartId = 0

    // The best network that is not a VPN: Android calls onAvailable
    // again whenever another network becomes the best one.
    private val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(n: Network) {
            synchronized(networksLock) {
                if (n != network) moved = true
                network = n
            }
            setUnderlyingNetworks(arrayOf(n))
        }

        // Between onAvailable and onLinkPropertiesChanged, and whenever it
        // changes: nothing large is downloaded where data costs. The core
        // hears that before it moves to the network, and that data is free
        // only afterwards. Mobile data
        // counts in any case, as the apps say so; for the rest, Android's
        // docs: "to query whether a network costs money to the user, do not
        // look at the transport, but instead look at the absence or presence
        // of NET_CAPABILITY_NOT_METERED".
        // https://developer.android.com/reference/android/net/NetworkCapabilities
        override fun onCapabilitiesChanged(n: Network, c: NetworkCapabilities) {
            synchronized(networksLock) { if (n != network) return }
            metered = !c.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) || c.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
            if (metered || !moved) tellMetered()
        }

        // Always follows onAvailable. The core is told of another
        // network only here, when its gateway and resolvers are known.
        override fun onLinkPropertiesChanged(n: Network, lp: LinkProperties) {
            synchronized(networksLock) {
                if (n != network) return
                read(lp)
            }
            if (moved) {
                moved = false
                tell?.post { report.moved() }
                tellMetered()
            }
        }

        // The network the callback follows is gone and no other has
        // taken its place yet (one that already did is not "network"
        // any more): the tunnels stop trying until one is back.
        // Android docs: "Called when a network disconnects or otherwise
        // no longer satisfies this request or callback."
        // https://developer.android.com/reference/android/net/ConnectivityManager.NetworkCallback#onLost(android.net.Network)
        override fun onLost(n: Network) {
            synchronized(networksLock) {
                if (n != network) return
                network = null
                gateway = ""
                resolvers = ""
                tellNetworks("")
            }
            tell?.post { report.lost() }
        }
    }

    private fun read(lp: LinkProperties) {
        resolvers = lp.dnsServers.mapNotNull { it.hostAddress }.joinToString(",")
        gateway = lp.routes.firstOrNull { it.isDefaultRoute && it.gateway is Inet4Address && it.hasGateway() }
            ?.gateway?.hostAddress ?: ""
        tellNetworks(
            lp.routes.filter { !it.isDefaultRoute }
                .mapNotNull { r -> r.destination.address.hostAddress?.let { "$it/${r.destination.prefixLength}" } }
                .distinct().joinToString(","),
        )
    }

    private fun tellNetworks(list: String) = synchronized(networksLock) {
        networks = list
        Snake.networks(list)
    }

    override fun onCreate() {
        super.onCreate()
        cm = getSystemService(ConnectivityManager::class.java)
        power = getSystemService(PowerManager::class.java)
        Snake.service = this
        val t = HandlerThread("snake-network-callback").also { it.start() }
        callbackThread = t
        tellThread = HandlerThread("snake-network").also {
            it.start()
            tell = Handler(it.looper)
        }
        stateThread = HandlerThread("snake-state").also {
            it.start()
            states = Handler(it.looper)
        }
        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        cm.registerBestMatchingNetworkCallback(request, callback, Handler(t.looper))
        // These broadcasts carry the package as data ("package:name"),
        // so the filter must name the scheme to match them. Exported,
        // as the guide says for broadcasts sent by the system:
        // https://developer.android.com/develop/background-work/background-tasks/broadcasts#context-registered-receivers
        val apps = IntentFilter().apply {
            addAction(Intent.ACTION_PACKAGE_ADDED)
            addAction(Intent.ACTION_PACKAGE_REMOVED)
            addAction(Intent.ACTION_PACKAGE_REPLACED)
            addDataScheme("package")
        }
        ContextCompat.registerReceiver(this, appsChanged, apps, ContextCompat.RECEIVER_EXPORTED)
        ContextCompat.registerReceiver(this, screenOn, IntentFilter(Intent.ACTION_SCREEN_ON), ContextCompat.RECEIVER_EXPORTED)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStartId = startId
        if (intent?.action == ACTION_STOP) {
            stopRouting()
            return START_NOT_STICKY
        }
        // The notification's Pause and Resume buttons.
        if (intent?.action == ACTION_PAUSE || intent?.action == ACTION_RESUME) {
            // Tapped just before a stop: a stop does not end the service
            // while a start is still on its way, so this one ends it.
            // Left started, a restart by Android (null intent) would
            // route again after the off.
            if (!synchronized(lock) { started }) {
                stopSelf(startId)
                return START_NOT_STICKY
            }
            val minutes = intent.getIntExtra(EXTRA_MINUTES, 0)
            val resume = intent.action == ACTION_RESUME
            thread(name = "snake-pause") { if (resume) Pause.resume(this) else Pause.pause(this, minutes) }
            return START_STICKY
        }
        // Started by the app's switch, or by the system for always-on
        // VPN (after a restart of the phone, or of the app).
        // Android refuses the notification when the person has not (or no
        // longer) allowed snake as a VPN: say so instead of stopping.
        val fromApp = intent?.action == ACTION_START
        // startForeground throws SecurityException when the type's
        // permission is missing (Android 14+; systemExempted holds for
        // VPN apps set up as a VPN) and ForegroundServiceStartNotAllowedException
        // when Android does not let it start from the background (12+):
        // https://developer.android.com/reference/android/app/Service#startForeground(int,%20android.app.Notification,%20int)
        // https://developer.android.com/develop/background-work/services/fgs/service-types#system-exempted
        // Either way the service cannot run: it stops, says why, and
        // nothing is routed. (The app's own starts ask Android for the
        // VPN consent first, so a refusal for that reason is rare: start().)
        val refusal = try {
            foreground()
            null
        } catch (e: SecurityException) {
            VpnSwitch.NO_CONSENT
        } catch (e: ForegroundServiceStartNotAllowedException) {
            VpnSwitch.BACKGROUND
        }
        if (refusal != null) {
            // A start this service began earlier is ended in its turn
            // (stopRouting), and "Starting…" with it, not before: it may
            // still be under way.
            Snake.switch.refused(refusal) {
                if (synchronized(lock) { started }) stopRouting(startId) else stopSelf(startId)
            }
            if (fromApp) Snake.switch.arrived()
            return START_NOT_STICKY
        }
        // The app's start, after a tap off that came before the start
        // reached the service: the notification had to be shown (a
        // service started with startForegroundService must call
        // startForeground), and now goes away with the service.
        // https://developer.android.com/reference/android/content/Context#startForegroundService(android.content.Intent)
        if (fromApp && !Snake.switch.wanted) {
            stopRouting(startId)
            Snake.switch.arrived()
            return START_NOT_STICKY
        }
        val mine = synchronized(lock) {
            if (started) {
                if (fromApp) Snake.switch.arrived()
                return START_STICKY
            }
            started = true
            ++begun
        }
        Snake.starting.value = true
        Snake.startError.value = null
        // In its turn (CoreTurns): after the stops asked for before,
        // and only if no "off" or newer "on" came meanwhile.
        var always = false
        var lockdown = false
        Snake.turns.on(
            who = this,
            begin = { still ->
                if (connect(still)) {
                    always = isAlwaysOn
                    lockdown = isLockdownEnabled
                }
            },
            // Not after an "off" that came meanwhile (CoreTurns sees to
            // that): the screen would say "on" over a stopped core.
            shown = {
                Snake.routing.value = true
                Snake.alwaysOn.value = always
                Snake.lockdown.value = lockdown
                Snake.startError.value = null
                startPolling()
            },
            // CoreTurns tells only the last wish's failure, so the reason
            // shows at once. The service stops on the main thread, in
            // order with its own starts and stops: a start Android
            // delivered meanwhile (after a quick off and on) is not stopped
            // with this one, and the stop names the newest start id seen,
            // so a start not seen yet keeps the service
            // (Service.stopSelfResult).
            failed = { e ->
                Snake.log("start: ${e.message}")
                Snake.startError.value = e.message ?: e.toString()
                ticker.post {
                    if (synchronized(lock) { started && begun == mine }) stopRouting()
                }
            },
            // "Starting…" ends, unless a newer start of the app's is on its way.
            ended = { Snake.switch.settle() },
        )
        if (fromApp) Snake.switch.arrived()
        return START_STICKY
    }

    /**
     * Sets up the interface and starts the core. false: this "on" was
     * not the last wish any more (still) before or while it was set up;
     * the core does not run then.
     */
    private fun connect(still: () -> Boolean): Boolean {
        // Switched off before the turn came (a quick on and off): no
        // interface is asked for and the core is not started.
        if (!still()) return false
        val core = Snake.core(this)
        // The real network as it is now, before the VPN exists.
        // What the callback was told already is newer.
        synchronized(networksLock) {
            val n = network ?: cm.activeNetwork?.takeIf {
                cm.getNetworkCapabilities(it)?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) == true
            }
            if (n != null) {
                network = n
                cm.getLinkProperties(n)?.let { read(it) }
            }
        }
        val setup = JSONObject(core.tunSetup())
        val builder = Builder()
            .setSession(getString(R.string.app_name))
            .setMtu(setup.getInt("mtu"))
            .addAddress(setup.getString("addr4"), setup.getInt("prefix4"))
            .addAddress(setup.getString("addr6"), setup.getInt("prefix6"))
            // Everything is routed in; the core decides per connection.
            .addRoute("0.0.0.0", 0)
            .addRoute("::", 0)
            // Lookups go to an address inside the interface, where the
            // core answers them through the real network's resolvers.
            .addDnsServer(setup.getString("dns4"))
            .addDnsServer(setup.getString("dns6"))
            // Metered only when the real network is.
            .setMetered(false)
            .setConfigureIntent(
                openApp(),
            )
        network?.let { builder.setUnderlyingNetworks(arrayOf(it)) }
        val pfd = builder.establish()
            ?: throw IllegalStateException(tr("Android has not allowed Snake to be the VPN (or another VPN is set as always-on)"))
        // From here the core owns the descriptor and closes it.
        val atStart = network != null
        synchronized(networksLock) { core.setNetworks(networks) }
        core.start(pfd.detachFd())
        // A new core takes it that there is a network. Read again when
        // the turn comes, so a network that came meanwhile counts.
        tell?.post { report.started(atStart, online = network != null) }
        // Switched off while the interface was being set up.
        if (!still()) {
            core.stop()
            return false
        }
        return true
    }

    /** The app that owns a connection, as the system names it. */
    fun appOf(protocol: Int, srcIp: String, srcPort: Int, dstIp: String, dstPort: Int): String {
        return try {
            val uid = cm.getConnectionOwnerUid(
                protocol,
                InetSocketAddress(InetAddress.getByName(srcIp), srcPort),
                InetSocketAddress(InetAddress.getByName(dstIp), dstPort),
            )
            if (uid == Process.INVALID_UID) "" else names.of(uid)
        } catch (e: Exception) {
            ""
        }
    }

    // Several packages can share one user id: the first in order names
    // them all. System parts without a package get the system's name
    // for the id ("android.uid.system:1000" style).
    // With a package comes the path of its base APK
    // (ApplicationInfo.sourceDir), which rules by file location match.
    private fun nameOf(uid: Int): String {
        val pkg = packageManager.getPackagesForUid(uid)?.minOrNull()
            ?: return packageManager.getNameForUid(uid) ?: "uid:$uid"
        val path = try {
            packageManager.getApplicationInfo(pkg, 0).sourceDir
        } catch (e: Exception) {
            null
        }
        return appAnswer(pkg, path)
    }

    /** Android took the VPN away: another VPN app was started, or the person disconnected it in Settings. */
    override fun onRevoke() {
        // "Calls to this method may not happen on the main thread":
        // https://developer.android.com/reference/android/net/VpnService#onRevoke()
        ticker.post { stopRouting() }
    }

    override fun onDestroy() {
        stopRouting()
        try {
            cm.unregisterNetworkCallback(callback)
        } catch (e: Exception) {
            // Was not registered.
        }
        callbackThread?.quitSafely()
        for (receiver in listOf(appsChanged, screenOn)) {
            try {
                unregisterReceiver(receiver)
            } catch (e: Exception) {
                // Was not registered.
            }
        }
        // What still waits is not told: it would reach the core of a
        // service started after this one.
        tell?.removeCallbacksAndMessages(null)
        tellThread?.quitSafely()
        states?.removeCallbacksAndMessages(null)
        stateThread?.quitSafely()
        if (Snake.service === this) Snake.service = null
        super.onDestroy()
    }

    /**
     * Main thread only. Every stop names a start id, by default the
     * newest one Android delivered: a start not seen yet (a quick off
     * and on, the notification's Stop or Android's revoke landing just
     * before the next start) keeps the service, and arrives. A plain
     * stopSelf() is stopService(), which would drop that start too.
     * https://developer.android.com/reference/android/app/Service#stopSelfResult(int)
     */
    internal fun stopRouting(startId: Int = lastStartId) {
        synchronized(lock) { started = false }
        states?.removeCallbacks(look)
        states?.removeCallbacks(recheck)
        shown = null
        // The core is stopped in its turn and on that thread
        // (CoreTurns), not here: this is the main thread when the
        // switch, the notification or Android ask, and a stop waits
        // inside the core for a start still under way. Only the core
        // this service started is stopped. "Off" shows at once.
        Snake.turns.off(this) {
            Snake.routing.value = false
            Snake.alwaysOn.value = false
            Snake.lockdown.value = false
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        // A newer start not seen yet keeps the service. Never started
        // (0: Android numbers starts from 1), there is nothing to stop.
        if (startId > 0) stopSelf(startId)
    }

    // A VPN app must show a notification that cannot be swiped away
    // while it is active, and be a foreground service.
    private fun foreground() {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, tr("Routing"), NotificationManager.IMPORTANCE_LOW).apply {
                description = tr("Shown while Snake routes this device's traffic")
                setShowBadge(false)
            },
        )
        val n = notification(Status().summary(routing = true).also { shown = it })
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIFICATION, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SYSTEM_EXEMPTED)
        } else {
            startForeground(NOTIFICATION, n)
        }
    }

    /**
     * Brings the app to the front as its icon does. An intent without the
     * launcher's action and category would open a second screen on top.
     */
    private fun openApp(): PendingIntent = PendingIntent.getActivity(
        this, 0,
        packageManager.getLaunchIntentForPackage(packageName) ?: Intent(this, MainActivity::class.java),
        PendingIntent.FLAG_IMMUTABLE,
    )

    private fun notification(summary: StateSummary): Notification {
        val open = openApp()
        val stop = PendingIntent.getService(
            this, 1, Intent(this, SnakeVpnService::class.java).setAction(ACTION_STOP), PendingIntent.FLAG_IMMUTABLE,
        )
        val b = Notification.Builder(this, CHANNEL)
            .setSmallIcon(stateIcon(summary.state))
            .setContentTitle(summary.title)
            .setContentText(summary.text)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
        if (summary.state == SnakeState.PAUSED) {
            val resume = PendingIntent.getService(
                this, 2, Intent(this, SnakeVpnService::class.java).setAction(ACTION_RESUME), PendingIntent.FLAG_IMMUTABLE,
            )
            b.addAction(Notification.Action.Builder(null, tr("Resume"), resume).build())
        } else {
            val pause = PendingIntent.getService(
                this, 3, Intent(this, SnakeVpnService::class.java).setAction(ACTION_PAUSE).putExtra(EXTRA_MINUTES, NOTIFICATION_PAUSE_MINUTES),
                PendingIntent.FLAG_IMMUTABLE,
            )
            b.addAction(Notification.Action.Builder(null, tr("Pause 30 min"), pause).build())
        }
        return b.addAction(Notification.Action.Builder(null, tr("Turn off"), stop).build()).build()
    }

    private val ticker = Handler(android.os.Looper.getMainLooper())
    private val recheck = Runnable { showState(Pause.status(this)) }

    /** Looks at the state now, and from then on as [StateRounds] says. */
    private fun startPolling() {
        states?.post(look)
    }

    /**
     * The core reported something, which may have changed the state. Any
     * thread, also one that holds the core's lock: so it is not asked here,
     * but later, on the thread of the looks.
     */
    fun coreReported() {
        if (synchronized(lock) { !started }) return
        val lit = power.isInteractive
        // Planned and posted in one: a look that ends now plans one too.
        synchronized(rounds) { rounds.heard(SystemClock.uptimeMillis(), lit)?.let { lookIn(it) } }
    }

    private fun lookIn(ms: Long) {
        val h = states ?: return
        h.removeCallbacks(look)
        h.postDelayed(look, ms)
    }

    /** Reads the state while routing, so the notification follows the tunnels. */
    private val look = object : Runnable {
        override fun run() {
            // One line of looks at a time, also after a quick off and on.
            states?.removeCallbacks(this)
            // Switched off, also while it was still starting (the start
            // then posts this after the stop took the looks away): they end here.
            if (synchronized(lock) { !started }) return
            rounds.begins(SystemClock.uptimeMillis())
            val status = Pause.status(this@SnakeVpnService)
            status?.let { showState(it) }
            val state = status?.summary(routing = true)?.state
            val lit = power.isInteractive
            synchronized(rounds) { lookIn(rounds.over(SystemClock.uptimeMillis(), state, lit)) }
        }
    }
    @Volatile private var shown: StateSummary? = null

    /**
     * Shows the state (routing, at home, connecting, trouble, paused) in
     * the notification's icon and words, as the Mac's menu bar icon does.
     * A timed pause is looked at again when it should end.
     */
    fun showState(status: Status?) {
        synchronized(lock) { if (!started) return }
        val summary = (status ?: Status()).summary(routing = true)
        if (summary != shown) {
            shown = summary
            getSystemService(NotificationManager::class.java).notify(NOTIFICATION, notification(summary))
            // The tile follows too, also when the pause ended by itself.
            android.service.quicksettings.TileService.requestListeningState(
                this, android.content.ComponentName(this, PauseTileService::class.java),
            )
        }
        states?.removeCallbacks(recheck)
        val end = status?.paused?.ends ?: return
        val wait = end.toEpochMilli() - System.currentTimeMillis() + 1000
        states?.postDelayed(recheck, wait.coerceAtLeast(1000))
    }

    companion object {
        const val ACTION_START = "com.ariuan.snake.START"
        const val ACTION_STOP = "com.ariuan.snake.STOP"
        const val ACTION_PAUSE = "com.ariuan.snake.PAUSE"
        const val ACTION_RESUME = "com.ariuan.snake.RESUME"
        const val EXTRA_MINUTES = "minutes"
        private const val NOTIFICATION_PAUSE_MINUTES = 30
        private const val CHANNEL = "routing"
        private const val NOTIFICATION = 1

        /** The notification's small icon per state (white on transparent vectors). */
        fun stateIcon(state: SnakeState): Int = when (state) {
            SnakeState.AT_HOME -> R.drawable.ic_state_home
            SnakeState.CONNECTING -> R.drawable.ic_state_sync
            SnakeState.TROUBLE -> R.drawable.ic_state_warning
            SnakeState.PAUSED -> R.drawable.ic_pause
            SnakeState.ROUTING, SnakeState.OFF -> R.drawable.ic_notification
        }

        fun start(context: Context) {
            // Sample data: nothing is routed, so no VPN, no service and
            // none of Android's questions.
            val core = Snake.core(context)
            if (core.demo) {
                core.start(-1)
                Snake.routing.value = true
                return
            }
            // Without the VPN consent the service could not become a
            // foreground service (startForeground throws), and a service
            // started with startForegroundService that does not call it
            // in time makes Android end the app:
            // https://developer.android.com/reference/android/content/Context#startForegroundService(android.content.Intent)
            // So no start is asked for then. The switch's own path asks
            // for the consent before it gets here (VpnService.prepare
            // answers null once the person consented).
            if (VpnService.prepare(context) != null) {
                Snake.switch.refused(VpnSwitch.NO_CONSENT) {}
                return
            }
            // "Starting…" at once; a start Android refuses is undone with its reason.
            Snake.switch.on {
                context.startForegroundService(Intent(context, SnakeVpnService::class.java).setAction(ACTION_START))
            }
        }

        fun stop(context: Context) {
            val core = Snake.core(context)
            if (core.demo) {
                core.stop()
                Snake.routing.value = false
                return
            }
            // "Off" at once. A running service is switched off here (the
            // switch calls this on the main thread). With none yet,
            // the start still on its way stops when it arrives: the switch
            // remembers the "off".
            Snake.switch.off(Snake.service?.let { service -> { service.stopRouting() } })
        }
    }
}
