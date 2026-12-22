package com.ariuan.snake

import kotlinx.coroutines.flow.MutableStateFlow
import java.util.concurrent.atomic.AtomicInteger

/**
 * The app's switch for routing, between a tap and the VPN service.
 *
 * A tap on asks Android to start the service, and the start reaches the
 * service a moment later (startForegroundService returns at once). A tap
 * off in that moment found no service and was dropped, so the service
 * switched on anyway. Now the switch keeps the last wish: the service
 * goes on with the app's start only if the switch is still on when that
 * start reaches it.
 *
 * Shown at once, as everywhere in the apps: "Starting…" on a tap on,
 * "Off" on a tap off. A start Android refuses is undone and says why.
 * "Starting…" ends once no start of the app's is still on its way to
 * the service and no start runs ([busy]): a start that ended while a
 * newer one was on its way does not clear it.
 */
class VpnSwitch(
    private val routing: MutableStateFlow<Boolean>,
    private val starting: MutableStateFlow<Boolean>,
    private val startError: MutableStateFlow<String?>,
    private val busy: () -> Boolean,
) {
    /** The last tap was "on". */
    @Volatile
    var wanted = false
        private set

    /** The app's starts handed to Android that have not reached the service yet. */
    private val coming = AtomicInteger()

    /** A tap on. [ask] hands the start to Android; what it throws undoes the tap. */
    fun on(ask: () -> Unit) {
        synchronized(this) {
            wanted = true
            startError.value = null
            coming.incrementAndGet()
            starting.value = true
        }
        try {
            ask()
        } catch (e: RuntimeException) {
            // Nothing reaches the service: back to off, with the reason.
            synchronized(this) {
                coming.decrementAndGet()
                wanted = false
                startError.value = refusal(e)
            }
            settle()
        }
    }

    /**
     * A tap off. [service] switches the running service off, null when no
     * service is there yet: the start still on its way then stops when it
     * arrives ([arrived]).
     */
    fun off(service: (() -> Unit)?) {
        synchronized(this) {
            wanted = false
            starting.value = false
        }
        if (service != null) service() else routing.value = false
    }

    /**
     * One of the app's starts reached the service. Called after the service
     * acted on it (started, or stopped because [wanted] was false), so a
     * start it began counts as [busy] here.
     */
    fun arrived() {
        // Never below zero, should a start arrive that was not counted.
        coming.updateAndGet { if (it > 0) it - 1 else 0 }
        settle()
    }

    /**
     * Android does not let Snake run as a VPN (no VPN consent, or not from
     * the background), found before a start was asked for or when one
     * arrived: off, with the reason. [stop] stops what the service began;
     * "Starting…" ends with that start.
     */
    fun refused(reason: String, stop: () -> Unit) {
        wanted = false
        startError.value = reason
        stop()
        settle()
    }

    /** A start ended: "Starting…" ends too, unless another is still to come. */
    fun settle() {
        // Under the lock: a tap on cannot fall between the look and the write.
        synchronized(this) { if (coming.get() == 0 && !busy()) starting.value = false }
    }

    companion object {
        val NO_CONSENT get() = tr("Android did not allow Snake to run as a VPN. Turn it on again from the app.")
        val BACKGROUND get() = tr("Android does not let Snake switch on from the background. Open Snake and switch it on there.")

        /** Why Android did not take the start, in the screen's words. */
        fun refusal(e: RuntimeException): String = when (e) {
            // ForegroundServiceStartNotAllowedException (Android 12+) is one:
            // a foreground service cannot be started from the background.
            // https://developer.android.com/reference/android/content/Context#startForegroundService(android.content.Intent)
            is IllegalStateException -> BACKGROUND
            else -> tr("Android did not start Snake ({0}).", e.message ?: e.javaClass.simpleName)
        }
    }
}
