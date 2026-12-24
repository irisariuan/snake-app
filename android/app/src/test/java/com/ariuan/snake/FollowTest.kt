package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FollowTest {
    private val config = Config.parse(
        """
        {"version":1,"mode":"isolated","revision":"a-1","routers":[{"key":"k","name":"Flat"}],
         "policies":[{"id":1,"name":"P","enabled":true,"folder":"F","all_traffic":true,"all_traffic_rules":true,"lists":["L"],"via":"k","action":"via","via_fallback":"block","from":{"router":"k","id":7,"later":1}},
                     {"id":2,"name":"Mine","enabled":true,"domains":["a.example"]}],
         "profiles":[{"id":1,"name":"Own","policies":[1,2]},{"id":2,"name":"Flat","policies":[1],"from":{"router":"k"}}],"default_profile":2,"profile_switches":true,
         "rule_lists":[{"name":"L","domains":["v.example"],"from":{"router":"k","name":"Video"}},{"name":"Own"}]}
        """.trimIndent(),
    )

    @Test
    fun theCoresAnswersAreRead() {
        val s = Status.parse(
            """{"version":"1","features":["follow_router"],"follows":[
                {"router":"k","profile":3,"state":"ok","problem":"p","may_edit":true,"checked":"2026-12-23T18:04:05.123456789+08:00"},
                {"router":"l","state":"waiting"}]}""",
        )
        val f = s.following("k")!!
        assertTrue(f.mayEdit && f.profile == 3 && f.checked != null && f.changed == null)
        assertTrue(s.following("l")!!.isWaiting)
        assertTrue(s.mayEdit(config.policies[0]))
        assertFalse(s.mayEdit(config.policies[1]))
        val info = FollowInfo.parse(
            """{"name":"Pixel","code":"AB","follows":[{"router":"k","others":2,"tunnels":[{"id":"wgc1","name":"Tokyo","choice":"","now":"/via"},{"id":"wgc2","name":"W","choice":"/block","now":"/block"}],
                "policies":[{"id":1,"notes":["n"],"kill_forced":true}]},{"router":"l","tunnels":null,"policies":null}]}""",
        )
        assertTrue(info.notes(1).killForced)
        assertEquals(mapOf("wgc1" to "home", "wgc2" to FollowDetail.BLOCK), info.of("k")!!.choosing("wgc1", "home").choices)
        assertEquals(emptyList<FollowDetail.Tunnel>(), info.of("l")!!.tunnels)
        assertEquals("", FollowInfo.parse("""{"name":"Pixel","follows":null}""").code)
    }

    /** What the core marks as the router's is known, and kept in a save. */
    @Test
    fun theMarksAreKept() {
        assertEquals("a-1", config.revision)
        assertEquals(7, config.policies[0].from!!.id)
        assertTrue(config.policies[0].allTrafficRules)
        val json = config.toJson()
        assertFalse(json.has("revision"))
        val again = Config.parse(json.toString())
        assertEquals(config.copy(revision = null), again)
        assertEquals("Video", again.ruleLists[0].from!!.name)
        assertNull(again.policies[1].from)
    }

    /** The router's folder holds its policies and nothing else, and moves as a whole. */
    @Test
    fun theFolderIsTheRouters() {
        val c = Config.parse(
            """{"version":1,"mode":"isolated","routers":[{"key":"k","name":"Flat"}],
                "folders":[{"name":"Flat","from":{"router":"k"}},{"name":"Mine"}],
                "policies":[{"id":1,"name":"A","folder":"Flat","from":{"router":"k","id":7}},{"id":2,"name":"B","folder":"Flat","from":{"router":"k","id":8}},{"id":3,"name":"C"}]}""",
        )
        assertEquals("k", c.folders[0].from!!.router)
        assertEquals(c.folders, Config.parse(c.toJson().toString()).folders)
        assertEquals("k", c.followedRouter("Flat")!!.key)
        assertNull(c.followedRouter("Mine"))
        val rows = c.policyRows()
        val b = rows.indexOf(PolicyRow.PolicyItem(2))
        assertTrue(c.stays(rows[b]) && !c.stays(PolicyRow.FolderRow("Flat")) && !c.stays(PolicyRow.PolicyItem(3)))
        // They have no arrow that does anything.
        assertEquals(c, c.stepRow(rows, b, true))
        assertEquals(c, c.stepRow(rows, b, false))
        // One up goes from behind the folder to in front of it.
        val up = c.stepRow(rows, rows.indexOf(PolicyRow.PolicyItem(3)), true)
        assertEquals(listOf(3, 1, 2), up.policies.map { it.id })
        assertEquals("", up.policies[0].folder)
        val back = up.stepRow(up.policyRows(), 0, false)
        assertEquals(listOf(1, 2, 3), back.policies.map { it.id })
        assertEquals("", back.policies[2].folder)
        assertEquals(c, c.setParent("Mine", "Flat"))
        assertEquals("Mine", c.setParent("Flat", "Mine").folder("Flat")!!.parent)
        assertNull(c.stopFollowing("k", remove = false).folder("Flat")!!.from)
        assertNull(c.stopFollowing("k", remove = true).folder("Flat"))
    }

    @Test
    fun aPolicyBecomesTheirOwn() {
        val c = Config.parse(
            """{"version":1,"mode":"isolated","routers":[{"key":"k","name":"Flat"}],"profile_switches":true,
                "folders":[{"name":"Flat","parent":"Out","from":{"router":"k"}},{"name":"Out"}],
                "rule_lists":[{"name":"L","domains":["v.example"],"from":{"router":"k","name":"V"}}],
                "policies":[{"id":9,"name":"Mine"},{"id":1,"name":"A","folder":"Flat","from":{"router":"k","id":7}},
                            {"id":2,"name":"B","folder":"Flat","lists":["L"],"from":{"router":"k","id":8}},{"id":3,"name":"C","folder":"Flat","from":{"router":"k","id":9}}],
                "profiles":[{"id":1,"name":"Flat","policies":[1,2,3],"from":{"router":"k"}}]}""",
        )
        fun ids(c: Config) = c.policies.map { it.id }
        val one = c.makeOwn(2, keep = false)
        assertEquals(listOf(9, 2, 1, 3), ids(one))
        assertEquals("Out", one.policies[1].folder)
        assertNull(one.policies[1].from)
        assertEquals(listOf("L 2"), one.policies[1].lists)
        assertEquals(listOf("L 2"), one.ruleLists.map { it.name })
        assertEquals(listOf(1, 2, 3), one.profiles[0].policies)
        assertEquals(listOf(9, 1, 2, 3), ids(c.makeOwn(1, keep = false)))
        assertEquals(listOf(9, 1, 2, 3), ids(c.makeOwn(3, keep = false)))
        val two = c.makeOwn(2, keep = true)
        assertEquals(listOf(9, 10, 1, 2, 3), ids(two))
        assertEquals(listOf(1, 10, 3), two.profiles[0].policies)
        assertEquals(listOf("L", "L 2"), two.ruleLists.map { it.name })
        assertFalse(two.policies.first { it.id == 2 }.enabled)
        // One for all traffic goes behind them, but the first stays the first.
        val all = c.copy(policies = c.policies.map { it.copy(allTraffic = true) })
        assertEquals(listOf(9, 1, 3, 2), ids(all.makeOwn(2, keep = false)))
        assertEquals(listOf(9, 1, 2, 3), ids(all.makeOwn(1, keep = false)))
        // The router's list that one of theirs uses too stays, as theirs.
        val shared = c.copy(policies = c.policies.map { if (it.id == 9) it.copy(lists = listOf("L")) else it }).makeOwn(2, keep = false)
        assertEquals(listOf("L" to null, "L 2" to null), shared.ruleLists.map { it.name to it.from })
        // From a folder that is off nothing comes on.
        val off = c.copy(folders = c.folders.map { if (it.from != null) it.copy(off = true) else it }).makeOwn(1, keep = false)
        assertEquals(listOf(2, 3), off.profiles[0].policies)
        assertFalse(off.policies.first { it.id == 1 }.enabled)
        assertEquals(c, c.makeOwn(9, keep = false))
    }

    @Test
    fun askingShowsAtOnce() {
        val s = Status().asking("k")
        assertTrue(s.following("k")!!.isWaiting)
        assertNull(s.notFollowing("k").following("k"))
    }

    @Test
    fun followingEnds() {
        val kept = config.stopFollowing("k", remove = false)
        assertEquals(listOf(1, 2), kept.policies.map { it.id })
        assertTrue(kept.policies.all { it.from == null } && kept.profiles.all { it.from == null } && kept.ruleLists.all { it.from == null })
        val gone = config.stopFollowing("k", remove = true)
        assertEquals(listOf(2), gone.policies.map { it.id })
        assertEquals(listOf(listOf(2)), gone.profiles.map { it.policies })
        assertEquals(0, gone.defaultProfile)
        assertEquals(listOf("Own"), gone.ruleLists.map { it.name })
    }

    /** Its policies stay as the person's own, and none that went through it goes out directly. */
    @Test
    fun aForgottenRouterIsNotFollowed() {
        val c = config.forgetRouter("k")
        assertNull(c.policies[0].from)
        assertEquals(ACTION_BLOCK, c.policies[0].action)
    }

    @Test
    fun onlyTheRoutersPartCounts() {
        val p = config.policies[0]
        assertTrue(p.sameOnRouter(p.copy(enabled = false, folder = "")))
        assertFalse(p.sameOnRouter(p.copy(domains = listOf("b.example"))))
    }

    @Test
    fun onlyWhatWasEditedIsSavedHere() {
        val opened = config.policies[0]
        val were = config.profilesUsing(opened.id)
        // Meanwhile the router changed its rules, and the switch was used.
        val now = opened.copy(enabled = !opened.enabled, domains = opened.domains + "new.example")
        val c = config.copy(policies = config.policies.map { if (it.id == now.id) now else it })
        val saved = c.savingOwn(opened.copy(folder = "Mine"), opened, were, were)
        assertEquals(now.copy(folder = "Mine"), saved.policies[0])
        assertEquals(were, saved.profilesUsing(opened.id))
        assertEquals(emptySet<Int>(), c.savingOwn(opened, opened, emptySet(), were).profilesUsing(opened.id))
        // Another app put it in a profile that the editor left alone.
        assertEquals(were, c.savingOwn(opened, opened, emptySet(), emptySet()).profilesUsing(opened.id))
    }
}
