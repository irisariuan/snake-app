package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class PhrasebookTest {
    private fun Phrasebook.tr(key: String, vararg values: Any?) = text(key, values)

    @Test
    fun fillsValues() {
        val b = Phrasebook(app = mapOf("{0} on {1}" to "{1}的{0}", "Turn On" to "开启"))
        assertEquals("开启", b.tr("Turn On"))
        assertEquals("Phone的Policies", b.tr("{0} on {1}", "Policies", "Phone"))
        // Without a translation: the English text.
        assertEquals("Turn Phone off", b.tr("Turn {0} off", "Phone"))
        // A value that looks like a slot stays as it is.
        assertEquals("Phone的{1}", b.tr("{0} on {1}", "{1}", "Phone"))
        assertEquals("Phone的\$1", b.tr("{0} on {1}", "\$1", "Phone"))
    }

    @Test
    fun coreTexts() {
        val b = Phrasebook(
            core = mapOf(
                "no answer" to "无应答", "Blocked: {0}" to "已拦截：{0}", "no tunnel \"{0}\"" to "没有隧道“{0}”",
                "{0}: {1}" to "{0}：{1}", "Off" to "关闭",
            ),
        )
        assertEquals("无应答", b.said("no answer"))
        assertEquals("已拦截：Home：无应答", b.said("Blocked: Home: no answer"))
        // A name somebody gave is not a text, whatever it says.
        assertEquals("没有隧道“Off”", b.said("no tunnel \"Off\""))
        assertEquals("something new", b.said("something new"))
        // Translated already, with a colon to type in it.
        assertEquals("选项以 ]: 结尾", b.said("选项以 ]: 结尾"))
        assertEquals("", b.said(""))
    }

    /** Several reasons, each by itself, however many. */
    @Test
    fun listsOfReasons() {
        val b = Phrasebook(
            core = mapOf(
                "{0} is not connected" to "{0} 未连接",
                "{0} is still connecting" to "{0} 仍在连接",
                "{0}; {1}" to "{0}；{1}",
                "{0} leads to {1} (by {2})" to "{0} 通往 {1}（由 {2}）",
                "no tunnel ({0})" to "没有隧道（{0}）",
            ),
        )
        assertEquals("没有隧道（a 未连接；b 仍在连接；c 未连接）", b.said("no tunnel (a is not connected; b is still connecting; c is not connected)"))
        assertEquals("a 通往 b（由 x; y）；c 未连接", b.said("a leads to b (by x; y); c is not connected"))
        assertEquals("a 未连接；something new", b.said("a is not connected; something new"))
    }

    @Test
    fun matching() {
        assertEquals(listOf("a", "b"), Phrasebook.match("a to b", listOf("", " to ", "")))
        assertNull(Phrasebook.match(" to b", listOf("", " to ", "")))
        assertNull(Phrasebook.match("port ", listOf("port ", "")))
    }

    /** The files the app carries: they can be read, and a reason inside a reason comes out without English. */
    @Test
    fun appsFiles() {
        for (language in listOf("b+zh+Hans", "b+zh+Hant", "ja", "ko")) {
            val b = Phrasebook.of(File("src/main/res/raw-$language/phrases.json").readText())
            assertNotEquals("Cancel", b.tr("Cancel"))
            val words = b.said("Not tunnelled: no tunnel is up")
            assertFalse(words, words.any { it in 'a'..'z' || it in 'A'..'Z' })
            assertTrue(b.said("tunnel id \"Off\" is used twice").contains("Off"))
        }
    }
}
