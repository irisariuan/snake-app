package com.ariuan.snake

import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/**
 * The starts and stops of the app's one core: one at a time, in the
 * order they were asked for, on a thread of their own.
 *
 * The VPN service used to start the core on a new thread per start and
 * to stop it on the main thread. A stop waits inside the core for a
 * start still under way, so the main thread could stand still; and a
 * quick off and on let the start of the old service and the start of
 * the new one cross: the later of the two was refused ("already
 * routing") and its service then stopped the core the other had
 * started. In turns, an "on, off, on" is a start, a stop and a start,
 * and a service stops only the core it started itself.
 */
class CoreTurns(
    private val running: () -> Boolean,
    private val stopCore: () -> Unit,
    private val turn: Executor = Executors.newSingleThreadExecutor { Thread(it, "snake-switch") },
) {
    /** Who started the core that runs. Read and written in a turn only. */
    private var owner: Any? = null

    /** Starts asked for and not ended yet. */
    private val starts = AtomicInteger()

    /**
     * [begin] starts the core for [who] when its turn comes; it may
     * leave it stopped (switched off again meanwhile). A start that
     * throws leaves no core running and is told to [failed]. [ended]
     * is called after the last start asked for, not after one that
     * another already follows.
     */
    fun start(who: Any, begin: () -> Unit, failed: (Throwable) -> Unit, ended: () -> Unit) {
        starts.incrementAndGet()
        turn.execute {
            try {
                // Left running by a service that went without its stop.
                if (running()) stopCore()
                owner = null
                begin()
                if (running()) owner = who
            } catch (e: Throwable) {
                try {
                    if (running()) stopCore()
                } catch (again: Throwable) {
                    // The first reason is the one to tell.
                }
                failed(e)
            } finally {
                if (starts.decrementAndGet() == 0) ended()
            }
        }
    }

    /** Stops the core when its turn comes, if [who] started the one that runs then. */
    fun stop(who: Any, failed: (Throwable) -> Unit = {}) {
        turn.execute {
            if (owner !== who) return@execute
            owner = null
            try {
                stopCore()
            } catch (e: Throwable) {
                failed(e)
            }
        }
    }
}
