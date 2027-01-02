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

    // Version 2.1: one text for both places.

    private val one = listOf(
        ONE_TEXT_HEAD, "# mine", "a.example", "@place mitm { # opens", "  const b = b.example", "  if \$x {", "    \$b -> record", "  } else {", "    c.example", "  }", "  !d.example", "}", "", "e.example -> drop",
    )
    private val both = policy.copy(domains = one)

    @Test
    fun theVersionWithOneText() {
        assertTrue(isOneText("\n@rules 2.1\na.example") && isOneText("@rules 3") && isOneText("@rules 2 # x"))
        assertFalse(isOneText("@rules  2\n") || isOneText("a.example\n@rules 2.1") || isOneText(""))
        assertTrue(both.isHiss && both.isOneText && !hiss("a.example").isOneText)
    }

    @Test
    fun theTwoPartsOfAText() {
        assertEquals(listOf(ONE_TEXT_HEAD, "# mine", "a.example", "", "e.example -> drop"), policyPart(one))
        assertEquals(one.subList(4, 11), mitmPart(one))
        assertEquals(listOf("a.example", "e.example -> drop"), hissRules(one))
        assertEquals("9 rules", RuleText.summary(RuleText.parse(one.joinToString("\n"), RULES_SITES)))
        assertTrue(RuleText.hiddenNote(one.joinToString("\n"), 0)!!.contains("2 rules"))
        assertTrue(both.hasSites && both.hasMitm && !both.takesNothing)
        // All of a text.
        val whole = listOf(ONE_TEXT_HEAD, "# why", "@place mitm # all", "a.example", "if \$x {", "b.example", "}")
        assertEquals(whole.drop(3), mitmPart(whole))
        assertTrue(policy.copy(domains = whole).takesNothing)
        assertEquals(listOf("a.example"), mitmPart(listOf(ONE_TEXT_HEAD, "@place policy {", "  b.example", "}", "@place mitm {", "a.example", "}")))
        // In version 2 the word means nothing here.
        assertTrue(mitmPart(listOf(HISS_HEAD, "@place mitm {", "a.example", "}")).isEmpty())
        assertFalse(opensSites(listOf(ONE_TEXT_HEAD, "@place mitm {", "# a.example", "}")))
    }

    @Test
    fun onlyPolicyRulesCountForConnections() {
        val r = HissLines(one + listOf("f.example"))
        assertEquals(listOf("a.example", "f.example"), r.takes)
        assertTrue(r.leavesOut.isEmpty() && !r.unread)
        val open = one.dropLast(2)
        assertEquals(open + "github.com", policy.copy(domains = open).uses(site)!!.domains)
        // What names an app there is not about who connects.
        assertFalse(hissAsksWho(listOf(ONE_TEXT_HEAD, "a.example", "@place mitm {", "app('x') and a.example -> drop", "}")))
        assertTrue(Config(policies = listOf(policy.copy(domains = listOf(ONE_TEXT_HEAD, "on join(\"Cafe\") -> turn_on(\"Work\")")))).goesByClock)
    }

    @Test
    fun aMitmRuleGoesInABlock() {
        fun add(rule: String, vararg lines: String) = Config(policies = listOf(policy.copy(domains = listOf(ONE_TEXT_HEAD) + lines))).addingRule(rule, 1)!!.policies.single().also { assertTrue(it.mitm.isEmpty()) }.domains.drop(1)
        assertEquals(listOf("a.example", "", "@place mitm {", "  b.example -> record", "}"), add("b.example -> record", "a.example", ""))
        val block = arrayOf("@place mitm {", "  a.example", "", "}", "c.example")
        val made = add("b.example\n  -> fake('x')", *block)
        assertEquals(listOf("@place mitm {", "  a.example", "  b.example", "    -> fake('x')", "}", "c.example"), made)
        assertEquals(3, placeOf("b.example\n  -> fake('x')", listOf(ONE_TEXT_HEAD) + made))
        assertEquals(listOf("@place mitm", "a.example", "b.example"), add("b.example", "@place mitm", "a.example"))
        // A router's policy keeps the tab for what is the person's.
        val from = both.copy(from = Origin("k"), mitm = listOf(ONE_TEXT_HEAD, "@place mitm", "a.example"))
        assertEquals(listOf(ONE_TEXT_HEAD, "@place mitm", "b.example -> fake('x')", "a.example"), from.withMitmRule("b.example -> fake('x')").mitm)
    }

    @Test
    fun pastedRulesGoWhereTheySay() {
        val old = "@rules 2.1\na.example\n"
        fun paste(text: String, at: Int = old.length, into: String = old) = pastingPlace(into, at, at, into.substring(0, at) + text + into.substring(at), at + text.length)
        assertEquals("$old@place mitm {\n  b.example\n}" to old.length + 27, paste("@rules 2.1\n# mine\n@place mitm\n\nb.example\n"))
        assertEquals("@rules 2.1\n@place policy {\n  b.example\n}\na.example\n", paste("@place policy\nb.example", 11)!!.first)
        assertEquals("@rules 2.1\na.ex\n@place mitm {\n  b.example\n}\nample\n", paste("@place mitm\nb.example", 15)!!.first)
        assertNull(paste("b.example\n@place mitm\n"))
        assertNull(paste("@place mitm {\nb.example\n}"))
        // All that there is, and a text in version 2.
        assertNull(paste("@place mitm\nb.example", 11, "@rules 2.1\n"))
        assertNull(paste("@place mitm\nb.example", 9, "@rules 2\n"))
        assertNull(pastingPlace(old, 11, 20, "@rules 2.1\n", 11))
    }

    @Test
    fun bothTextsBecomeOne() {
        val note = Conversion.Note("x", "gone", true)
        val was = Conversion(listOf("id:a.b"), "@rules 2\na.example\n", listOf(Conversion.Note("a", "b", false)), 0, Conversion(emptyList(), "@rules 2\n", listOf(note), 1))
        val c = was.upgraded(Conversion.parse("""{"text":"@rules 2.1\n\n@place mitm {\n  a.example\n    -> record\n}\n","notes":[{"rule":"y","text":"z"}],"lost":0}"""))
        assertEquals(1, c.allLost)
        assertEquals(listOf("gone", "b", "z"), c.allNotes.map { it.text })
        assertTrue(c.tab == null && c.apps == was.apps)
        assertEquals("a.example\n  -> record", c.copy(notes = emptyList()).toAddToOneText())
        assertEquals("gone", runCatching { c.toAddToOneText() }.exceptionOrNull()?.message)
        Conversion.upgrade("a", "b").let { assertTrue(it.getString("text") == "a" && it.getString("tab") == "b") }
        assertEquals(3, RuleCheck.parse("""{"lines":[],"mitm":3}""").mitm)
    }

    // A rule list with MITM rules.

    private fun block(vararg lines: String) = listOf(ONE_TEXT_HEAD, "ads.example", "@place mitm {") + lines + "}"

    @Test
    fun aListWithMitmRules() {
        val list = RuleList("L", domains = block("b.example"))
        assertEquals(2, list.count)
        assertEquals(1, list.policyCount)
        assertTrue(list.opensSites)
        val user = hiss("a.example").copy(lists = listOf("L"))
        val c = Config(policies = listOf(user, hiss("a.example").copy(id = 2), Policy(id = 3, name = "Old", domains = listOf("x.example"))), ruleLists = listOf(list))
        assertTrue(c.hasMitm(user) && !user.hasMitm)
        assertEquals(listOf("L"), c.listsOpening(user))
        // Held, it stays so when it is saved.
        val held = user.copy(mitmHeld = true)
        assertTrue(Policy.from(held.toJson()).mitmHeld)
        assertEquals(listOf("P"), c.copy(policies = listOf(held)).waitingForYes.map { it.name })
        // Only MITM rules name no traffic, and a policy for apps would take all of theirs.
        val only = list.copy(domains = listOf(ONE_TEXT_HEAD, "@place mitm", "b.example"))
        assertTrue(c.copy(ruleLists = listOf(only)).takesNothing(hiss().copy(lists = listOf("L"))))
        assertFalse(c.takesNothing(hiss().copy(lists = listOf("L"))))
        assertTrue(c.listProblem(only, "L")!!.contains("needs a rule"))
    }

    @Test
    fun otherMitmRulesOfAListWait() {
        val user = hiss("a.example").copy(lists = listOf("L"), rest = mapOf("uid" to "\"u\""))
        val list = RuleList("L", source = "https://a.example/l", domains = block("b.example"))
        val c = Config(policies = listOf(user, hiss("a.example").copy(id = 2)), ruleLists = listOf(list))
        fun refreshed(c: Config, lines: List<String>) = c.refreshList(list, RuleListImport(list.copy(domains = lines))) as RuleListRefresh.Changed
        val new = refreshed(c, block("b.example", "c.example"))
        assertEquals(listOf(true, false), new.config.policies.map { it.mitmHeld })
        assertEquals(listOf(1), new.held.map { it.id })
        // Other rules for connections do not ask, and fewer notes neither.
        // The core looks closer and lets it go on.
        val same = refreshed(c, listOf(ONE_TEXT_HEAD, "other.example", "@place mitm {", "# why", "b.example", "}"))
        assertTrue(same.held.isEmpty() && same.config.policies[0].mitmHeld)
        // But a name or "*" can say more by them.
        assertEquals(1, refreshed(c, listOf(ONE_TEXT_HEAD, "const x = y.example", "@place mitm {", "b.example", "}")).held.size)
        assertTrue(opensOthers(block("* -> record"), block("* -> record").map { it.replace("ads", "bank") }))
        assertTrue(refreshed(c, listOf(ONE_TEXT_HEAD, "ads.example")).config.policies.none { it.mitmHeld })
        // The person takes all that comes in.
        assertTrue(refreshed(c.copy(mitm = Interception(acceptIncoming = true)), block("c.example")).config.policies.none { it.mitmHeld })
        // In the list's editor they are asked.
        assertEquals(listOf(1), c.openingMore(list.copy(name = "M", domains = block("c.example")), "L").map { it.id })
        assertTrue(c.openingMore(list, null).isEmpty())
        assertTrue(RuleListImport.parse("""{"list":{"name":"L"},"mitm":2}""").note!!.contains("(2)"))
    }

    @Test
    fun twoRulesThatDisagree() {
        val v = """{"action":"block","policy_name":"P","rule":"a.example","against":"a.example -> drop","matched":true}"""
        assertTrue(Verdict.parse(v).describe(Config()).contains("a.example -> drop"))
        assertEquals("a.example -> drop", Record.parseList("""[{"verdict":$v}]""").single().against)
    }

    @Test
    fun aRoutersPolicyBecomesOneText() {
        val theirs = both.copy(from = Origin("k"), mitm = listOf(ONE_TEXT_HEAD, "@place mitm", "m.example"))
        val c = Config(policies = listOf(theirs)).stopFollowing("k", remove = false).policies.single()
        assertEquals(one + listOf("@place mitm {", "m.example", "}"), c.domains)
        // The router carried out the ones in its text: here they ask.
        assertTrue(c.mitm.isEmpty() && c.mitmHeld && c.from == null)
        val old = Config(policies = listOf(hiss("a.example").copy(from = Origin("k"), mitm = listOf(HISS_HEAD, "m.example")))).stopFollowing("k", remove = false).policies.single()
        assertTrue(old.mitm.size == 2 && !old.mitmHeld)
    }

    @Test
    fun blocksWrittenInOtherWays() {
        // All of these are MITM rules to the core (hiss.CompileBoth), so they ask.
        val ways = listOf(
            listOf(ONE_TEXT_HEAD, "ads.example", "@place mitm { bank.example -> record }"),
            listOf(ONE_TEXT_HEAD, "ads.example", "@place mitm {# mine", "bank.example -> record", "}"),
            listOf(ONE_TEXT_HEAD, "@place policy {", "if port == 80 {", "a.example }", "}", "@place mitm {", "bank.example -> record", "}"),
            listOf(ONE_TEXT_HEAD, "ads.example", "@place mitm {", "bank.example -> record }"),
            listOf(ONE_TEXT_HEAD, "@place policy {", "a.example -> drop # {", "}", "@place mitm { # }", "bank.example -> record", "}"),
        )
        val user = hiss("a.example").copy(lists = listOf("L"))
        for (w in ways) {
            assertTrue(w.toString(), opensSites(w))
            assertTrue(opensOthers(block(), w) && opensOthers(listOf(ONE_TEXT_HEAD, "ads.example"), w))
            val was = RuleList("L", domains = listOf("ads.example"))
            val r = Config(policies = listOf(user), ruleLists = listOf(was)).refreshList(was, RuleListImport(was.copy(domains = w))) as RuleListRefresh.Changed
            assertTrue(r.config.policies.single().mitmHeld && r.held.size == 1)
            // Held goes on in what is saved.
            assertTrue(Policy(id = 1, name = "P", domains = w, mitmHeld = true).toJson().getBoolean("mitm_held"))
        }
        // Texts do not count, and the rules behind a block are for connections again.
        val lines = listOf(ONE_TEXT_HEAD, "@place mitm {", "a.example -> replace('}', \"{\\\"\")", "b.example", "}", "c.example")
        assertEquals(lines.subList(2, 4), mitmPart(lines))
        assertEquals(listOf(ONE_TEXT_HEAD, "c.example"), policyPart(lines))
        // Where the end is hard to tell, each change asks.
        assertTrue(opensOthers(lines, lines + "d.example"))
        assertFalse(opensOthers(lines, lines))
        // A # in a text begins no note.
        val inText = listOf(ONE_TEXT_HEAD, "@place mitm {", "if request_url contains \"a #b\" {", "a.example -> record", "}", "}")
        assertEquals(inText.subList(2, 5), mitmPart(inText))
        assertTrue(opensOthers(inText, inText.dropLast(1) + listOf("bank.example -> record", "}")))
        // These go by what the policy takes.
        for (rule in listOf("~ads -> record", "/ads/ -> record", "ad?.example", "not x.example -> record", "port == 443 -> record", "a.example or b.example -> record")) {
            assertTrue(rule, opensOthers(block(rule), block(rule) + "shop.example"))
        }
        for (rule in listOf("a.example", "!a.example", "a.example/ads -> drop", "=a.example -> record", "a.example # mine")) assertFalse(rule, opensOthers(block(rule), block(rule) + "shop.example"))
        // A # in a regular expression neither: then a new rule gets a block of its own.
        val pattern = listOf(ONE_TEXT_HEAD, "@place mitm {", "if / #b/ {", "a.example -> record", "}", "}")
        assertEquals(pattern + listOf("", "@place mitm {", "  n.example", "}"), addingToOneText("n.example", pattern))
        // { in one above a block does not hide the block.
        assertTrue(opensSites(listOf(ONE_TEXT_HEAD, "/[/{]x/", "@place mitm {", "b.example", "}")))
        assertTrue(opensSites(listOf(ONE_TEXT_HEAD, "@place policy {", "/[/{]x/", "}", "@place mitm {", "b.example", "}")))
        // A new rule never goes in the block of another place.
        val made = addingToOneText("n.example", ways[3] + listOf("@place policy {", "p.example", "}"))
        assertEquals(listOf("", "@place mitm {", "  n.example", "}"), made.takeLast(4))
    }

    @Test
    fun aRoutersListAsksWhenThePolicyIsOnesOwn() {
        val list = RuleList("L", domains = block("b.example"), from = Origin("k"))
        for (rules in listOf(listOf(ONE_TEXT_HEAD, "a.example"), listOf(HISS_HEAD, "a.example"))) {
            val theirs = policy.copy(domains = rules, lists = listOf("L"), from = Origin("k"))
            assertTrue(Config(policies = listOf(theirs), ruleLists = listOf(list)).stopFollowing("k", remove = false).policies.single().mitmHeld)
        }
        // Names are given once in a text: both stay then.
        val named = policy.copy(domains = listOf(ONE_TEXT_HEAD, "const x = a.example", "x"), mitm = listOf(ONE_TEXT_HEAD, "@place mitm", "const x = b.example", "x"), from = Origin("k"))
        val own = Config(policies = listOf(named)).stopFollowing("k", remove = false).policies.single()
        assertEquals(named.domains to named.mitm, own.domains to own.mitm)
    }

    @Test
    fun anotherComputersListWithMitmRules() {
        val list = RuleList("L", domains = block("b.example"))
        val c = Config(policies = listOf(hiss("a.example").copy(lists = listOf("L"))), ruleLists = listOf(list))
        fun refreshed(lines: List<String>) = c.refreshList(list, RuleListImport(list.copy(domains = lines)), "Mac")
        val sites = refreshed(listOf(ONE_TEXT_HEAD, "more.example") + block("b.example").drop(1)) as RuleListRefresh.Changed
        assertFalse(sites.config.policies.single().mitmHeld)
        val either = list.copy(domains = block("a.example or b.example"))
        assertNull(c.copy(ruleLists = listOf(either)).listOnlyThere(either.copy(domains = either.domains + "shop.example"), "L", "Mac"))
        assertTrue(refreshed(listOf(ONE_TEXT_HEAD, "more.example")) is RuleListRefresh.Refused)
        assertTrue((refreshed(block("c.example")) as RuleListRefresh.Refused).why.contains("Mac"))
    }

    @Test
    fun aSiteIsNotAddedToMitmRules() {
        val list = RuleList("L", domains = listOf("l.example"))
        val p = policy.copy(domains = listOf(ONE_TEXT_HEAD, "@place mitm", "b.example"), lists = listOf("L"))
        assertTrue(endsInMitm(p.domains) && !endsInMitm(block("b.example")))
        assertNull(p.uses(RecordRule("github.com", "github.com"), listOf(list)))
    }

    @Test
    fun sitesAreNotSentForATest() {
        val lines = listOf(ONE_TEXT_HEAD, "a.example", "b.example", "c.example or", "d.example -> drop", "e.example", "@place mitm {", "f.example", "g.example", "h.example", "}")
        assertEquals(emptySet<Int>(), plainBetween(lines))
        val long = listOf(ONE_TEXT_HEAD) + List(5) { "s$it.example" } + lines.drop(6)
        assertEquals(setOf(2, 3, 4), plainBetween(long))
        val trial = RuleTrial(lines = List(long.size - 3) { RuleTrial.Line("$it") }).among(long.size, setOf(2, 3, 4))
        assertEquals(long.size, trial.lines.size)
        assertEquals(listOf("1", "other", "other", "other", "2"), trial.lines.subList(1, 6).map { it.state })
    }
}
