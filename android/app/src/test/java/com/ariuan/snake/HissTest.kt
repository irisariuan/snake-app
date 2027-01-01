package com.ariuan.snake

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Rules in version 2 of the rule language. */
class HissTest {
    private val text = "@rules 2\n\n# mine\nif network(\"Home\") {\n  nas.example\n  nas.example\n}\nads.example -> drop\n"
    private val policy = Policy(id = 1, name = "P", enabled = true)

    private fun hiss(vararg lines: String) = policy.copy(domains = listOf(HISS_HEAD) + lines)

    @Test
    fun theFirstLineSaysTheVersion() {
        assertTrue(isHiss("\uFEFF\n  @rules 2\r\na.example"))
        assertTrue(isHiss(listOf("", "@rules 3")))
        assertFalse(isHiss("# note\n@rules 2"))
        assertFalse(isHiss(""))
        assertFalse(isHiss("a.example\n@rules 2"))
        assertEquals("a.example\n", withoutHead("\n@rules 2\n\na.example\n"))
        assertEquals("", withoutHead("@rules 2"))
    }

    @Test
    fun everyLineStays() {
        val p = RuleText.apply("app:id:org.example.a", text, policy.copy(asns = listOf(5), cidrs = listOf("192.0.2.0/24")))
        assertEquals(text.split("\n"), p.domains)
        assertTrue(p.asns.isEmpty() && p.cidrs.isEmpty())
        assertEquals(listOf("id:org.example.a"), p.apps)
        assertEquals(text, RuleText.sitesText(p))
        assertEquals(p.domains, Policy.from(p.toJson()).domains)
        val list = RuleList("L", asns = listOf(5)).withText(text)
        assertEquals(text, RuleList.from(list.toJson()).text)
        assertNull(list.problemIn(text))
        // Back in version 1 the lines are read again.
        assertEquals(listOf("a.example"), RuleText.apply("", "a.example\n\nasn:5", p).domains)
    }

    @Test
    fun countsWhatSaysSomething() {
        assertEquals(5, RuleList("L", domains = text.split("\n")).count)
        assertEquals("5 rules", RuleText.summary(RuleText.parse(text, RULES_SITES)))
        assertEquals("No rules", RuleText.summary(RuleText.parse("@rules 2\n# a", RULES_SITES)))
        assertTrue(hiss("# nothing").takesNothing)
        assertFalse(hiss("a.example").takesNothing)
        assertTrue(RuleText.hiddenNote(text, 0)!!.contains("5 rules"))
        assertNull(RuleText.hiddenNote("@rules 2\n", 0))
        // Apps are in a box of their own, which has no version.
        assertEquals(RuleText.Kind.App, RuleText.parse("app:id:a.b", RULES_APPS).single().kind)
    }

    @Test
    fun plainLinesAreRead() {
        val r = HissLines(
            listOf(
                HISS_HEAD, "a.example # one", "10.0.0.0/8", "!b.example", "c.example", "  -> drop", "d.example,", "e.example -> drop",
                "f.example and", "port == 443", "g.example", "or h.example", "if network(\"Home\") {", "  i.example", "  !j.example", "}", "2001:db8::1", "x.example and port != 5",
            ),
        )
        assertEquals(listOf("a.example", "10.0.0.0/8", "2001:db8::1"), r.takes)
        assertEquals(listOf("b.example", "j.example"), r.leavesOut)
        assertFalse(r.unread)
        assertTrue(HissLines(listOf(HISS_HEAD, "a.example", "!(b.example|c.example)")).unread)
        val lost = HissLines(listOf(HISS_HEAD, "a.example", "/a(b/"))
        assertTrue(lost.unread && lost.takes.isEmpty())
        val inside = HissLines(listOf(HISS_HEAD, "const a = (", "a.example", ")"))
        assertTrue(inside.takes.isEmpty())
    }

    private fun Policy.uses(rule: RecordRule, lists: List<RuleList> = emptyList()) =
        Config(policies = listOf(this), ruleLists = lists).usesOf(rule, emptyList(), null, null).singleOrNull()?.policy

    private val site = "github.com" to "github.com"
    private val address = "203.0.113.9" to "cidr:203.0.113.9/32"

