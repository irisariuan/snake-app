package com.ariuan.snake

/**
 * When the VPN service looks at the core's state again, to keep the
 * notification right. The core has no call for "the state changed", but it
 * reports what changes it in its log (a tunnel is ready, failed, lost its
 * server or restarts, the network went, a pause), so a look follows a line of
 * the log. The looks without one are for what is not reported: the first
 * handshake of a WireGuard tunnel, an extension that rests.
 *
 * Times are SystemClock.uptimeMillis. It stands still in deep sleep, as the
 * wait of a Handler does, so none of this wakes the phone:
 * https://developer.android.com/reference/android/os/Handler#postDelayed(java.lang.Runnable,%20long)
 *
 * Any thread.
 */
internal class StateRounds {
    private var looked: Long? = null

    /** When the next look is planned; null while one is under way, or before the first. */
    private var next: Long? = null

    /** The looks in a row that found a tunnel connecting. */
    private var connecting = 0

    @Synchronized
    fun begins(now: Long) {
        looked = now
        next = null
    }

    /** A look found this state (null: it could not be read). The time to the next one. */
    @Synchronized
    fun over(now: Long, state: SnakeState?, lit: Boolean): Long {
        connecting = if (state == SnakeState.CONNECTING) connecting + 1 else 0
        val wait = when {
            !lit -> DARK
            connecting in 1..CONNECTING_LOOKS -> GAP
            else -> LIT
        }
        // Not later than a line that came meanwhile asks for.
        val at = minOf(next ?: Long.MAX_VALUE, now + wait)
        next = at
        return maxOf(at - now, 0)
    }

    /** The core reported something. The time to the next look; null: one is planned that is soon enough. */
    @Synchronized
    fun heard(now: Long, lit: Boolean): Long? {
        val at = maxOf(now + SETTLE, (looked ?: return null) + if (lit) GAP else DARK_GAP)
        if (next.let { it != null && it <= at }) return null
        next = at
        return at - now
    }

    companion object {
        /** From a line to the look: some are written just before the change, and a lost session is often back at once. */
        const val SETTLE = 2_000L

        /** The least time between two looks, however much the core reports, and while a tunnel connects. */
        const val GAP = 5_000L

        /** The same with the screen off; an always-on display may still show the icon. */
        const val DARK_GAP = 60_000L

        /** Without a report. */
        const val LIT = 60_000L
        const val DARK = 300_000L

        /** A minute: a tunnel that does not connect by then is no longer waited for. */
        const val CONNECTING_LOOKS = 12
    }
}
