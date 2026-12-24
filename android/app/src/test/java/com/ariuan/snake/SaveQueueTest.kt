package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A screen and a core for SaveQueue: configurations are lists of words,
 * and the core refuses every list that holds a refused word.
 */
class SaveQueueTest {
    private var screen = listOf<String>()
    private var has = listOf<String>()
    private var refused = setOf<String>()

    /** Every configuration that reached the core, in order. */
    private val sent = mutableListOf<List<String>>()

    /** The core cannot be asked what it has. */
    private var down = false

    /** How often the queue said the screen may not show what the core has. */
    private var unsure = 0

    /** Runs while the core is asked what it has (a change made meanwhile). */
    private var duringRead: () -> Unit = {}

    private val queue: SaveQueue<List<String>> = SaveQueue(
        shown = { screen },
        show = { screen = it },
        send = { new ->
            sent.add(new)
            val word = new.firstOrNull { it in refused }
            if (word == null) has = new
            word?.let { "no $it" }
        },
        saved = {
            duringRead()
            if (down) null else has
        },
        unsure = { unsure++ },
        read = true,
    )

    /** The bug this guards: the answer to an older save was shown over a newer change. */
    @Test
    fun aNewerChangeStaysOnScreenWhileAnOlderSaveEnds() {
        val first = queue.add(listOf("a"))
        val second = queue.add(listOf("a", "b"))
        assertEquals(listOf("a", "b"), screen)
        assertEquals(SaveQueue.Outcome.Saved, queue.run(first))
        assertEquals(listOf("a"), has)
        assertEquals(listOf("a", "b"), screen)
        assertEquals(SaveQueue.Outcome.Saved, queue.run(second))
        assertEquals(listOf("a", "b"), screen)
        assertEquals(listOf(listOf("a"), listOf("a", "b")), sent)
    }

    /** A change made while the core's copy is read stays on screen too. */
    @Test
    fun aChangeMadeDuringTheReadBackStaysOnScreen() {
        val first = queue.add(listOf("a"))
        var second: SaveQueue.Ticket<List<String>>? = null
        duringRead = { if (second == null) second = queue.add(listOf("a", "b")) }
        assertEquals(SaveQueue.Outcome.Saved, queue.run(first))
        assertEquals(listOf("a", "b"), screen)
        assertEquals(SaveQueue.Outcome.Saved, queue.run(second!!))
        assertEquals(listOf("a", "b"), has)
    }

    /** The bug this guards: after a refusal the next save still went out, with the refused change in it. */
    @Test
    fun aRefusedChangeIsNotSentAgainWithTheNextOne() {
        has = listOf("start")
        screen = has
        refused = setOf("a")
        val first = queue.add(listOf("start", "a"))
        val second = queue.add(listOf("start", "a", "b"))
        val third = queue.add(listOf("start", "a", "b", "c"))
        assertEquals(SaveQueue.Outcome.Refused("no a", 2), queue.run(first))
        assertEquals(0, unsure)
        assertEquals(listOf("start"), screen)
        assertEquals(SaveQueue.Outcome.Undone, queue.run(second))
        assertEquals(SaveQueue.Outcome.Undone, queue.run(third))
        assertEquals(listOf(listOf("start", "a")), sent)
        // A change made after the screen went back is saved as usual.
        val fourth = queue.add(listOf("start", "d"))
        assertEquals(SaveQueue.Outcome.Saved, queue.run(fourth))
        assertEquals(listOf("start", "d"), has)
        assertEquals(listOf("start", "d"), screen)
    }

    /** A change made while the core is asked what it has is made on top of the refused one too. */
    @Test
    fun aChangeMadeWhileTheCoreIsAskedIsUndoneToo() {
        refused = setOf("a")
        val first = queue.add(listOf("a"))
        var second: SaveQueue.Ticket<List<String>>? = null
        duringRead = { if (second == null) second = queue.add(listOf("a", "x")) }
        assertEquals(SaveQueue.Outcome.Refused("no a", 1), queue.run(first))
        assertEquals(emptyList<String>(), screen)
        assertEquals(SaveQueue.Outcome.Undone, queue.run(second!!))
        assertEquals(listOf(listOf("a")), sent)
    }

    /** The core cannot say what it has: the screen shows what it showed before the refused change. */
    @Test
    fun anUnreachableCorePutsBackWhatWasShownBefore() {
        has = listOf("start")
        screen = has
        assertEquals(SaveQueue.Outcome.Saved, queue.run(queue.add(listOf("start", "a"))))
        refused = setOf("b")
        down = true
        assertEquals(SaveQueue.Outcome.Unknown("no b", 0), queue.run(queue.add(listOf("start", "a", "b"))))
        assertEquals(listOf("start", "a"), screen)
        // The app is told to read the core's configuration again: the
        // screen may not show what the core has.
        assertEquals(1, unsure)
    }

    /**
     * The regular reading must not take a change off the screen: not one
     * whose save still waits, and not one made while the core was asked
     * (its save may have ended before the reading arrived).
     */
    @Test
    fun aReadingOlderThanTheScreenIsNotShown() {
        has = listOf("start")
        // Nothing waits: the core's configuration is shown.
        assertTrue(queue.showRead(queue.mark()!!, has))
        assertEquals(listOf("start"), screen)
        // A save waits: no reading.
        val first = queue.add(listOf("start", "a"))
        assertNull(queue.mark())
        assertEquals(SaveQueue.Outcome.Saved, queue.run(first))
        // A change is made, and saved, while the core is asked: the
        // reading, taken before it, is dropped.
        val mark = queue.mark()!!
        val read = has
        assertEquals(SaveQueue.Outcome.Saved, queue.run(queue.add(listOf("start", "a", "b"))))
        assertFalse(queue.showRead(mark, read))
        assertEquals(listOf("start", "a", "b"), screen)
    }

