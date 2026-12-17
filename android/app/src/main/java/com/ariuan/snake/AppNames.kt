package com.ariuan.snake

import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/**
 * What the system says about the app behind a user id, kept so that
 * not every new connection costs a call to the package manager.
 *
 * An answer holds the package's name and the path of its APK, and both
 * can change under a user id while the VPN runs (for weeks, with
 * always-on VPN): an update moves the APK, and packages that share a
 * user id come and go. forget() is called when the system says that
 * apps were added, removed or replaced; the next connection asks again.
 */
class AppNames(private val ask: (Int) -> String) {
    private val names = ConcurrentHashMap<Int, String>()

    /** Counts forget(), so an answer asked for before one is not kept after it. */
    private val changes = AtomicInteger()

    fun of(uid: Int): String {
        names[uid]?.let { return it }
        val mark = changes.get()
        val name = ask(uid)
        names[uid] = name
        // Apps changed while the system was asked: the answer may be
        // from before the change. It is used this once and not kept.
        if (changes.get() != mark) names.remove(uid, name)
        return name
    }

    fun forget() {
        changes.incrementAndGet()
        names.clear()
    }
}
