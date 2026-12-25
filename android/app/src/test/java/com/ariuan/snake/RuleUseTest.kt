package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** "Add … to a policy" on the Activity tab; the same cases in every app. */
class RuleUseTest {
    private val site = "github.com" to "github.com"
    private val api = "api.github.com" to "api.github.com"
    private val app = "News" to "app:id:org.example.news"
    private val address = "203.0.113.9" to "cidr:203.0.113.9/32"

    private fun policy(id: Int, domains: List<String> = emptyList(), apps: List<String> = emptyList()) =
        Policy(id = id, name = "P$id", enabled = true, domains = domains, apps = apps)

    private fun of(vararg p: Policy) = Config(policies = p.toList())

    private fun Config.offered(rule: RecordRule, taker: Int? = null, profile: Int? = null, all: List<RecordRule> = emptyList()) =
        usesOf(rule, all, taker, profile).map { it.policy.id }

    @Test
    fun onlyPoliciesThatTakeMore() {
        val c = of(
            policy(1, listOf("example.org")),
            policy(2, apps = listOf("id:org.example.mail")),
            policy(3, listOf("example.org"), listOf("id:org.example.mail")),
            policy(4, listOf("!example.org", "drop:ads.example")),
            policy(5, listOf("example.org")).copy(allTraffic = true),
            policy(6, listOf("example.org")).copy(enabled = false),
            policy(7, apps = listOf("[route=false]:id:org.example.mail")),
            policy(8).copy(excludeApps = listOf("id:org.example.mail")),
        )
        assertEquals(listOf(1), c.offered(site))
        assertEquals(listOf(1), c.offered(address))
        assertEquals(listOf(2), c.offered(app))
        assertEquals(listOf("example.org", "github.com"), c.usesOf(site, emptyList(), null, null).single().policy.domains)
        assertEquals(listOf("203.0.113.9/32"), c.usesOf(address, emptyList(), null, null).single().policy.cidrs)
        assertEquals(listOf("id:org.example.mail", "id:org.example.news"), c.usesOf(app, emptyList(), null, null).single().policy.apps)
    }

    @Test
    fun onlyBeforeTheOneThatTakesIt() {
        val c = of(policy(1, listOf("example.org")), policy(2, listOf("example.org")), policy(3, listOf("example.org")))
        assertEquals(listOf(1), c.offered(site, taker = 2))
        assertEquals(emptyList<Int>(), c.offered(site, taker = 1))
        // A rule added a moment ago decides, not the policy in the record.
        val added = c.copy(policies = c.policies.map { if (it.id == 2) it.copy(domains = it.domains + "github.com") else it })
        assertEquals(listOf(1), added.offered(api, taker = 3))
        assertEquals(2, added.newUseOf(site, emptyList(), 3, null, false).before)
    }

    @Test
    fun byTheProfileThatRuns() {
        val c = of(policy(1, listOf("example.org")), policy(2, listOf("example.org")))
            .copy(profiles = listOf(Profile(id = 9, name = "Work", policies = listOf(2))))
        assertEquals(listOf(2), c.offered(site, profile = 9))
    }

    @Test
    fun notWhereAnExceptionWins() {
        fun with(rule: RecordRule, exception: String) = of(policy(1, listOf("example.org", exception))).offered(rule).isNotEmpty()
        assertFalse(with(api, "!github.com"))
        assertFalse(with(api, "!*.com"))
        assertTrue(with(api, "!hub.com"))
        for (e in listOf("!203.0.113.9", "!cidr:203.0.113.9/32", "!203.0.113.0/24", "!ip:203.0.113.9")) assertFalse(with(address, e))
        assertTrue(with(address, "!198.51.100.0/24"))
        // For the other part of the same connection, and in a rule list.
        assertEquals(emptyList<Int>(), of(policy(1, listOf("example.org", "!github.com"))).offered(address, all = listOf(site, address)))
        val listed = of(policy(1).copy(lists = listOf("L"))).copy(ruleLists = listOf(RuleList("L", domains = listOf("example.org", "!github.com"))))
        assertEquals(emptyList<Int>(), listed.offered(site))
        assertEquals(listOf(1), listed.offered(address))
    }

    @Test
    fun aNewPolicyIsAskedFirst() {
        val c = of(policy(1), policy(2))
        val use = c.newUseOf(app, emptyList(), 2, null, false)
        assertTrue(use.isNew)
        assertEquals("News", use.policy.name)
        assertEquals(listOf("id:org.example.news"), use.policy.apps)
        assertEquals(listOf(1, 3, 2), c.adding(use.policy, use.before).map { it.id })
        assertEquals(listOf(1, 2, 3), c.adding(use.policy, null).map { it.id })
        assertEquals(listOf("203.0.113.9/32"), c.newUseOf(address, emptyList(), 2, null, false).policy.cidrs)
    }

    @Test
    fun aNewPolicyAndFolders() {
        val c = of(policy(1), policy(2).copy(folder = "Inner"), policy(3).copy(folder = "Inner"))
            .copy(folders = listOf(Folder("Work"), Folder("Inner", parent = "Work")))
        assertEquals(listOf(1, 4, 2, 3), c.adding(policy(4), 3).map { it.id })
        assertEquals(listOf(1, 4, 2, 3), c.adding(policy(4).copy(folder = "Work"), 3).map { it.id })
        assertEquals(listOf(1, 2, 4, 3), c.adding(policy(4).copy(folder = "Inner"), 3).map { it.id })
    }

    @Test
    fun ranges() {
        assertTrue(rangeHolds("203.0.112.0/23", "203.0.113.9/32"))
        assertFalse(rangeHolds("203.0.112.0/24", "203.0.113.9/32"))
        assertFalse(rangeHolds("203.0.113.9/32", "203.0.113.0/24"))
        assertTrue(rangeHolds("2001:db8::/33", "2001:db8::1"))
        assertFalse(rangeHolds("::/0", "203.0.113.9"))
        assertTrue(rangeHolds("0.0.0.0/0", "203.0.113.9"))
    }

    @Test
    fun notForLookupsAndWhatIsRefusedForAllApps() {
        fun record(more: String) = Record.parseList("""[{"dst":"203.0.113.9:443","network":"tcp",$more}]""").single()
        assertTrue(record(""""verdict":{"matched":true,"policy":2}""").canChangePolicies)
        assertTrue(record(""""verdict":{"matched":false}""").canChangePolicies)
        assertFalse(record(""""verdict":{"matched":true}""").canChangePolicies)
        assertFalse(record(""""verdict":{"matched":true,"policy":2},"lookup":true""").canChangePolicies)
    }
}
