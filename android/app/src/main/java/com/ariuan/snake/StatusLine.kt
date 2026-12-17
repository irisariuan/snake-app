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
 *  - When that leaves the screen without the core's word (an answer
 *    was passed over and nothing waits any more), the state is read
 *    again at once.
 *
 * The screen and the reading are functions, so the order can be tested
 * without either. Answers arrive on several threads: every method is
 * one step, and show runs inside it, so no answer can slip between the
 * check and the showing. reread runs after the step and must not wait
 * for the reading.
 */
class StatusLine<S>(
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

    private fun fresh(mark: Int) = waiting == 0 && count == mark

    /** Now: for a request that shows nothing itself (a reading, a save). */
    @Synchronized
    fun mark(): Int = count

    /**
     * A change: its expected result is put on screen now, and its
     * answer is waited for. End it with took, refused or dropped.
     */
    @Synchronized
    fun begin(guess: (S) -> S = { it }): Int {
        count++
        waiting++
        show(guess(shown()))
        return count
    }

    /** The core took the change and answered with its state. Shown when this is the newest change and no other waits. */
    fun took(mark: Int, status: S) {
        val read = synchronized(this) {
            waiting--
            if (fresh(mark)) {
                show(status)
                false
            } else {
                waiting == 0
            }
        }
        if (read) reread()
    }

    /**
     * The core refused the change: back puts the guess back (on what
     * is shown) when nothing was shown since, and the core is read once
     * nothing waits.
     */
    fun refused(mark: Int, back: (S) -> S) {
        val read = synchronized(this) {
            waiting--
            if (fresh(mark)) show(back(shown()))
            waiting == 0
        }
        if (read) reread()
    }

    /** The change ended without the core's state and with nothing to put back: the core is read once nothing waits. */
    fun dropped(mark: Int) {
        val read = synchronized(this) {
            waiting--
            waiting == 0
        }
        if (read) reread()
    }

    /** A reading asked for at mark. Answers whether it was shown; false: the next reading comes anyway. */
    @Synchronized
    fun take(mark: Int, status: S): Boolean {
        if (!fresh(mark)) return false
        show(status)
        return true
    }

    /**
     * The state that came with the answer to a request that showed no
     * guess (a save, a tunnel's restart, "check the network"), sent at
     * mark. Shown under the same rule; a reading asked before it is
     * then older than the screen and is not shown.
     */
    fun answer(mark: Int, status: S) {
        val read = synchronized(this) {
            if (fresh(mark)) {
                count++
                show(status)
                false
            } else {
                waiting == 0
            }
        }
        if (read) reread()
    }
}
