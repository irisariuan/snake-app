package com.ariuan.snake

/**
 * Which of the core's answers may replace the state on screen.
 *
 * An action shows its expected result at once (a guess of the core's
 * state) and asks the core. Every answer of the core carries its whole
 * state, and the app also reads that state every two seconds. Shown as
 * they arrive, an answer or a reading that is older than a guess takes
 * the guess off the screen until the guess's own answer comes: pause,
 * then switch profile, and the pause's answer showed the old profile.
 * The rule here:
 *
 *  - While a change waits for its answer, nothing else replaces the
 *    state: not a reading, not the answer to another change.
 *  - A state that was asked for before the newest change was shown is
 *    not shown.
 *  - A refused change takes only its own guess off the screen, at
 *    once: the guesses of the other changes still waiting stay.
 *  - When that leaves the screen without the core's word (an answer
 *    was passed over and nothing waits any more, or a change was
 *    refused), the state is read again at once.
 *  - Of two readings under way at once, one asked for before the other
 *    is not shown once the other came back: the slower, older one
 *    would put the state back as it was before the newer reading.
 *
 * The screen and the reading are functions, so the order can be tested
 * without either. Answers arrive on several threads: every method is
 * one step, and show runs inside it, so no answer can slip between the
 * check and the showing. reread runs after the step and must not wait
 * for the reading.
 */
/** A moment in the order of what was shown (shown), and which request this is in the order asked (asked). */
data class StatusMark(val shown: Int, val asked: Long)

class StatusLine<S : Any>(
    /** The state on screen. */
    private val shown: () -> S,
    /** Puts one on screen. */
    private val show: (S) -> Unit,
    /** Reads the core's state now; the reading comes back through take. */
    private val reread: () -> Unit,
) {
    /** Changes and answers shown so far. */
    private var count = 0

    /** Changes whose answer has not come. */
    private var waiting = 0

    /** Marks given out so far (the order requests were asked in). */
    private var asks = 0L

    /** The newest reading that came back (or failed), by StatusMark.asked. */
    private var newestRead = 0L

    /** The state on screen before the guesses in `guesses`. */
    private var base: S? = null

    /**
     * The guesses on screen since base, in the order made: of the
     * changes still waiting, and of those the core took while another
     * waited (their answers were passed over).
     */
    private val guesses = ArrayList<Pair<Int, (S) -> S>>()

    /** The newest state passed over while a change waited: the answer to a request that showed no guess, or to another change. */
    private var passedOver: S? = null

    /**
     * The answers passed over while changes waited did not all say the
     * same, or one of them carried no state: which of them the core
     * made last is not known.
     */
    private var unsure = false

    /** An answer that is not shown now, or the last one. */
    private fun pass(status: S) {
        val before = passedOver
        if (before != null && before != status) unsure = true
        passedOver = status
    }

    /** Nothing waits, and nothing was shown since mark. */
    private fun settled(mark: StatusMark) = waiting == 0 && count == mark.shown

    /** Nothing waits any more: the screen is the core's again. What was asked for before this moment is older than the screen. */
    private fun settle() {
        count++
        guesses.clear()
        base = null
        passedOver = null
        unsure = false
    }

    /**
     * Now: for a request that shows nothing itself (a reading, a save).
     * Take it right before the request is sent: each mark is later in
     * the order of asking than the ones before it.
     */
    @Synchronized
    fun mark(): StatusMark = StatusMark(count, ++asks)

    /**
     * A change: its expected result is put on screen now, and its
     * answer is waited for. End it with took, refused or dropped.
     */
    @Synchronized
    fun begin(guess: (S) -> S = { it }): Int {
        count++
        waiting++
        val now = shown()
        if (guesses.isEmpty()) base = now
        guesses.add(count to guess)
        show(guess(now))
        return count
    }

    /**
     * The core took the change and answered with its state. Shown when
     * this is the newest change and no other waits; a reading asked for
     * before that is then older than the screen.
     */
    fun took(mark: Int, status: S) {
        val read = synchronized(this) {
            waiting--
            if (waiting > 0) {
                // Passed over: another change waits. The core may still
                // have made this answer after that one's.
                pass(status)
                return
            }
            val fresh = count == mark
            // Other answers came while this change waited, and one of
            // them may be newer than this one: the core says which.
            pass(status)
            val ask = !fresh || unsure
            settle()
            if (fresh) show(status)
            ask
        }
        if (read) reread()
    }

    /**
     * The core refused the change: its guess goes off the screen at
     * once, the guesses of the other changes stay, and the core is read
     * once nothing waits.
     */
    fun refused(mark: Int) {
        synchronized(this) {
            waiting--
            guesses.removeAll { it.first == mark }
            base?.let { before -> show(guesses.fold(before) { s, made -> made.second(s) }) }
            if (waiting > 0) return
            settle()
        }
        reread()
    }

    /**
     * The core took the change but its state did not come with the
     * answer: the guess stays, and the core is read once nothing waits.
     */
    fun dropped(mark: Int) {
        synchronized(this) {
            waiting--
            if (waiting > 0) {
                unsure = true
                return
            }
            settle()
        }
        reread()
    }

    /** A reading asked for at mark. Answers whether it was shown; false: the next reading comes anyway. */
    @Synchronized
    fun take(mark: StatusMark, status: S): Boolean {
        if (mark.asked < newestRead) return false
        // Also when not shown (a change waits): what it read is newer
        // than any reading asked for before it.
        newestRead = mark.asked
        if (!settled(mark)) return false
        show(status)
        return true
    }

    /** No reading asked for after mark came back (or failed). */
    @Synchronized
    fun isNewestReading(mark: StatusMark): Boolean = mark.asked >= newestRead

    /**
     * A reading asked for at mark failed. Answers whether it is the
     * newest reading, so its failure may be told; a reading asked for
     * before it is then not shown over it.
     */
    @Synchronized
    fun failed(mark: StatusMark): Boolean {
        if (mark.asked < newestRead) return false
        newestRead = mark.asked
        return true
    }

    /**
     * The state that came with the answer to a request that showed no
     * guess (a save, a tunnel's restart, "check the network"), sent at
     * mark. Shown under the same rule; a reading asked before it is
     * then older than the screen and is not shown.
     */
    fun answer(mark: StatusMark, status: S) {
        val read = synchronized(this) {
            // Not ordered against readings: once shown, it is newer
            // than every reading asked for before (count moves on).
            if (settled(mark)) {
                count++
                show(status)
                false
            } else if (waiting == 0) {
                true
            } else {
                pass(status)
                false
            }
        }
        if (read) reread()
    }
}
