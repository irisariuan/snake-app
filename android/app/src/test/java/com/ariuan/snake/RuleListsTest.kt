package com.ariuan.snake

import java.net.URL
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class RuleListsTest {
    @Test
    fun readsTheCoresAnswer() {
        val got = RuleListImport.parse(
            """{"list":{"name":"","domains":["a.example","# c"],"asns":[9]},"left_out":[{"line":3,"text":"<p>","error":"not a rule"}],"left_out_count":5,"converted":1}""",
        )
        assertEquals(2, got.list.count)
        assertEquals("5 lines are no rules and were left out.\nLine 3: not a rule\nand 4 more", got.note)
        val draft = RuleListDraft.of(got, "ads", "https://a.example/ads.txt")
        assertEquals("ads", draft.list.name)
        assertEquals("a.example", draft.list.site)
        assertNull(RuleListImport(got.list).note)
        // A file's own address counts only when a download may use it.
        assertEquals("", RuleListDraft.of(got.copy(list = got.list.copy(source = "http://b.example/x")), "ads").list.source)
        assertEquals("https://b.example/x", RuleListDraft.of(got.copy(list = got.list.copy(source = "https://b.example/x")), "ads").list.source)
    }

    @Test
    fun editsAsText() {
        val text = "# who made it\na.example\nif:b.example;\nthen:route:c.example\n\nasn:AS5\n192.0.2.0/24\n"
        val empty = RuleList(name = "x")
        assertNull(empty.problemIn(text))
        val list = empty.withText(text)
        assertEquals(listOf("# who made it", "a.example", "if:b.example;", "then:route:c.example"), list.domains)
        assertEquals(listOf(5L), list.asns)
        assertEquals(listOf("192.0.2.0/24"), list.cidrs)
        assertEquals(5, list.count)
        assertEquals(list, list.withText(list.text))
        assertTrue(list.problemIn("asn:x")!!.startsWith("line 1: "))
        assertEquals("line 2: apps go in the policy, not in a list", list.problemIn("a.example\napp:id:com.example"))
        assertEquals("a-b.rules", RuleList(name = "a/b").fileName)
    }

    @Test
    fun keepsWhatItDoesNotKnow() {
        val text = """{"name":"x","new":{"a":[1]},"domains":["a.example"]}"""
        assertEquals(sorted(text), sorted(RuleList.from(JSONObject(text)).toJson().toString()))
    }

    private fun sorted(text: String) = JSONObject(text).let { o -> o.keys().asSequence().sorted().associateWith { o.get(it).toString() } }

    private val config = Config(
        ruleLists = listOf(RuleList(name = "Ads"), RuleList(name = "Video")),
        policies = listOf(Policy(id = 1, name = "P", lists = listOf("Video", "Ads"))),
    )

    @Test
    fun savesAndRenames() {
        val added = config.withList(RuleList(name = " New ", source = " https://a.example/x "), null)
        assertEquals(RuleList(name = "New", source = "https://a.example/x"), added.ruleLists.last())
        val c = config.withList(RuleList(name = "Trackers"), "Ads")
        assertEquals(listOf("Trackers", "Video"), c.ruleLists.map { it.name })
        assertEquals(listOf("Video", "Trackers"), c.policies[0].lists)
        assertNull(c.listProblem(RuleList(name = "Trackers"), "Trackers"))
        assertNotNull(c.listProblem(RuleList(name = "Video"), "Trackers"))
        assertNotNull(c.listProblem(RuleList(name = " "), null))
        assertNotNull(c.listProblem(RuleList(name = "H", source = "http://a.example/x"), null))
    }

    @Test
    fun aUsedListStaysAndKeepsARule() {
        assertNull(config.withoutList("Ads"))
        val free = config.copy(policies = emptyList())
        assertEquals(listOf("Video"), free.withoutList("Ads")!!.ruleLists.map { it.name })
        val filled = config.withList(RuleList(name = "Ads", domains = listOf("a.example")), "Ads")
        assertEquals(mapOf("Ads" to 1, "Video" to 0), filled.ruleCounts)
        val empty = RuleList(name = "Ads", domains = listOf("# a.example"))
        assertTrue(filled.listProblem(empty, "Ads")!!.contains("\u201cP\u201d"))
        assertNull(filled.copy(policies = emptyList()).listProblem(empty, "Ads"))
        assertTrue(filled.refreshList(filled.ruleLists[0], RuleListImport(empty)) is RuleListRefresh.Refused)
    }

    @Test
    fun aRefreshKeepsNameAndAddress() {
        val was = RuleList(name = "Ads", source = "https://a.example/ads.txt")
        val c = config.withList(was, "Ads")
        val new = RuleList(name = "Other", source = "https://elsewhere.example/", domains = listOf("b.example"))
        val changed = (c.refreshList(was, RuleListImport(new)) as RuleListRefresh.Changed).config
        assertEquals(was.copy(domains = listOf("b.example")), changed.ruleLists[0])
        // Changed since the download began, or gone.
        assertEquals(RuleListRefresh.OtherList, changed.refreshList(was, RuleListImport(new)))
        assertEquals(RuleListRefresh.Same, changed.refreshList(changed.ruleLists[0], RuleListImport(new)))
        // A rule of several lines is the same in one entry.
        val lines = was.copy(domains = listOf("if:a.example;", "then:route:b.example"))
        val joined = RuleListImport(new.copy(domains = listOf("if:a.example;\nthen:route:b.example")))
        assertEquals(RuleListRefresh.Same, config.withList(lines, "Ads").refreshList(lines, joined))
    }

    @Test
    fun downloadsOnlyOverHttps() {
        assertNull(RuleListDownload.address("http://a.example/x"))
        assertNull(RuleListDownload.address("https:///x"))
        assertNull(RuleListDownload.address("a.example/x"))
        val url = RuleListDownload.address(" https://a.example/lists/ads.txt ")!!
        assertEquals("ads", RuleListDownload.nameOf(url))
        assertEquals("a.example", RuleListDownload.nameOf(URL("https://a.example/")))
        assertEquals("https://a.example/new.txt", RuleListDownload.redirect(url, "/new.txt").toString())
        assertEquals("https://b.example/", RuleListDownload.redirect(url, "https://b.example/").toString())
        for (to in listOf("http://a.example/", "file:///etc/hosts", null)) {
            assertThrows(Exception::class.java) { RuleListDownload.redirect(url, to) }
        }
    }

    @Test
    fun takesOnlyText() {
        assertEquals("a\u00e9", RuleListDownload.text("a\u00e9".toByteArray()))
        assertThrows(Exception::class.java) { RuleListDownload.text(byteArrayOf(0xC3.toByte(), 0x28)) }
        assertThrows(Exception::class.java) { RuleListDownload.text(ByteArray(RuleListDownload.MAX_BYTES + 1)) }
    }
}
