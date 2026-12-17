package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.Executor

class CoreTurnsTest {
    /** The core as the app sees it: a second start while it runs is refused, as snake-core does. */
    private class FakeCore {
        var running = false
        val log = mutableListOf<String>()
        fun start(name: String) {
            if (running) {
                log += "refused $name"
                throw IllegalStateException("already routing")
            }
            running = true
            log += "start $name"
        }
        fun stop() {
            if (running) log += "stop"
            running = false
        }
    }

    /** Turns wait here until the test lets them run, as they wait for the thread in the app. */
    private class Line : Executor {
        private val waiting = ArrayDeque<Runnable>()
        override fun execute(command: Runnable) { waiting.addLast(command) }
        fun runOne() { waiting.removeFirst().run() }
        fun runAll() { while (waiting.isNotEmpty()) runOne() }
    }

    /** What the screen shows, shared by all services as in the app. */
    private class Screen {
        var routing = false
        var starting = false
        var error: String? = null
    }

    /** A VPN service as far as the turns go. */
    private class Service(val name: String, val core: FakeCore, val turns: CoreTurns, val screen: Screen) {
        /** Runs inside the start, after the core was started: what happens on the main thread meanwhile. */
        var meanwhile: () -> Unit = {}

        /** The start throws this after it started the core. */
        var breaks: String? = null

        fun on() {
            screen.starting = true
            screen.error = null
            turns.on(
                who = this,
                begin = { still ->
                    if (still()) {
                        core.start(name)
                        meanwhile()
                        breaks?.let { throw IllegalStateException(it) }
                    }
                },
                shown = { screen.routing = true },
                failed = {
                    screen.error = it.message
                    off()
                },
                ended = { screen.starting = false },
            )
        }

        fun off() {
            turns.off(this) { screen.routing = false }
        }
    }

    private class World {
        val core = FakeCore()
        val line = Line()
        val screen = Screen()
        val turns = CoreTurns({ core.running }, { core.stop() }, turn = line)
        fun service(name: String) = Service(name, core, turns, screen)

        /** The screen says what the core does. */
        fun settled(on: Boolean) {
            line.runAll()
            assertEquals(on, core.running)
            assertEquals(on, screen.routing)
            assertFalse(screen.starting)
        }
    }

    @Test
    fun onStartsAndOffStops() = with(World()) {
        val a = service("a")
        a.on()
        settled(true)
        a.off()
        assertFalse(screen.routing) // at once, before the core's turn
        settled(false)
        assertEquals(listOf("start a", "stop"), core.log)
    }

    @Test
    fun offBeforeTheStartsTurnStartsNothing() = with(World()) {
        val a = service("a")
        a.on()
        a.off()
        settled(false)
        assertEquals(emptyList<String>(), core.log)
    }

    @Test
    fun onOffOnInOneServiceStartsOnce() = with(World()) {
        val a = service("a")
        a.on()
        a.off()
        a.on()
        settled(true)
        assertEquals(listOf("start a"), core.log)
        assertEquals(null, screen.error)
    }

    @Test
    fun offAndOnAfterAStartIsAStopAndAStart() = with(World()) {
        val a = service("a")
        a.on()
        settled(true)
        a.off()
        a.on()
        settled(true)
        assertEquals(listOf("start a", "stop", "start a"), core.log)
    }

    @Test
    fun anOffWhileTheCoreStartsEndsOffAndShowsOff() = with(World()) {
        val a = service("a")
        // The off lands after the start's own last look.
        a.meanwhile = { a.off() }
        a.on()
        settled(false)
        assertEquals(listOf("start a", "stop"), core.log)
    }

    @Test
    fun anOffAndOnWhileTheCoreStartsEndsOn() = with(World()) {
        val a = service("a")
        a.meanwhile = {
            a.meanwhile = {}
            a.off()
            a.on()
        }
        a.on()
        settled(true)
        assertEquals(listOf("start a", "stop", "start a"), core.log)
    }

    @Test
    fun aQuickOffAndOnEndsOnWithTheNewService() = with(World()) {
        val a = service("a")
        val b = service("b")
        a.on()
        settled(true)
        a.off()
        b.on()
        settled(true)
        assertEquals(listOf("start a", "stop", "start b"), core.log)
        assertEquals(null, screen.error)
    }

    @Test
    fun anOldServicesStopLeavesTheNewServicesCoreAndScreenAlone() = with(World()) {
        val a = service("a")
        val b = service("b")
        a.on()
        a.off()
        b.on()
        settled(true)
        // The old service ends for good (onDestroy stops once more).
        a.off()
        settled(true)
        assertEquals(listOf("start b"), core.log)
    }

    @Test
    fun aCoreLeftRunningIsStoppedBeforeTheNextStart() = with(World()) {
        val a = service("a")
        val b = service("b")
        a.on()
        settled(true)
        // "a" went without its stop.
        b.on()
        settled(true)
        assertEquals(null, screen.error)
        assertEquals(listOf("start a", "stop", "start b"), core.log)
        // And "a" cannot stop what "b" started.
        a.off()
        settled(true)
    }

    @Test
    fun aStartThatFailsLeavesNoCoreRunningAndIsTold() = with(World()) {
        val a = service("a")
        a.breaks = "no interface"
        a.on()
        settled(false)
        assertEquals("no interface", screen.error)
    }

    @Test
    fun anOlderStartsFailureIsNotTheAnswerToANewerOn() = with(World()) {
        val a = service("a")
        a.breaks = "no interface"
        a.meanwhile = {
            // Off and on again while the first start is on its way to fail.
            a.meanwhile = {}
            a.breaks = null
            a.off()
            a.on()
            a.breaks = "no interface"
        }
        a.on()
        line.runOne()
        a.breaks = null
        settled(true)
        assertEquals(null, screen.error)
    }

    @Test
    fun startingEndsAfterTheLastStartOnly() = with(World()) {
        val a = service("a")
        a.on()
        a.off()
        a.on()
        line.runOne()
        assertTrue(screen.starting)
        settled(true)
    }

    @Test
    fun whatACallerThrowsDoesNotEndTheTurns() = with(World()) {
        val said = mutableListOf<String>()
        val turns = CoreTurns({ core.running }, { core.stop() }, log = { said += it }, turn = line)
        turns.on(
            who = this,
            begin = { core.start("a") },
            shown = { throw IllegalStateException("screen") },
            failed = {},
            ended = { throw IllegalStateException("end") },
        )
        line.runAll()
        assertTrue(core.running)
        assertEquals(listOf("shown: screen", "ended: end"), said)
    }
}
