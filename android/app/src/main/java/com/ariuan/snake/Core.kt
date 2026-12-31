package com.ariuan.snake

import android.app.Application
import android.content.Context
import android.os.SystemClock
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import org.json.JSONObject
import java.io.File
import java.time.Instant
import java.time.ZoneId

/** One answer of the core's local API. */
data class ApiResult(val status: Int, val body: String) {
    val ok: Boolean get() = status in 200..299
}

/**
 * The routing core (snake-core, package mobile). The real one is the Go
 * library inside the app (flavor "full"); the "demo" flavor has sample
 * data and routes nothing.
 */
interface CoreApi {
    /** Sample data: no VPN is set up. */
    val demo: Boolean
    val version: String

    /** One request of the local API, for example call("GET", "/v1/status"). */
    fun call(method: String, path: String, body: String? = null): ApiResult

    /** JSON with the addresses the VPN interface must get (mobile.TunSetup). */
    fun tunSetup(): String

    /** Routes what arrives on the VPN interface. The core closes the descriptor. */
    fun start(tunFd: Int)
    fun stop()
    val running: Boolean
    fun networkChanged()

    /** The networks the device is on ("192.168.1.0/24"), separated by commas: mobile.Core.SetNetworks. */
    fun setNetworks(networks: String)

    /** The device lost its real network (false) or has one again (true): mobile.Core.SetOnline. */
    fun setOnline(online: Boolean)

    /** Whether data costs on this network; until told, the core takes it that it does: mobile.Core.SetMetered. */
    fun setMetered(metered: Boolean)

    /** The phone's time zone and how many seconds it is ahead of UTC now: mobile.Core.SetZone. */
    fun setZone(name: String, ahead: Int)
}

/**
 * Tells the core the time zone, by which rules go that ask for the time or
 * start by the clock: without it they go by UTC. The core keeps it in memory
 * only, and it is not logged.
 */
fun CoreApi.tellZone(zone: ZoneId = ZoneId.systemDefault(), now: Instant = Instant.now()) = setZone(zone.id, zone.rules.getOffset(now).totalSeconds)

/** Stands in for a core that did not open: every call says why, so the app opens and can show it. */
class UnopenedCore(val why: String) : CoreApi {
    override val demo: Boolean get() = false
    override val version: String get() = ""
    override val running: Boolean get() = false

    override fun call(method: String, path: String, body: String?) = ApiResult(500, JSONObject().put("error", why).toString())
    override fun tunSetup(): String = throw IllegalStateException(why)
    override fun start(tunFd: Int): Unit = throw IllegalStateException(why)
    override fun stop() = Unit
    override fun networkChanged() = Unit
    override fun setNetworks(networks: String) = Unit
    override fun setOnline(online: Boolean) = Unit
    override fun setMetered(metered: Boolean) = Unit
    override fun setZone(name: String, ahead: Int) = Unit
}

/** What the core asks the app (snake-core mobile.Host). */
interface CoreHost {
    fun protect(fd: Int): Boolean
    fun app(protocol: Int, srcIp: String, srcPort: Int, dstIp: String, dstPort: Int): String
    fun gateway(): String
    fun resolvers(): String
    fun log(line: String)
}

/** The app's one core and what the VPN service tells the screens. */
object Snake : CoreHost {
    @Volatile
    private var coreOrNull: CoreApi? = null

    /** What stands in for the core that did not open, and when that was. */
    @Volatile
    private var unopened: Pair<UnopenedCore, Long>? = null

    /** The core's starts and stops take turns here, away from the main thread. */
    val turns = CoreTurns(running = { coreOrNull?.running == true }, stopCore = { coreOrNull?.stop() }, log = { log(it) })

    /** The running VPN service, which answers the core's questions. */
    @Volatile
    var service: SnakeVpnService? = null

    /** Routing is on (or, in the demo, switched on). */
    val routing = MutableStateFlow(false)

    /** Being switched on right now. */
    val starting = MutableStateFlow(false)

    /** Why the last start failed. */
    val startError = MutableStateFlow<String?>(null)

    /** The app's on/off switch: what the last tap asked for, shown at once. */
    val switch = VpnSwitch(routing, starting, startError, busy = { turns.busy })

    /** The system's always-on and "block connections without VPN" settings, known while routing. */
    val alwaysOn = MutableStateFlow(false)
    val lockdown = MutableStateFlow(false)

    /** For what must end also when the screen is gone meanwhile. */
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /** This phone's model on screen; null while no screen is. The process can outlive its screens (the VPN). Main thread only. */
    var screen: AppModel? = null

    /** What could not be done on a computer: waits here until a screen shows it. */
    val computerProblems = Channel<Problem>(Channel.UNLIMITED)

    private var computersOrNull: ComputersModel? = null

    /** The computers this phone manages. Main thread only. */
    fun computers(context: Context): ComputersModel = computersOrNull ?: run {
        val app = context.applicationContext as Application
        ComputersModel(app, CoreCalls({ core(app) }), scope, { computerProblems.trySend(it) }).also { computersOrNull = it }
    }

    private var syncOrNull: SyncModel? = null

    /** This phone's sync. Main thread only. */
    fun sync(context: Context): SyncModel = syncOrNull ?: run {
        val app = context.applicationContext
        SyncModel(CoreCalls({ core(app) }), scope) { computerProblems.trySend(it) }.also { syncOrNull = it }
    }

    private val logLines = ArrayDeque<String>()

    /** The networks the device is on changed. Nothing to tell before there is a core: its start is told. */
    fun networks(list: String) {
        coreOrNull?.setNetworks(list)
    }

    fun core(context: Context): CoreApi {
        coreOrNull?.let { return it }
        lately()?.let { return it }
        synchronized(this) {
            coreOrNull?.let { return it }
            lately()?.let { return it }
            val c = try {
                CoreFactory.create(File(context.applicationContext.filesDir, "core"), this)
            } catch (e: Exception) {
                // Its file cannot be read. Said on the Overview page as
                // long as it is so; tried again in a moment.
                val failed = UnopenedCore(e.message ?: e.toString())
                if (failed.why != unopened?.first?.why) log("core: ${failed.why}")
                unopened = failed to SystemClock.elapsedRealtime()
                startError.value = failed.why
                return failed
            }
            unopened?.let { startError.compareAndSet(it.first.why, null) }
            unopened = null
            coreOrNull = c
            return c
        }
    }

    /** The stand-in of a try less than two seconds ago: each reads the whole file, for some callers on the main thread. */
    private fun lately(): CoreApi? = unopened?.takeIf { SystemClock.elapsedRealtime() - it.second < 2_000 }?.first

    fun logText(): String = synchronized(logLines) { logLines.joinToString("\n") }

    override fun protect(fd: Int): Boolean = service?.protect(fd) ?: false

    override fun app(protocol: Int, srcIp: String, srcPort: Int, dstIp: String, dstPort: Int): String =
        service?.appOf(protocol, srcIp, srcPort, dstIp, dstPort) ?: ""

    override fun gateway(): String = service?.gateway ?: ""

    override fun resolvers(): String = service?.resolvers ?: ""

    override fun log(line: String) {
        android.util.Log.i("snake", line)
        synchronized(logLines) {
            logLines.addLast(line)
            while (logLines.size > 300) logLines.removeFirst()
        }
    }
}
