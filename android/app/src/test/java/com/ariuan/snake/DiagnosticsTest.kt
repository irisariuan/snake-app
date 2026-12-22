package com.ariuan.snake

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DiagnosticsTest {
    private fun line(seq: Long) = LogLine(seq, Instant.EPOCH, "line $seq")

    @Test
    fun logKeepsTheNewest() {
        var log = HelperLog()
        assertEquals(0, log.last)
        log = log.adding(listOf(line(1), line(2)), 0).adding(emptyList(), 2).adding((3L..600).map { line(it) }, 2)
        // A slower reading of the same lines.
        log = log.adding(listOf(line(3)), 2)
        assertEquals(listOf(500L, 101L, 600L), listOf(log.lines.size.toLong(), log.lines.first().seq, log.last))
        // The core started again with an earlier clock.
        log = log.adding(listOf(line(5), line(6)), 600)
        assertEquals(listOf(5L, 6L), log.lines.map { it.seq })
        assertEquals("1970-01-01T00:00:00Z line 5\n1970-01-01T00:00:00Z line 6", log.text)
    }

    @Test
    fun readsTheLog() {
        val lines = LogLine.list("""[{"seq":7,"time":"2026-12-22T21:00:00.123456789+01:00","text":"ready"}]""")
        assertEquals(7, lines[0].seq)
        assertEquals(Instant.parse("2026-12-22T20:00:00.123456789Z"), lines[0].time)
        assertTrue(LogLine.list("[]").isEmpty())
    }

    @Test
    fun whatDoesNotShowIsWrittenOut() {
        assertEquals("a\\u{a}b\\u{202e}c \u00e9\u65e5", "a\nb\u202ec \u00e9\u65e5".controlsShown())
        val joined = "\uD83D\uDC69\u200D\uD83D\uDCBB \u0645\u06CC\u200C\u062E\u0648\u0627\u0647\u0645"
        assertEquals(joined, joined.controlsShown())
        assertEquals("TXT  x\\u{d}\\u{a}y", LookupAnswer.Entry("answer", "a", "TXT", 1, "x\r\ny").title)
    }

    @Test
    fun questionIsTrimmed() {
        assertEquals(LookupQuestion(name = "example.com", server = "9.9.9.9"), LookupQuestion(name = " example.com\n", server = " 9.9.9.9 ").trimmed { null })
        for ((typed, name) in mapOf(
            "https://www.example.com/a?b" to "www.example.com", "https://[2001:db8::1]/" to "2001:db8::1", "example.com/path" to "example.com",
            "example.com:8080" to "example.com", "https://me@a.example:443/?q=1#x" to "a.example", "2001:db8::1" to "2001:db8::1",
            "[2001:db8::1]:53" to "2001:db8::1", "\u65e5\u672c\u8a9e.jp" to "xn--wgv71a119e.jp", "_dmarc.example.com" to "_dmarc.example.com",
            "0/25.2.0.192.in-addr.arpa" to "0/25.2.0.192.in-addr.arpa", "https://a.example/x.arpa" to "a.example",
        )) assertEquals(name, LookupQuestion(name = typed).trimmed { java.net.IDN.toASCII(it) }.name)
    }

    @Test
    fun aLongLogIsSharedInPart() {
        val short = HelperLog(listOf(line(1), line(2)))
        assertEquals(short.text, short.shareText)
        val long = HelperLog((1L..500).map { LogLine(it, Instant.EPOCH, "$it " + "x".repeat(1000)) }).shareText
        assertTrue(long.length in 98_000..100_100)
        val lines = long.lines()
        assertEquals("The log is long: these are its newest lines.", lines.first())
        assertTrue(lines.drop(1).all { it.startsWith("1970-01-01T00:00:00Z ") && it.endsWith("x") })
        assertTrue(lines.last().contains("Z 500 "))
    }

    @Test
    fun answer() {
        val a = LookupAnswer.parse(
            """{"name":"example.com","type":"A","server":"10.0.0.53:53","via":"nl","policy_name":"Work","rcode":"NOERROR","took_ms":12.6,"records":[{"section":"answer","name":"example.com","type":"A","ttl":60,"data":"192.0.2.7"},{"section":"authority","name":"example.com","type":"NS","ttl":60,"data":"ns.example.com"}]}""",
        )
        assertNull(a.problem)
        assertEquals(listOf("192.0.2.7"), a.answers.map { it.data })
        assertEquals(listOf("ns.example.com"), a.others.map { it.data })
        assertEquals("example.com \u00b7 keep 60 s", a.answers[0].detail)
        assertEquals("Sent through \u201cAmsterdam\u201d \u00b7 DNS server 10.0.0.53:53 \u00b7 policy \u201cWork\u201d \u00b7 13 ms", a.way { if (it == "nl") "Amsterdam" else "?" })
    }

    @Test
    fun noAnswer() {
        val a = LookupAnswer.parse("""{"name":"x.example","type":"A","via":"","took_ms":0,"records":null,"error":"no tunnel could ask"}""")
        assertEquals("No tunnel could ask", a.problem)
        assertEquals("Not sent", a.way { it })
        assertEquals("The answer could not be read.", LookupAnswer(rcode = "NOERROR", cut = true).problem)
        assertEquals("The name exists, but it has no record of this type.", LookupAnswer(rcode = "NOERROR").problem)
        assertEquals("There is no such name.", LookupAnswer(rcode = "NXDOMAIN").problem)
        val own = LookupAnswer(via = "block", rcode = "NXDOMAIN")
        assertEquals("Snake itself answered that there is no such name.", own.problem)
        assertEquals("Answered by Snake itself", own.way { it })
    }
}
