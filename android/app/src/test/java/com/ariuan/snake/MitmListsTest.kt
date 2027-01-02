package com.ariuan.snake

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MitmListsTest {
    private val followed = MitmList(name = "Ads", source = "https://lists.example/ads", lines = listOf("# by x", "ads.example", "!bank.example"))
    private val config = Config(
        policies = listOf(Policy(id = 1, name = "One", mitm = listOf("own.example"), mitmLists = listOf("Ads")), Policy(id = 2, name = "Two")),
        mitmLists = listOf(followed, MitmList(name = "Mine", lines = listOf("mine.example"))),
    )

    @Test
    fun readsTheCoresAnswer() {
        val got = MitmListImport.parse(
            """{"list":{"name":"X","source":"https://other.example/","lines":["x.example"]},"mark":"m","left_out":[{"line":2,"text":"?","error":"not a rule"}],"left_out_count":1}""",
        )
        // The address is the one that was typed.
        val draft = MitmListDraft.of(got, "file", "https://a.example/x")
        assertEquals(MitmList(name = "X", source = "https://a.example/x", lines = listOf("x.example")), draft.list)
        assertEquals("1 line is no rule and was left out.\nLine 2: not a rule", draft.note)
        assertEquals("file", MitmListDraft.of(got.copy(list = MitmList(name = "")), "file", "").list.name)
    }

    /** Also when there are none: the core keeps what an app leaves out. */
    @Test
    fun isAlwaysSent() {
        val o = Config(policies = listOf(Policy(id = 1, name = "One"))).toJson()
        assertEquals(0, o.getJSONArray("mitm_lists").length())
        assertEquals(0, o.getJSONArray("policies").getJSONObject(0).getJSONArray("mitm_lists").length())
        val full = config.copy(mitmLists = listOf(followed.copy(waiting = MitmUpdate(listOf("a.example"), "2"), skipped = "1", description = "d", rest = mapOf("new" to """{"v":[1]}"""))))
        assertEquals(full, Config.parse(full.toJson().toString()))
    }

    @Test
    fun offers() {
        val new = MitmUpdate(listOf("ads.example", "shop.example"), "2")
        val l = followed.offered(new)
        assertEquals(followed.copy(waiting = new), l)
        val changes = MitmChanges(l.lines, new.lines)
        assertEquals(listOf("shop.example"), changes.added)
        assertEquals(listOf("# by x", "!bank.example"), changes.removed)
        assertEquals(1, changes.opened)
        assertFalse(changes.reordered)
        assertTrue(MitmChanges(listOf("a", "b"), listOf("b", "c", "a")).reordered)
        assertTrue(MitmChanges(listOf("a"), listOf("a", "a")).reordered)
        // Turned down: not again, until the address has something else.
        val no = l.answered(false)
        assertEquals(followed.copy(skipped = "2"), no)
        assertEquals(no, no.offered(new))
        assertEquals("3", no.offered(MitmUpdate(listOf("z.example"), "3")).waiting?.mark)
        // The address went back to what is in use.
        assertEquals(followed, no.offered(MitmUpdate(followed.lines, "1")))
        assertEquals(followed.copy(lines = new.lines), l.answered(true))
    }

    @Test
    fun acceptsNewVersions() {
        fun read(mark: String, line: String) = MitmListImport(MitmList(name = "Ads", lines = listOf(line)), mark)
        val all = config.copy(mitm = Interception(acceptIncoming = true))
        val c = (all.offerMitmList("Ads", followed.source, read("2", "new.example")) as RuleListRefresh.Changed).config
        assertEquals(followed.copy(lines = listOf("new.example")), c.mitmList("Ads"))
        assertEquals(RuleListRefresh.Same, c.offerMitmList("Ads", followed.source, read("2", "new.example")))
        // Not one that was turned down, nor while one waits from before.
        val no = all.copy(mitmLists = listOf(followed.copy(skipped = "3")))
        assertEquals(RuleListRefresh.Same, no.offerMitmList("Ads", followed.source, read("3", "no.example")))
        // Also once it comes back.
        val back = (no.offerMitmList("Ads", followed.source, read("2", "new.example")) as RuleListRefresh.Changed).config
        assertEquals(RuleListRefresh.Same, back.offerMitmList("Ads", followed.source, read("3", "no.example")))
        val waits = all.copy(mitmLists = listOf(followed.copy(waiting = MitmUpdate(listOf("waits.example"), "4"))))
        val later = (waits.offerMitmList("Ads", followed.source, read("5", "later.example")) as RuleListRefresh.Changed).config
        assertEquals("5", later.mitmList("Ads")!!.waiting?.mark)
        assertEquals(followed.lines, later.mitmList("Ads")!!.lines)
    }

    @Test
    fun answersOnlyWhatWasShown() {
        val read = MitmListImport(MitmList(name = "Other Name", lines = listOf("new.example")), "2")
        val c = (config.offerMitmList("Ads", followed.source, read) as RuleListRefresh.Changed).config
        assertEquals(listOf("Ads"), c.updatesWaiting)
        assertEquals(followed.lines, c.mitmList("Ads")!!.lines)
        assertEquals(RuleListRefresh.Same, c.offerMitmList("Ads", followed.source, read))
        assertEquals(RuleListRefresh.OtherList, c.offerMitmList("Ads", "https://else.example/", read))
        assertNull(c.answerMitmList("Ads", "1", true))
        assertEquals(listOf("new.example"), c.answerMitmList("Ads", "2", true)!!.mitmList("Ads")!!.lines)
    }

    @Test
    fun savesAndRemoves() {
        assertNull(config.withoutMitmList("Ads"))
        assertEquals(listOf("Ads"), config.withoutMitmList("Mine")!!.mitmLists.map { it.name })
        val waits = config.copy(mitmLists = listOf(followed.offered(MitmUpdate(listOf("new.example"), "2"))) + config.mitmLists.drop(1))
        // A new name, the policies follow, and what waits goes on waiting.
        val c = waits.withMitmList(followed.copy(name = " Pages "), "Ads")
        assertEquals(listOf("Pages"), c.policies[0].mitmLists)
        assertEquals("2", c.mitmList("Pages")!!.waiting?.mark)
        // The person typed just what waits.
        assertNull(waits.withMitmList(followed.copy(lines = listOf("new.example")), "Ads").mitmList("Ads")!!.waiting)
        // Another address: what the earlier one had is no word about it.
        assertNull(waits.withMitmList(followed.copy(source = "https://b.example/"), "Ads").mitmList("Ads")!!.waiting)
        assertNull(config.mitmListProblem(followed, "Ads"))
        assertNotNull(config.mitmListProblem(followed.copy(source = "http://b.example/"), "Ads"))
        assertNotNull(config.mitmListProblem(followed.copy(name = "Mine"), "Ads"))
        assertNotNull(config.mitmListProblem(followed.copy(name = " "), null))
    }

    @Test
    fun policiesWait() {
        val held = config.policies[1].copy(mitmHeld = true).usingMitm("Mine", true)
        assertEquals(listOf("Two"), config.copy(policies = listOf(config.policies[0], held)).waitingForYes.map { it.name })
        assertEquals(true, JSONObject(held.toJson().toString()).getBoolean("mitm_held"))
        assertEquals(config.policies[1], held.usingMitm("Mine", false))
        // The person's own, also of a policy a router gives.
        val p = config.policies[0]
        assertTrue(p.sameOnRouter(p.copy(mitmLists = emptyList())))
        assertEquals(emptyList<String>(), config.savingOwn(p.copy(mitmLists = emptyList()), p, emptySet(), emptySet()).policies[0].mitmLists)
    }

    @Test
    fun looksOnceADay() {
        val now = 1_800_000_000_000L
        val hour = 3600_000L
        val lists = config.mitmLists
        fun MitmListTimes.count(at: Long, of: List<MitmList> = lists) = due(of, at).size
        assertEquals(listOf(followed), MitmListTimes().due(lists, now))
        val day = MitmListTimes().looked(followed.source, true, now)
        assertEquals(0, day.count(now + 23 * hour))
        assertEquals(1, day.count(now + 25 * hour))
        assertEquals("the clock was wrong", 1, day.count(now - hour))
        assertEquals("a new name", 0, day.count(now, listOf(followed.copy(name = "Other"))))
        assertEquals("a new address", 1, day.count(now, listOf(followed.copy(source = "https://b.example/"))))
        assertEquals(day, MitmListTimes.parse(day.toJson().toString()))
        assertEquals(1, day.keeping(emptyList()).count(now))
        // Not reached: sooner, but each time later, and never after a day.
        var t = day.looked(followed.source, false, now)
        assertEquals(0, t.count(now + hour / 2))
        assertEquals(1, t.count(now + hour))
        t = t.looked(followed.source, false, now)
        assertEquals(0, t.count(now + hour))
        assertEquals(1, t.count(now + 2 * hour))
        repeat(70) { t = t.looked(followed.source, false, now) }
        assertEquals(0, t.count(now + 23 * hour))
        assertEquals(1, t.count(now + 24 * hour))
        // Answered, but what it had could not be saved: the failures count on.
        t = day.looked(followed.source, true, now).looked(followed.source, false, now, 2)
        assertEquals(0, t.count(now + 3 * hour))
        assertEquals(1, t.count(now + 4 * hour))
        assertEquals(MitmListTimes(), MitmListTimes.parse("x"))
    }
}
