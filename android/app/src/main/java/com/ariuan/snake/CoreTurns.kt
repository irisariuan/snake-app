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
 * quick off and on let two starts cross: the later of the two was
 * refused ("already routing") and its clean-up then stopped the core
 * the other had started. In turns, an "on, off, on" is a start, a stop
 * and a start; only the last "on" starts anything; and a service stops
 * only the core it started itself.
 */
class CoreTurns(
    private val running: () -> Boolean,
    private val stopCore: () -> Unit,
    private val log: (String) -> Unit = {},
    private val turn: Executor = Executors.newSingleThreadExecutor { Thread(it, "snake-switch") },
) {
    /** One switch on. */
    private class Wish(val who: Any)

    private val lock = Any()

    /** The last switch on that no switch off followed; null: off. Under [lock]. */
    private var wish: Wish? = null

    /** Who started the core that runs. Read and written in a turn only. */
    private var owner: Any? = null

    /** Starts asked for and not ended yet. */
    private val starts = AtomicInteger()

    /** A start was asked for and has not ended yet ([on]'s `ended` follows once this is false). */
    val busy: Boolean get() = starts.get() > 0

    /**
     * [who] was switched on. When the turn comes, [begin] sets up and
     * starts the core; it gets `still`, which says whether this is
     * still the last wish (no off and no newer on since), and starts
     * nothing when it is not.
     *
     * [shown] is called once the core runs and this is still the last
     * wish: the place to show "on". An off cannot fall between that
     * check and [shown], so "on" is never shown after its "off". A core
     * started for a wish that is gone by then is stopped again.
     *
     * [failed] hears why the start threw, unless a newer wish took its
     * place: an older start's failure is not the answer to a newer
     * "on". No core is left running by a start that threw. [ended] is
     * called after the last start asked for, not after one that
     * another already follows.
     */
    fun on(who: Any, begin: (still: () -> Boolean) -> Unit, shown: () -> Unit, failed: (Throwable) -> Unit, ended: () -> Unit) {
        val mine = Wish(who)
        synchronized(lock) { wish = mine }
        starts.incrementAndGet()
        turn.execute {
            try {
                // Left running by a service that went without its stop.
                if (running()) stopCore()
                owner = null
                begin { synchronized(lock) { wish === mine } }
                val runs = running()
                val kept = synchronized(lock) {
                    if (runs && wish === mine) {
                        quietly("shown", shown)
                        true
                    } else {
                        false
                    }
                }
                if (kept) owner = who else if (runs) stopCore()
            } catch (e: Throwable) {
                try {
                    if (running()) stopCore()
                } catch (again: Throwable) {
                    // The first reason is the one to tell.
                }
                owner = null
                val last = synchronized(lock) {
                    if (wish === mine) {
                        wish = null
                        true
                    } else {
                        false
                    }
                }
                if (last) quietly("failed") { failed(e) } else log("start: ${e.message} (not told: another switch followed)")
            } finally {
                if (starts.decrementAndGet() == 0) quietly("ended", ended)
            }
        }
    }

    /**
     * [who] was switched off. [hidden] is called at once, the place to
     * show "off", unless another's "on" is the last wish. The core is
     * stopped when the turn comes, if [who] started the one that runs
     * then.
     */
    fun off(who: Any, hidden: () -> Unit) {
        synchronized(lock) {
            val last = wish
            if (last == null || last.who === who) {
                wish = null
                quietly("hidden", hidden)
            }
        }
        turn.execute {
            if (owner !== who) return@execute
            owner = null
            try {
                stopCore()
            } catch (e: Throwable) {
                log("stop: ${e.message}")
            }
        }
    }

    /** What a caller's function throws must not end the turns' thread, and with it the app. */
    private fun quietly(what: String, call: () -> Unit) {
        try {
            call()
        } catch (e: Throwable) {
            log("$what: ${e.message}")
        }
    }
}
