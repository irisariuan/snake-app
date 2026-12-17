package com.ariuan.snake

import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.Executor

class VpnSwitchTest {
    /** Turns wait here until the test lets them run, as they wait for their thread in the app. */
    private class Line : Executor {
        private val waiting = ArrayDeque<Runnable>()
        override fun execute(command: Runnable) { waiting.addLast(command) }
        fun runAll() { while (waiting.isNotEmpty()) waiting.removeFirst().run() }
    }

    /**
     * The app: the switch, the core's turns and the VPN service as far as
     * starts and stops go. A tap on queues the app's start the way
     * startForegroundService does: it reaches the service later
     * ([deliver]). The service's steps follow SnakeVpnService.onStartCommand.
     * Start ids follow Android: each start gets the next id, and
     * stopSelf(id) stops the service only when id is the newest start
     * handed out, so a start not delivered yet keeps it.
     */
    private class App {
        val routing = MutableStateFlow(false)
        val starting = MutableStateFlow(false)
        val error = MutableStateFlow<String?>(null)
        var running = false
        val log = mutableListOf<String>()
        val line = Line()
        val turns = CoreTurns(running = { running }, stopCore = { running = false; log += "stop" }, turn = line)
        val switch = VpnSwitch(routing, starting, error, busy = { turns.busy })

        /** The starts handed to Android, not delivered yet (their start ids). */
        val queued = ArrayDeque<Int>()

        /** Which queued start ids are the notification's Pause. */
        val pauses = mutableSetOf<Int>()

        /** The newest start id Android handed out. */
        var issued = 0

        /** The one service instance, once Android created it. */
        var service: Service? = null

        /** Android refuses the next start with this (null: takes it). */
        var askThrows: RuntimeException? = null

        /** startForeground throws (no VPN consent). */
        var noConsent = false

        inner class Service {
            var started = false

            /** The newest start id delivered (SnakeVpnService.lastStartId). */
            var lastStartId = 0

            fun startCommand(fromApp: Boolean) {
                if (noConsent) {
                    switch.refused("no consent") { if (started) stopRouting() else stopSelf(lastStartId) }
                    if (fromApp) switch.arrived()
                    return
                }
                if (fromApp && !switch.wanted) {
                    stopRouting()
                    switch.arrived()
                    return
                }
                if (started) {
                    if (fromApp) switch.arrived()
                    return
                }
                started = true
                starting.value = true
                turns.on(
                    who = this,
                    begin = { still -> if (still()) { running = true; log += "start" } },
                    shown = { routing.value = true },
                    failed = { stopRouting() },
                    ended = { switch.settle() },
                )
                if (fromApp) switch.arrived()
            }

            fun stopRouting(startId: Int = lastStartId) {
                started = false
                turns.off(this) { routing.value = false }
                if (startId > 0) stopSelf(startId)
            }

            // Android stops the service (its record, whichever instance
            // asks) only when startId is the newest start handed out.
            // A plain stopSelf() (stopService) would stop it in any case
            // and drop the starts not delivered yet with it.
            fun stopSelf(startId: Int) {
                if (startId == issued) service = null
            }

            /**
             * Plain stopSelf(): stops in any case, dropping the starts not
             * delivered. Unused on purpose: swap it into [stopRouting] to
             * see the tests catch the old behaviour.
             */
            fun stopService() {
                service = null
                queued.clear()
            }
        }

        fun tapOn() = switch.on {
            askThrows?.let { throw it }
            queued.addLast(++issued)
        }

        /** The notification's Pause button. */
        fun queuePause() {
            queued.addLast(++issued)
            pauses += issued
        }

        fun tapOff() = switch.off(service?.let { s -> { s.stopRouting() } })

        /** Android hands the oldest queued start to the service (made first if there is none). */
        fun deliver() {
            val id = queued.removeFirst()
            val s = service ?: Service().also { service = it }
            s.lastStartId = id
            if (pauses.remove(id)) {
                if (!s.started) s.stopSelf(id)
                return
            }
            s.startCommand(fromApp = true)
        }

        fun settled(on: Boolean) {
            line.runAll()
            assertEquals(on, running)
            assertEquals(on, routing.value)
            assertFalse(starting.value)
        }
    }

    @Test
    fun onShowsStartingAtOnceAndEndsOn() = with(App()) {
        tapOn()
        assertTrue(starting.value)
        deliver()
        assertTrue(starting.value)
        settled(true)
        assertNull(error.value)
    }

    // The bug: the off found no service yet and was dropped, so the start
    // that arrived afterwards switched routing on.
    @Test
    fun offBeforeTheStartReachesTheServiceStaysOff() = with(App()) {
        tapOn()
        tapOff()
        assertFalse(starting.value) // "Off" at once
        deliver()
        settled(false)
        assertEquals(emptyList<String>(), log)
        assertNull(service)
    }

    @Test
    fun onOffOnBeforeDeliveryStartsOnce() = with(App()) {
        tapOn()
        tapOff()
        tapOn()
        deliver()
        deliver()
        settled(true)
        assertEquals(listOf("start"), log)
    }