    @Test
    fun aConnectionsRuleIsAdded() {
        assertEquals(listOf(HISS_HEAD, "a.example", "github.com"), hiss("a.example", "").uses(site)!!.domains)
        val withAddress = hiss("a.example").uses(address)!!
        assertEquals(listOf(HISS_HEAD, "a.example", "203.0.113.9/32"), withAddress.domains)
        assertTrue(withAddress.cidrs.isEmpty())
        // It would then take only that site.
        assertNull(hiss("ads.example -> drop").uses(site))
        assertNull(hiss().uses(site))
        // Only for one app, or at times: the site would be for all of them.
        assertNull(hiss("if app(id: 'x.y') {", "  b.example", "}").uses(site))
        assertNull(hiss("app(id: 'x.y') and b.example").uses(site))
        assertNull(hiss("a.example", "!github.com").uses(site))
        assertNull(hiss("a.example", "!(github.com|b.example)").uses(site))
        assertEquals(1, hiss("a.example", "!b.example").uses(site)!!.id)
        assertNull(hiss("a.example").copy(lists = listOf("L")).uses(site, listOf(RuleList("L", domains = listOf(HISS_HEAD, "!github.com")))))
        // Taken already.
        assertNull(hiss("com.example", "github.com").uses(site))
        // Only the first line: the apps are whole.
        val apps = hiss().copy(apps = listOf("id:org.example.a"))
        assertEquals(listOf("id:org.example.a", "id:org.example.b"), apps.uses("B" to "app:id:org.example.b")!!.apps)
        assertNull(apps.copy(domains = apps.domains + "a.example").uses("B" to "app:id:org.example.b"))
    }

    @Test
    fun aListKeepsToTheVersionOfItsPolicies() {
        val new = RuleList("L", domains = listOf(HISS_HEAD, "a.example"))
        fun with(p: Policy) = Config(policies = listOf(p.copy(lists = listOf("L"))), ruleLists = listOf(RuleList("L", domains = listOf("a.example"))))
        assertTrue(with(policy).listProblem(new, "L")!!.contains("version 1"))
        assertNull(with(hiss("b.example")).listProblem(new, "L"))
        val c = with(policy).copy(ruleLists = listOf(new))
        assertEquals("L", c.listTooNew(c.policies.single()))
        assertNull(c.listTooNew(hiss().copy(lists = listOf("L"))))
        assertTrue(with(policy).refreshList(RuleList("L", domains = listOf("a.example")), RuleListImport(new)) is RuleListRefresh.Refused)
    }

    @Test
    fun extensionsAreFound() {
        val c = Config(policies = listOf(hiss("extension('Pick') == \"work\" -> route", "extension(name: \"other\") == \"x\"")))
        assertEquals(1, c.policiesAsking("pick").size)
        assertEquals(1, c.policiesAsking("other").size)
        assertEquals(0, c.policiesAsking("pic").size)
        assertEquals("extension('new') == \"work\" -> route", c.policies.single().domains.asking("pick", "new")[1])
        val used = Config(policies = listOf(hiss("use late, seen from extension \"pick\"", "late(22) -> route")))
        assertEquals(1, used.policiesAsking("Pick").size)
        assertEquals("use late, seen from extension \"new\"", used.policies.single().domains.asking("pick", "new")[1])
    }

    @Test
    fun rulesThatAskWhoConnects() {
        assertTrue(hissAsksWho(listOf(HISS_HEAD, "const a = app (id: 'x.y')")))
        assertFalse(hissAsksWho(listOf(HISS_HEAD, "# app('x')", "my-app.example")))
    }

    @Test
    fun aMitmRuleIsInTheVersionOfItsPolicy() {
        val c = Config(policies = listOf(hiss("a.example"), policy.copy(id = 2)))
        val new = c.addingRule("a.example -> drop", 1)!!
        assertEquals(listOf(HISS_HEAD, "a.example -> drop"), new.policies[0].mitm)
        assertEquals(listOf("drop:a.example"), c.addingRule("drop:a.example", 2)!!.policies[1].mitm)
        assertNull(c.addingRule("drop:a.example", 3))
        // The first fake() that fits answers; the version stays in front.
        val more = new.addingRule("a.example/x -> fake('hi')", 1)!!.addingRule("b.example\n  -> record", 1)!!.policies[0].mitm
        assertEquals(listOf(HISS_HEAD, "a.example/x -> fake('hi')", "a.example -> drop", "b.example", "  -> record"), more)
        // An emptied tab says its version again.
        assertEquals(listOf(HISS_HEAD, "a.example -> drop"), addingToTab("a.example -> drop", listOf("")))
        assertEquals(1, placeOf("a.example/x -> fake('hi')", more))
        assertEquals(3, placeOf("b.example\n  -> record", more))
        assertEquals(1, placeOf("drop:a.example", listOf("b.example", "drop:a.example")))
    }

