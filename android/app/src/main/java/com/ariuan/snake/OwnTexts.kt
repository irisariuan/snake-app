package com.ariuan.snake

/**
 * Tells what a text box itself handed on from what others put in its text. An
 * effect sees each text only after the page was drawn with it, when more may have
 * been typed: taking that for a change from outside undid the newest letters and
 * sent the cursor to the end.
 */
class OwnTexts {
    private val told = ArrayDeque<String>()

    /** The box hands this text on. */
    fun tell(text: String) {
        told.addLast(text)
        // Some never come back: of several quick ones the page shows the last.
        if (told.size > 50) told.removeFirst()
    }

    /** The page shows this text, and the box has the text mine: whether someone else changed it. */
    fun isOthers(text: String, mine: String): Boolean {
        val i = told.indexOf(text)
        if (i < 0) {
            told.clear()
            return text != mine
        }
        repeat(i + 1) { told.removeFirst() }
        return false
    }
}
