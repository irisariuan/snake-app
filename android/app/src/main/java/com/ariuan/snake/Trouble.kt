package com.ariuan.snake

/**
 * Something that is tried round after round (the state is read every
 * two seconds) and may fail the same way each time: the failure is
 * told once, and again only after it went away or changed. Otherwise
 * the same message comes up every round and nothing else gets a word
 * in.
 */
class Trouble {
    @Volatile
    private var last: String? = null

    /** The round's failure (null: it worked). Returns what to tell now, null for nothing. */
    fun round(why: String?): String? {
        val tell = why?.takeIf { it != last }
        last = why
        return tell
    }
}
