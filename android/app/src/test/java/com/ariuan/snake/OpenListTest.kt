package com.ariuan.snake

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class OpenListTest {
    private val web = "https://lists.example/x"

    private fun sites(left: Int, vararg lines: String) = RuleListImport(RuleList(name = "", domains = lines.toList()), leftOutCount = left)
    private fun tab(left: Int, vararg lines: String) = MitmListImport(MitmList(name = "", lines = lines.toList()), "m", if (left > 0) "left out" else null, left)

    private fun read(sites: RuleListImport?, tab: MitmListImport?, text: String = "x", mitm: Boolean = true): OpenList = runBlocking {
        val readMitm: suspend (String) -> MitmListImport = { tab ?: throw IllegalStateException("no MITM list") }
        OpenList.read(text, "x", web, { sites ?: throw IllegalStateException("no rule list") }, if (mitm) readMitm else null)
    }

    @Test
    fun findsOutTheKind() {
        // Sites are both: a list for the rules, as it was before.
        assertFalse(read(sites(0, "a.example"), tab(0, "a.example")).isMitm)
        assertFalse(read(sites(2, "a.example"), tab(2, "a.example")).isMitm)
        assertFalse(read(sites(2, "a.example"), null).isMitm)
        val l = read(sites(2, "a.example"), tab(0, "a.example", "replace:a.example;text:a;to:b"))
        assertTrue(l.isMitm)
        assertEquals("x" to web, l.asMitm.list.name to l.asMitm.list.source)
        assertTrue(read(null, tab(0, "script:x")).isMitm)
        // Not where MITM lists cannot be saved, nor for a text that says what it is.
        assertFalse(read(sites(2, "a.example"), tab(0, "a.example"), mitm = false).isMitm)
        assertFalse(read(sites(2, "a.example"), tab(0, "a.example"), "@rules 2.1\nx").isMitm)
        // Neither: why it is no rule list.
        assertEquals("no rule list", assertThrows(IllegalStateException::class.java) { read(null, null) }.message)
    }

    @Test
    fun changesWithWhatWasTyped() {
        val tab = OpenList().changed("Ads", "", "a.example\n\n# x\nreplace:a.example;text:a;to:b")
        assertTrue(tab.isMitm && tab.typed)
        assertEquals(MitmList(name = "Ads", lines = listOf("a.example", "# x", "replace:a.example;text:a;to:b")), tab.asMitm.list)
        val sites = tab.changed("Ads 2", web, "b.example\n# y")
        assertFalse(sites.isMitm)
        assertEquals(Triple("Ads 2", web, "b.example\n# y"), sites.asRules.list.let { Triple(it.name, it.source, it.text) })
        assertFalse(OpenList().changed("", "", "").typed)
    }

    @Test
    fun keepsWhatTheOtherReaderMade() {
        val l = read(sites(2, "a.example"), tab(3, "a.example"))
        val tab = l.changed("x", web, "a.example")
        assertNotNull(tab.asMitm.note)
        assertFalse(tab.typed)
        val back = tab.changed("x", web, null)
        assertEquals(l.asRules, back.asRules)
        // Changed rules of the reader for sites may have lost lines already.
        assertNull(back.problem("a.example"))
        assertNotNull(back.problem("b.example"))
        assertNull(OpenList().problem("b.example"))
    }

    /** The reader for sites takes "! bank.example" for a comment. */
    @Test
    fun losesNoSiteToLeaveAlone() {
        val l = read(sites(0, "*"), tab(0, "*", "!bank.example"))
        assertFalse(l.isMitm)
        assertNull(l.problem("*"))
        assertEquals(listOf("*", "!bank.example"), l.changed("Mine", web, "*").asMitm.list.lines)
        // A text that the reader for the MITM tab refuses does not get there.
        assertTrue(read(sites(1, "a.example"), null).problem(null).orEmpty().contains("MITM list", ignoreCase = true))
    }
}