    @Test
    fun theMitmTabInVersion2() {
        val text = "$HISS_HEAD\n\nif app('curl') {\n  a.example\n}\n# why\n"
        val p = hiss("a.example").withSites(text)
        // As it was typed: the indent and the empty lines too.
        assertEquals(text.trimEnd().lines(), p.mitm)
        assertTrue(p.hasSites && !p.mixesVersions)
        assertEquals(text.trimEnd(), p.sitesTabText())
        val none = p.withSites("$HISS_HEAD\n")
        assertTrue(none.mitm.isEmpty() && !none.hasSites)
        assertEquals("$HISS_HEAD\n", none.sitesTabText())
        assertFalse(p.withSites("$HISS_HEAD\n# only a note").hasSites)
    }

    @Test
    fun oneVersionForAPolicy() {
        val tab = listOf(HISS_HEAD, "a.example")
        assertTrue(hiss("a.example").copy(mitm = listOf("a.example")).mixesVersions)
        assertTrue(Policy(id = 1, name = "P", domains = listOf("a.example"), mitm = tab).mixesVersions)
        // Without other rules the tab says the version.
        val alone = Policy(id = 1, name = "P", apps = listOf("id:a.b"), mitm = tab)
        assertTrue(!alone.mixesVersions && alone.inHiss)
        assertTrue(alone.copy(from = Origin("k")).mixesVersions)
        assertFalse(Policy(id = 1, name = "P", mitm = listOf("a.example")).inHiss)
    }

    @Test
    fun theConversionOfBothTexts() {
        val rules = Conversion.parse("""{"apps":[],"text":"@rules 2\na.example\n","notes":[{"rule":"a","text":"x"}],"lost":0}""")
        val tab = Conversion.parse("""{"apps":[],"text":"@rules 2\n# not converted: b\n","notes":[{"rule":"b","text":"this has no form","lost":true}],"lost":1}""")
        val both = rules.copy(tab = tab)
        assertEquals(1, both.allLost)
        assertEquals(listOf("b", "a"), both.allNotes.map { it.rule })
        assertEquals("a.example", rules.toAdd())
        assertEquals("this has no form", runCatching { tab.toAdd() }.exceptionOrNull()?.message)
        val q = Conversion.question("a.example", RULES_INTERCEPT)
        assertEquals("intercept", q.getString("mode"))
        assertFalse(q.has("apps"))
    }

    @Test
    fun whatTheMitmTabNames() {
        val c = Config(policies = listOf(hiss("a.example").copy(mitm = listOf(HISS_HEAD, "a.example -> run('clean')", "b.example and extension(\"pick\") == 'x' -> drop"))))
        assertEquals(1, c.policiesAsking("clean").size)
        assertEquals(1, c.policiesAsking("Pick").size)
        assertEquals(0, c.policiesAsking("clea").size)
        val leads = hiss("a.example -> redirect('b.example')", "# x -> redirect('y')", "c.example").copy(lists = listOf("L"))
        val with = Config(policies = listOf(leads), ruleLists = listOf(RuleList("L", domains = listOf("redirect:d.example;to:e.example"))))
        assertEquals(listOf("a.example -> redirect('b.example')", "redirect:d.example;to:e.example"), with.redirects(leads))
        assertTrue(c.mitmListProblem(MitmList("L", lines = listOf(HISS_HEAD)), null)!!.contains(HISS_HEAD))
    }

