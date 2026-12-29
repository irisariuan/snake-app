package com.ariuan.snake

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Shows changes of something a helper has at once, and sends them one
 * after another (as the Mac app's EditLine.swift and ServerEdits.swift).
 *
 * A change is an edit, made again on every newer word of the helper, so
 * a refused one leaves the screen and the others stay. It must say what
 * it wants ("the switch is on"), not how to get there from the screen.
 *
 * All of it runs on one thread (the main one); read and send go to
 * another one by themselves.
 */
class EditLine<V : Any>(
    private val scope: CoroutineScope,
    /** Puts the helper's word, with the changes still waiting made on it, on screen (null: nothing is known). */
    private val show: (V?) -> Unit,
    private val read: suspend () -> V,
    /** Readings in a row that may fail before the screen forgets what was there. */
    private val patience: Int = 0,
) {
    /** How a change ended. */
    sealed interface Outcome {
        data object Made : Outcome

        /** The helper has it, but had trouble then, or its answer was lost. */
        data class Trouble(val why: Throwable) : Outcome

        /** Not made; the screen shows the helper's word again. */
        data class Refused(val why: Throwable) : Outcome

        /** Perhaps made: no answer, and the helper could not be asked. */
        data class Unknown(val why: Throwable) : Outcome
    }

    private class Change<V>(val edit: (V) -> V)

    /** Changes wait for their answer. */
    val busy: Boolean get() = pending.isNotEmpty()

    /** Read from other threads too (known). */
    @Volatile
    private var base: V? = null
    private val pending = mutableListOf<Change<V>>()

    /** Changes made and answered so far: a reading asked for before the newest of them is older than the screen. */
    private var changes = 0
    private var asks = 0
    private var newestRead = 0
    private var misses = 0

    /** Fair: the changes take their turns in the order they were made. */
    private val turn = Mutex()

    /** Makes a change; send makes it at the helper and answers what it has then. */
    fun add(edit: (V) -> V, send: suspend () -> V, done: (Outcome) -> Unit) {
        val change = Change(edit)
        changes++
        pending += change
        showNow()
        scope.launch {
            turn.withLock {
                val outcome = try {
                    finish(change, send())
                    Outcome.Made
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Throwable) {
                    val has = attempt { read() }
                    finish(change, has)
                    when {
                        has == null -> Outcome.Unknown(e)
                        edit(has) == has -> Outcome.Trouble(e)
                        else -> Outcome.Refused(e)
                    }
                }
                done(outcome)
            }
        }
    }

    /** Something was changed at the helper by a call of its own (a pairing), with this result. */
    fun took(value: V) {
        changes++
        base = value
        showNow()
    }

    /** What the helper said last, without the changes that wait. */
    val known: V? get() = base

    /**
     * The regular reading: not shown over a change made since it was
     * asked for, nor over a newer reading. Answers why it failed, only
     * where that would have been shown (nothing is known then).
     */
    suspend fun refresh(): Throwable? {
        val mark = changes
        val ask = ++asks
        var why: Throwable? = null
        val value = try {
            read()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            why = e
            null
        }
        if (pending.isNotEmpty() || changes != mark || ask <= newestRead) return null
        newestRead = ask
        if (value == null) {
            if (++misses <= patience && base != null) return null
        } else {
            misses = 0
        }
        base = value
        showNow()
        return why
    }

    private fun finish(change: Change<V>, answer: V?) {
        changes++
        pending -= change
        if (answer != null) base = answer
        showNow()
    }

    private fun showNow() = show(base?.let { b -> pending.fold(b) { v, c -> c.edit(v) } })
}

/** The answer, or null when there was none. */
private suspend fun <T> attempt(call: suspend () -> T): T? = try {
    call()
} catch (e: CancellationException) {
    throw e
} catch (e: Throwable) {
    null
}