    @Test
    fun aStartThatEndsWhileANewerOneIsOnItsWayKeepsStarting() = with(App()) {
        tapOn()
        deliver()
        tapOff()
        tapOn()
        // The first start's turn ends (stopped by the off); the newer start has not arrived.
        line.runAll()
        assertTrue(starting.value)
        assertFalse(routing.value)
        deliver()
        settled(true)
        assertEquals(listOf("start"), log)
    }

    @Test
    fun aSecondStartArrivingAfterTheFirstEndedClearsStarting() = with(App()) {
        tapOn()
        tapOff()
        tapOn()
        deliver()
        line.runAll() // the first start's turn ends, the second start is still coming
        assertTrue(starting.value)
        deliver() // already started: nothing more to do
        settled(true)
    }

    @Test
    fun offWhileTheServiceRunsStopsIt() = with(App()) {
        tapOn()
        deliver()
        settled(true)
        tapOff()
        assertFalse(routing.value)
        settled(false)
        assertEquals(listOf("start", "stop"), log)
    }

    // A stop on the running service (Android's revoke, the notification's
    // Stop) while a start it has not seen is on its way: the start is
    // kept and arrives. A plain stopSelf() (stopService) would have
    // dropped it and left "Starting…" on.
    @Test
    fun aStopKeepsAStartNotSeenYet() = with(App()) {
        tapOn()
        deliver()
        settled(true)
        tapOn() // already on: Android still hands it over
        service!!.stopRouting()
        assertTrue(service != null)
        assertEquals(1, queued.size)
        deliver()
        settled(true)
        assertEquals(listOf("start", "stop", "start"), log)
    }

    // The notification's Pause tapped just before a stop: it ends the
    // service when it arrives, so nothing is left started after the off.
    @Test
    fun aPauseArrivingAfterAStopEndsTheService() = with(App()) {
        tapOn()
        deliver()
        settled(true)
        queuePause()
        service!!.stopRouting()
        assertTrue(service != null)
        deliver()
        assertNull(service)
        settled(false)
    }

    @Test
    fun theStopOfTheNewestStartEndsTheService() = with(App()) {
        tapOn()
        tapOn() // already on: Android still hands it over
        deliver()
        service!!.stopRouting() // sees only the first start
        assertTrue(service != null)
        deliver()
        tapOff()
        assertNull(service)
    }

    @Test
    fun offWhileTheStartWaitsForItsTurnShowsOffAtOnce() = with(App()) {
        tapOn()
        deliver()
        tapOff()
        assertFalse(starting.value)
        settled(false)
        assertEquals(emptyList<String>(), log)
    }

    @Test
    fun aStartAndroidRefusesIsUndoneWithItsReason() = with(App()) {
        askThrows = IllegalStateException("not allowed")
        tapOn()
        assertFalse(starting.value)
        assertFalse(switch.wanted)
        assertTrue(error.value!!.contains("background"))
        settled(false)
    }

    @Test
    fun aBackgroundRefusalSaysToOpenSnake() {
        assertEquals(VpnSwitch.BACKGROUND, VpnSwitch.refusal(IllegalStateException("from the background")))
    }

    // No VPN consent when the app is about to start: no start is asked for
    // (the service could not call startForeground), and the reason shows.
    @Test
    fun aRefusalBeforeAnyStartShowsOffAndTheReason() = with(App()) {
        switch.refused(VpnSwitch.NO_CONSENT) {}
        assertEquals(VpnSwitch.NO_CONSENT, error.value)
        assertFalse(switch.wanted)
        assertTrue(queued.isEmpty())
        settled(false)
        // The next tap on starts as usual and clears the reason.
        tapOn()
        assertNull(error.value)
        deliver()
        settled(true)
    }

    @Test
    fun otherRefusalsSayAndroidsReason() {
        val text = VpnSwitch.refusal(SecurityException("no such service"))
        assertTrue(text.contains("no such service"))
    }

    // The second bug: "Starting…" went off while a start this service had
    // begun was still under way.
    @Test
    fun noConsentWhileAStartIsUnderWayKeepsStartingUntilItEnds() = with(App()) {
        tapOn()
        deliver()
        noConsent = true
        // The system starts the service again (always-on) and startForeground throws.
        service!!.startCommand(fromApp = false)
        assertEquals("no consent", error.value)
        assertTrue(starting.value) // the start is still waiting for its turn
        settled(false)
        assertEquals(emptyList<String>(), log)
    }

    @Test
    fun noConsentForTheAppsStartEndsStarting() = with(App()) {
        noConsent = true
        tapOn()
        deliver()
        assertFalse(starting.value)
        assertEquals("no consent", error.value)
        settled(false)
    }

    @Test
    fun anUncountedArrivalDoesNotGoBelowZero() = with(App()) {
        switch.arrived()
        tapOn()
        line.runAll()
        assertTrue(starting.value) // its start is still coming
        deliver()
        settled(true)
    }
}
