package com.ariuan.snake

/**
 * The order of the changes the app shows at once and saves behind the
 * scenes (the rule for every client: an action shows its result
 * instantly, and a refusal puts it back with the reason).
 *
 * Every change is put on screen when it is made (add) and saved when
 * its turn comes (run). Two rules keep the screen and the core in step:
 *
 *  - The core's copy of a saved configuration only replaces what is on
 *    screen when no change was shown after it. Otherwise the newer
 *    change would flick back until its own save is through.
 *  - When the core refuses a save, the screen goes back to what the
 *    core has, and the changes shown after the refused one go with it,
 *    since they were made on top of it. Their saves are not sent: each
 *    would carry the refused change to the core again.
 *
 * The screen and the core are functions, so the order can be tested
 * without either.
 */
class SaveQueue<C>(
    /** The configuration on screen. */
    private val shown: () -> C,
    /** Puts one on screen. */
    private val show: (C) -> Unit,
    /** Saves one at the core: null when the core took it, else its reason. */
    private val send: (C) -> String?,
    /** The configuration the core has; null when it cannot be asked. */
    private val saved: () -> C?,
    /** What the core has (first) is what was sent, as the core saves it: only the answer to the save was lost. */
    private val holds: (C, C) -> Boolean = { has, sent -> has == sent },
    /**
     * After a refusal the core could not say what it has: the screen
     * shows what it showed before the change, which may not be what the
     * core has (a save can fail on the way back, after the core took
     * it). Read it again when the core can be asked.
     */
    private val unsure: () -> Unit = {},
    /**
     * The screen already shows a configuration read from the core
     * (false for the app: showRead says when it does).
     */
    read: Boolean = false,
) {
    /**
     * The screen shows a configuration that was read from the core.
     * Until then it shows the app's empty one, and a change saved on
     * top of that would replace everything the core has (every tunnel
     * and policy) with the empty one plus the change.
     */
    private var read = read

    /** One change on screen, waiting for the core's word. */
    class Ticket<C> internal constructor(
        internal val number: Int,
        internal val round: Int,
        internal val new: C,
        internal val before: C,
        /** Made before the first reading: not shown, not to be sent. */
        internal val early: Boolean = false,
    )

    /** How a save ended. */
    sealed interface Outcome {
        data object Saved : Outcome

        /** The core's reason, and how many later changes were undone with this one. */
        data class Refused(val why: String, val later: Int) : Outcome

        /** Perhaps saved: no answer, and the core cannot say what it has. The screen shows what it showed before. */
        data class Unknown(val why: String, val later: Int) : Outcome

        /** Not sent: a change before it was refused, and this one was made on top of it. */
        data object Undone : Outcome
    }

    /** Changes shown so far, and refusals so far. */
    private var made = 0
    private var rounds = 0

    /** Changes shown whose save has not ended yet. */
    private var waiting = 0

    /** Puts a configuration on screen now. Any thread. */
    @Synchronized
    fun add(new: C): Ticket<C> {
        // Made on top of the app's empty configuration: not shown, and
        // run answers with a refusal instead of sending it.
        if (!read) return Ticket(made, rounds, new, shown(), early = true)
        val before = shown()
        show(new)
        made++
        waiting++
        return Ticket(made, rounds, new, before)
    }

    /**
     * Saves one change. Call it for every ticket, in the order of add,
     * one at a time, off the main thread (it waits for the core).
     */
    fun run(ticket: Ticket<C>): Outcome {
        if (ticket.early) return Outcome.Refused(NOT_READ_YET, 0)
        return try {
            save(ticket)
        } finally {
            synchronized(this) { waiting-- }
        }
    }

    private fun save(ticket: Ticket<C>): Outcome {
        // Undone by a refusal before its turn came: sending it would
        // bring the refused change back.
        if (synchronized(this) { ticket.round != rounds }) return Outcome.Undone
        val why = send(ticket.new)
        // What the core really has: it may complete what it was given
        // (an older form moved, a folder added).
        val has = saved()
        synchronized(this) {
            if (why == null) {
                // A change made meanwhile stays on screen: its own save follows.
                if (has != null && ticket.number == made) show(has)
                return Outcome.Saved
            }
            // It arrived there after all.
            if (has != null && holds(has, ticket.new)) {
                if (ticket.number == made) show(has)
                return Outcome.Saved
            }
            // One step: changes shown while the core was asked are undone
            // with this one. Without the core's copy, back to what was
            // shown before this change.
            rounds++
            show(has ?: ticket.before)
            val later = made - ticket.number
            if (has != null) return Outcome.Refused(why, later)
            unsure()
            return Outcome.Unknown(why, later)
        }
    }

    /** How a change ended that the core makes itself (see addCall). */
    sealed interface CallEnd {
        /** note: made, but the core has a word about it. */
        data class Made(val note: String? = null) : CallEnd

        /** The reason, and how many later changes were undone with it. */
        data class Refused(val why: String, val later: Int) : CallEnd

        /** The same, but the core cannot say what it has: only the answer may be lost. */
        data class Unknown(val why: String, val later: Int) : CallEnd

        /** Not sent: a change before it was refused, and this one was made on top of it. */
        data object Undone : CallEnd
    }

    /** Such a change, waiting for its turn. */
    class Call<C> internal constructor(
        /** null: it shows nothing, so it is not undone with a refused one. */
        internal val ticket: Ticket<C>?,
        internal val built: C,
        internal val shownThen: Int,
        internal val early: Boolean,
    )

    /**
     * A change that the core makes by itself (following a router), not by a
     * save. change is what the screen shows of it at once (null: nothing).
     * It takes its turn between the saves (runCall): they are made on top of
     * each other.
     */
    @Synchronized
    fun addCall(change: ((C) -> C)?): Call<C> {
        if (!read) return Call(null, shown(), made, early = true)
        val ticket = change?.let { add(it(shown())) }
        if (ticket == null) waiting++
        return Call(ticket, shown(), made, early = false)
    }

    /**
     * Has the core make it: call gets what the screen showed with it, and
     * answers null, or why it was refused. In line with run.
     *
     * The saves in line behind it were not made on what the core itself put
     * in (a profile). Only when the core has just what the screen showed may
     * they be sent as made on it. Otherwise they are undone, as they would
     * take away what it put in.
     */
    fun runCall(c: Call<C>, call: (C) -> String?): CallEnd {
        if (c.early) return CallEnd.Refused(NOT_READ_YET, 0)
        return try {
            ask(c, call)
        } finally {
            synchronized(this) { waiting-- }
        }
    }

    private fun ask(c: Call<C>, call: (C) -> String?): CallEnd {
        val ticket = c.ticket
        if (ticket != null && synchronized(this) { ticket.round != rounds }) return CallEnd.Undone
        val why = call(c.built)
        val has = saved()
        synchronized(this) {
            val newest = made == c.shownThen
            if (why == null) {
                // The core changed the configuration in its own way.
                if (has == null) unsure()
                if (newest) {
                    has?.let(show)
                } else if (has == null || !holds(has, c.built)) {
                    // Not known (null) is as good as different: nothing goes over it.
                    rounds++
                    show(has ?: ticket?.before ?: c.built)
                    return CallEnd.Made(alsoUndone(made - c.shownThen).trim())
                }
                return CallEnd.Made()
            }
            if (has != null && ticket != null && holds(has, c.built)) {
                if (newest) show(has)
                return CallEnd.Made(why)
            }
            val later = if (ticket == null) 0 else made - ticket.number
            if (ticket != null) {
                rounds++
                show(has ?: ticket.before)
            } else if (has != null && newest) {
                show(has)
            }
            if (has != null) return CallEnd.Refused(why, later)
            unsure()
            return CallEnd.Unknown(why, later)
        }
    }

    /** Changes wait for the core's word. */
    val busy: Boolean @Synchronized get() = waiting > 0

    /**
     * For the app's regular reading of the core's configuration: a mark
     * to take before the core is asked. null while a save waits: the
     * reading would be older than the screen.
     */
    @Synchronized
    fun mark(): Int? = if (waiting > 0) null else made

    /**
     * Shows a reading taken after mark, unless a change was shown while
     * the core was asked: showing it would take that change away (for
     * good, when its save had ended before the reading arrived).
     * Answers whether it was shown; false means read again later.
     */
    @Synchronized
    fun showRead(mark: Int, read: C): Boolean {
        if (made != mark) return false
        show(read)
        this.read = true
        return true
    }

    companion object {
        /** What a change hears that was made before the screen showed a configuration read from the core. */
        val NOT_READ_YET get() = tr("Snake has not loaded its settings yet. Try again in a moment.")

        /** What a change says that was undone before its turn. */
        val UNDONE_WITH_EARLIER get() = tr("A change made before it was refused, so this one was not saved.")

        /** The words for a refusal that took later changes with it ("" for none). */
        fun alsoUndone(later: Int): String = when {
            later < 1 -> ""
            later == 1 -> tr(" The change made after it was undone too.")
            else -> tr(" The {0} changes made after it were undone too.", later)
        }
    }
}