    /**
     * The bug this guards: a change made before the app had read the
     * core's configuration (a tap in the first moment after the start)
     * was saved on top of the app's empty one, which replaced every
     * tunnel and policy the core had. It is refused with words instead:
     * not shown, not sent.
     */
    @Test
    fun aChangeBeforeTheFirstReadIsNotSaved() {
        val fresh = SaveQueue(
            shown = { screen },
            show = { screen = it },
            send = { new -> sent.add(new); has = new; null },
            saved = { has },
        )
        has = listOf("tunnel", "policy")
        val early = fresh.add(listOf("a"))
        assertEquals(emptyList<String>(), screen)
        // It does not hold up the first reading.
        val mark = fresh.mark()
        assertEquals(SaveQueue.Outcome.Refused(SaveQueue.NOT_READ_YET, 0), fresh.run(early))
        assertTrue(sent.isEmpty())
        assertEquals(listOf("tunnel", "policy"), has)
        assertEquals(emptyList<String>(), screen)
        // After the first reading, changes are saved.
        assertTrue(fresh.showRead(mark!!, has))
        assertEquals(listOf("tunnel", "policy"), screen)
        assertEquals(SaveQueue.Outcome.Saved, fresh.run(fresh.add(listOf("tunnel", "policy", "a"))))
        assertEquals(listOf("tunnel", "policy", "a"), has)
        // A ticket from before the reading stays refused when its turn comes after it.
        val late = SaveQueue(shown = { screen }, show = { screen = it }, send = { new -> sent.add(new); null }, saved = { has })
        val ticket = late.add(listOf("z"))
        assertTrue(late.showRead(late.mark()!!, has))
        assertEquals(SaveQueue.Outcome.Refused(SaveQueue.NOT_READ_YET, 0), late.run(ticket))
        assertEquals(1, sent.size)
    }

    @Test
    fun refusalWords() {
        assertEquals("", SaveQueue.alsoUndone(0))
        assertEquals(" The change made after it was undone too.", SaveQueue.alsoUndone(1))
        assertEquals(" The 3 changes made after it were undone too.", SaveQueue.alsoUndone(3))
    }

    /** What the core changes by itself takes its turn, and a newer change stays on screen. */
    @Test
    fun aChangeOfTheCoresTakesItsTurn() {
        has = listOf("a", "followed")
        screen = has
        val first = queue.add(listOf("a", "followed", "b"))
        val call = queue.addCall { it - "followed" }
        assertEquals(listOf("a", "b"), screen)
        assertNull(queue.mark())
        val last = queue.add(listOf("a", "b", "c"))
        assertEquals(SaveQueue.Outcome.Saved, queue.run(first))
        val end = queue.runCall(call) { built ->
            assertEquals(listOf("a", "b"), built)
            has = has - "followed"
            null
        }
        assertEquals(SaveQueue.CallEnd.Made(), end)
        assertEquals(listOf("a", "b", "c"), screen)
        assertEquals(SaveQueue.Outcome.Saved, queue.run(last))
        assertFalse(queue.busy)
    }

    /** A change made while the core did something of its own would take that away: undone, and said. */
    @Test
    fun whatTheCorePutsInIsNotSavedOver() {
        has = listOf("a")
        screen = has
        val call = queue.addCall { emptyList() }
        val later = queue.add(listOf("switch"))
        val end = queue.runCall(call) {
            has = listOf("moved")
            null
        }
        assertEquals(SaveQueue.CallEnd.Made(SaveQueue.alsoUndone(1).trim()), end)
        assertEquals(SaveQueue.Outcome.Undone, queue.run(later))
        assertEquals(listOf("moved"), screen)
        assertEquals(listOf("moved"), has)
        // The same when the core cannot say what it has now.
        val next = queue.addCall { emptyList() }
        val more = queue.add(listOf("switch"))
        assertEquals(SaveQueue.CallEnd.Made(SaveQueue.alsoUndone(1).trim()), queue.runCall(next) { down = true; null })
        assertEquals(SaveQueue.Outcome.Undone, queue.run(more))
        assertEquals(1, unsure)
        assertFalse(queue.busy)
    }

    /** Refused: the screen goes back, with what was changed since. One that showed nothing takes nothing with it. */
    @Test
    fun aRefusedChangeOfTheCoresIsUndone() {
        has = listOf("a")
        screen = has
        val call = queue.addCall { it + "x" }
        val later = queue.add(screen + "y")
        assertEquals(SaveQueue.CallEnd.Refused("no x", 1), queue.runCall(call) { "no x" })
        assertEquals(listOf("a"), screen)
        assertEquals(SaveQueue.Outcome.Undone, queue.run(later))
        val quiet = queue.addCall(null)
        val kept = queue.add(listOf("a", "z"))
        assertEquals(SaveQueue.CallEnd.Refused("no", 0), queue.runCall(quiet) { "no" })
        assertEquals(listOf("a", "z"), screen)
        assertEquals(SaveQueue.Outcome.Saved, queue.run(kept))
        assertFalse(queue.busy)
    }

    /** Made, with a word about it; and one whose answer was lost while the core is gone. */
    @Test
    fun whatBecameOfItIsAsked() {
        has = listOf("a")
        screen = has
        val made = queue.runCall(queue.addCall { it + "z" }) {
            has = has + "z"
            "but"
        }
        assertEquals(SaveQueue.CallEnd.Made("but"), made)
        assertEquals(listOf("a", "z"), screen)
        down = true
        assertEquals(SaveQueue.CallEnd.Unknown("lost", 0), queue.runCall(queue.addCall(null)) { "lost" })
        assertEquals(1, unsure)
        assertEquals(listOf("a", "z"), screen)
    }
}