    @Test
    fun rulesByTheClock() {
        fun c(vararg lines: String) = Config(policies = listOf(hiss(*lines)))
        assertTrue(c("a.example", "on time(22:00) -> turn_on('Work')").goesByClock)
        assertFalse(c("# on time(22:00)", "on-time.example", "a.example and time in 22:00..23:00 -> drop").goesByClock)
        assertTrue(Config(ruleLists = listOf(RuleList("L", domains = listOf(HISS_HEAD, "a.example, on time (7:00) -> set(\$x, true)")))).goesByClock)
    }

    @Test
    fun theCoreIsToldTheTimeZone() {
        val told = ArrayList<Pair<String, Int>>()
        val core = object : CoreApi by UnopenedCore("") {
            override fun setZone(name: String, ahead: Int) { told += name to ahead }
        }
        val summer = java.time.Instant.parse("2026-07-01T00:00:00Z")
        core.tellZone(java.time.ZoneId.of("Europe/Paris"), summer)
        core.tellZone(java.time.ZoneId.of("GMT-03:30"), summer)
        assertEquals(listOf("Europe/Paris" to 7200, "GMT-03:30" to -12600), told)
    }

    @Test
    fun aNewLineKeepsTheIndent() {
        assertEquals("if a {\n  b\n  c" to 13, keepingIndent("if a {\n  bc", 10, 10, "if a {\n  b\nc", 11))
        assertNull(keepingIndent("a", 1, 1, "a\n", 2))
        assertNull(keepingIndent("  a", 3, 3, "  ab", 4))
        // Pasted lines stay as they are.
        assertNull(keepingIndent("  a", 3, 3, "  a\nb\n", 6))
        // In place of what was selected.
        assertEquals("  a\n  d" to 6, keepingIndent("  abcd", 3, 5, "  a\nd", 4))
        assertNull(keepingIndent("", 0, 0, "\n", 1))
        // Something deleted behind a line end is no Enter: Backspace, Delete, Cut.
        assertNull(keepingIndent("  a\n ", 5, 5, "  a\n", 4))
        assertNull(keepingIndent("  a\nb", 4, 4, "  a\n", 4))
        assertNull(keepingIndent("  a\nbc", 4, 6, "  a\n", 4))
        assertNull(keepingIndent("  a\n  b", 6, 6, "  a\n b", 5))
    }

    @Test
    fun theCursorStaysInItsLine() {
        val was = "@rules 2\na.example->drop\nb"
        val now = "@rules 2\na.example -> drop\nb\n"
        assertEquals(now.indexOf("drop"), samePlace(was, was.indexOf("drop"), now))
        assertEquals(now.indexOf("\nb") + 2, samePlace(was, was.length, now))
        assertEquals(1, samePlace("a\nb\nc", 5, "a"))
    }

    @Test
    fun installedAppsAreSuggested() {
        val apps = listOf(InstalledApp("com.android.chrome", "Chrome", false), InstalledApp("org.example.mail", "Mail", false))
        fun at(line: String, behind: String = ""): String? {
            val t = "@rules 2\n$line$behind"
            val c = packageCompletion(t, t.length - behind.length, apps, RULES_SITES) ?: return null
            return applySuggestion(t, c, c.items.first()).first.substringAfter('\n')
        }
        assertEquals("app(id: 'com.android.chrome'", at("app(id: 'chr"))
        assertEquals("a.example or app(id: 'com.android.chrome')", at("a.example or app(chr", ")"))
        assertEquals("app(id: 'org.example.mail') and x.example", at("app(\"mai", "l\") and x.example"))
        assertNull(at("app("))
        assertNull(at("my-app(chr"))
        assertNull(at("app('chrome') and chr"))
        assertNull(packageCompletion("app(chr", 7, apps, RULES_SITES))
    }

    @Test
    fun theCoresConversion() {
        val q = Conversion.question(listOf("id:a.b"), "a.example", allTraffic = true, lists = false)
        assertEquals("""["id:a.b"]""", q.getJSONArray("apps").toString())
        assertTrue(q.getBoolean("all_traffic") && !q.getBoolean("lists"))
        val c = Conversion.parse(
            JSONObject("""{"apps":[],"text":"@rules 2\na.example","notes":[{"rule":"","text":"apps"},{"rule":"x","text":"gone","lost":true}],"lost":1}""").toString(),
        )
        assertEquals(listOf("gone", "apps"), c.notes.map { it.text })
        assertEquals(1, c.lost)
        assertTrue(isHiss(c.text))
    }
}
