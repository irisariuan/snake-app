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
        fun runAll() { while (waiting.isNotEmpty()) waiting.removeFirst().run() }
    }

    /** A VPN service as far as the turns go: on, off, and what it heard. */
    private class Service(val name: String, val core: FakeCore, val turns: CoreTurns) {
        var started = false
        var failed: String? = null
        var ended = 0
        fun on() {
            started = true
            turns.start(
                who = this,
                begin = {
                    if (started) {
                        core.start(name)
                        if (!started) core.stop()
                    }
                },
                failed = { failed = it.message },
                ended = { ended++ },
            )
        }
        fun off() {
            started = false
            turns.stop(this)
        }
    }

    private fun setUp(): Triple<FakeCore, Line, CoreTurns> {
        val core = FakeCore()
        val line = Line()
        return Triple(core, line, CoreTurns({ core.running }, { core.stop() }, line))
    }

    @Test
    fun onStartsAndOffStops() {
        val (core, line, turns) = setUp()
        val a = Service("a", core, turns)
        a.on()
        line.runAll()
        assertTrue(core.running)
        a.off()
        line.runAll()
        assertFalse(core.running)
        assertEquals(listOf("start a", "stop"), core.log)
    }

    @Test
    fun offBeforeTheStartsTurnStartsNothing() {
        val (core, line, turns) = setUp()
        val a = Service("a", core, turns)
        a.on()
        a.off()
        line.runAll()
        assertFalse(core.running)
        assertEquals(emptyList<String>(), core.log)
    }

    @Test
    fun aQuickOffAndOnEndsOnWithTheNewService() {
        val (core, line, turns) = setUp()
        val a = Service("a", core, turns)
        val b = Service("b", core, turns)
        a.on()
        line.runAll()
        // Off and on again before the core got to either.
        a.off()
        b.on()
        line.runAll()
        assertTrue(core.running)
        assertEquals(listOf("start a", "stop", "start b"), core.log)
        assertEquals(null, b.failed)
    }

    @Test
    fun anOldServicesStopLeavesTheNewServicesCoreAlone() {
        val (core, line, turns) = setUp()
        val a = Service("a", core, turns)
        val b = Service("b", core, turns)
        a.on()
        a.off()
        b.on()
        line.runAll()
        assertTrue(core.running)
        // The old service ends for good (onDestroy stops once more).
        a.off()
        line.runAll()
        assertTrue(core.running)
        assertEquals(listOf("start b"), core.log)
    }

    @Test
    fun aCoreLeftRunningIsStoppedBeforeTheNextStart() {
        val (core, line, turns) = setUp()
        val a = Service("a", core, turns)
        val b = Service("b", core, turns)
        a.on()
        line.runAll()
        // "a" went without its stop.
        b.on()
        line.runAll()
        assertTrue(core.running)
        assertEquals(null, b.failed)
        assertEquals(listOf("start a", "stop", "start b"), core.log)
        // And "a" cannot stop what "b" started.
        a.off()
        line.runAll()
        assertTrue(core.running)
    }

    @Test
    fun aStartThatFailsLeavesNoCoreRunningAndIsTold() {
        val (core, line, turns) = setUp()
        var failed: String? = null
        turns.start(
            who = this,
            begin = {
                core.start("a")
                throw IllegalStateException("no interface")
            },
            failed = { failed = it.message },
            ended = {},
        )
        line.runAll()
        assertFalse(core.running)
        assertEquals("no interface", failed)
    }

    @Test
    fun endedIsToldAfterTheLastStartOnly() {
        val (core, line, turns) = setUp()
        val a = Service("a", core, turns)
        val b = Service("b", core, turns)
        a.on()
        a.off()
        b.on()
        // "a" and "b" share what the screen shows as "starting".
        var ended = 0
        turns.start(who = b, begin = {}, failed = {}, ended = { ended++ })
        line.runAll()
        assertEquals(0, a.ended)
        assertEquals(0, b.ended)
        assertEquals(1, ended)
    }
}
