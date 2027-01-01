package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CodeColoursTest {
    private fun marked(text: String, parts: List<RulePart>): String {
        val out = StringBuilder()
        var at = 0
        for (p in CodeColours.fitting(parts, text.length)) {
            out.append(text, at, p.start).append("‹${p.kind} ").append(text, p.start, p.start + p.len).append('›')
            at = p.start + p.len
        }
        return out.append(text, at, text.length).toString()
    }

    @Test
    fun `reads the answer and leaves out what does not fit`() {
        val got = CodeColours.parse("let \uD83D\uDE00 = 1", """{"format":"JavaScript","parts":[{"start":0,"len":3,"kind":"word"},{"start":9,"len":1,"kind":"number"}]}""")
        assertEquals("‹word let› \uD83D\uDE00 = ‹number 1›", marked(got.text, got.parts))
        assertTrue(CodeColours.parse("a", """{"parts":null}""").parts.isEmpty())
        val odd = listOf(RulePart(-1, 1, "a"), RulePart(1, 1, "a"), RulePart(1, 2, "b"), RulePart(2, 5, "c"), RulePart(2, 0, "d"), RulePart(2, Int.MAX_VALUE, "e"))
        assertEquals("a‹a b›c", marked("abc", odd))
    }

    @Test
    fun `keeps the colours while typing`() {
        val code = CodeColours("""let a = "b"; // c""", listOf(RulePart(0, 3, "word"), RulePart(8, 3, "string"), RulePart(13, 4, "comment")))
        fun now(text: String) = marked(text, code.carriedTo(text))
        assertEquals("‹word let› a = ‹string \"b\"›; ‹comment // c›", now(code.text))
        assertEquals("‹word let› ab = ‹string \"b\"›; ‹comment // c›", now("""let ab = "b"; // c"""))
        assertEquals("‹word let› a = ‹string \"bbb\"›; ‹comment // c›", now("""let a = "bbb"; // c"""))
        assertEquals("‹word let› a = ‹string \"\"›; ‹comment // c›", now("""let a = ""; // c"""))
        assertEquals("‹word let› a = 1; ‹comment // c›", now("""let a = 1; // c"""))
        assertEquals("", now(""))
        assertEquals("x", now("x"))
        // Of a letter that came twice, one goes.
        assertEquals("‹word a›", marked("a", CodeColours("aa", listOf(RulePart(0, 1, "word"), RulePart(1, 1, "key"))).carriedTo("a")))
    }

    @Test
    fun `colours the pieces of a long line`() {
        val text = "\uD83D\uDE00".repeat(4) + "'x'"
        val got = ShownLine.pieces(listOf(ShownLine(number = 3, text = text, parts = listOf(RulePart(6, 5, "string")))), 7)
        assertEquals(listOf("\uD83D\uDE00".repeat(3), "‹string \uD83D\uDE00'x'›"), got.map { marked(it.text, it.parts) })
        assertTrue(ShownCode.parse("""{"code":"x","lines":[{"text":"x"}]}""").lines[0].parts.isEmpty())
    }

    @Test
    fun `finds the type of a body`() {
        assertEquals("text/css; charset=utf-8", CodeColours.type(listOf("Accept: */*", "content-TYPE : text/css; charset=utf-8")))
        assertEquals("application/json", CodeColours.type(listOf("Content-Type: application/grpc"), "protobuf"))
        assertEquals("", CodeColours.type(listOf("content-type", "")))
    }
}
