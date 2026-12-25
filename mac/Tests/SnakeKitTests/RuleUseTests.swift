import Foundation
import Testing

@testable import SnakeKit

/// "Add … to a policy" on the Activity page.
@Suite struct RuleUses {
    private let site = RecordRule(subject: "github.com", text: "github.com")
    private let app = RecordRule(subject: "News", text: "app:/Applications/News.app")
    private let address = RecordRule(subject: "203.0.113.9", text: "cidr:203.0.113.9/32")

    private func policy(_ id: Int, _ edit: (inout Policy) -> Void = { _ in }) -> Policy {
        var p = Policy(id: id, name: "P\(id)")
        p.enabled = true
        edit(&p)
        return p
    }

    private func config(_ policies: [Policy]) -> ClientConfig {
        var c = ClientConfig()
        c.policies = policies
        return c
    }

    @Test func onlyPoliciesThatTakeMore() {
        let c = config([
            policy(1) { $0.domains = ["example.org"] },
            policy(2) { $0.apps = ["/Applications/Mail.app"] },
            policy(3) { $0.apps = ["/Applications/Mail.app"]; $0.domains = ["example.org"] },
            policy(4) { $0.domains = ["!example.org", "drop:ads.example"] },
            policy(5) { $0.domains = ["example.org"]; $0.allTraffic = true },
            policy(6) { $0.domains = ["example.org"]; $0.enabled = false },
            policy(7) { $0.apps = ["[route=false]:/Applications/Mail.app"] },
            policy(8) { $0.excludeApps = ["/Applications/Mail.app"] },
        ])
        #expect(c.uses(of: site, taker: nil, profile: nil).map(\.policy.id) == [1])
        #expect(c.uses(of: address, taker: nil, profile: nil).map(\.policy.id) == [1])
        #expect(c.uses(of: app, taker: nil, profile: nil).map(\.policy.id) == [2])
    }

    @Test func theRuleIsAddedAndTheRestStays() throws {
        let c = config([policy(1) { $0.domains = ["example.org"]; $0.cidrs = ["198.51.100.0/24"] }])
        let use = try #require(c.uses(of: site, taker: nil, profile: nil).first)
        #expect(use.policy.domains == ["example.org", "github.com"])
        #expect(use.policy.cidrs == ["198.51.100.0/24"])
        #expect(!use.isNew)
        #expect(c.uses(of: address, taker: nil, profile: nil).first?.policy.cidrs == ["198.51.100.0/24", "203.0.113.9/32"])
    }

    @Test func notWhereItIsAlready() {
        let c = config([
            policy(1) { $0.domains = ["github.com"] },
            policy(2) { $0.domains = ["example.org", "!github.com"] },
        ])
        #expect(c.uses(of: site, taker: nil, profile: nil).isEmpty)
    }

    /// The first policy that matches decides.
    @Test func onlyBeforeTheOneThatTakesIt() {
        let c = config((1...3).map { policy($0) { $0.domains = ["example.org"] } })
        #expect(c.uses(of: site, taker: 2, profile: nil).map(\.policy.id) == [1])
        #expect(c.uses(of: site, taker: 1, profile: nil).isEmpty)
    }

    @Test func byTheProfileThatRuns() {
        var c = config((1...2).map { policy($0) { $0.domains = ["example.org"] } })
        c.profiles = [Profile(id: 9, name: "Work")]
        c.setProfiles([9], for: 2)
        #expect(c.uses(of: site, taker: nil, profile: 9).map(\.policy.id) == [2])
    }

    @Test func aNewPolicyIsAskedFirst() {
        var c = config((1...2).map { policy($0) })
        let use = c.newUse(of: app, taker: 2, profile: nil, intercepts: false)
        #expect(use.isNew && use.policy.name == "News" && use.policy.apps == ["/Applications/News.app"])
        c.add(use.policy, before: use.before)
        #expect(c.policies.map(\.id) == [1, 3, 2])
        c.add(policy(4), before: nil)
        #expect(c.policies.map(\.id) == [1, 3, 2, 4])
    }

    @Test func aNewPolicyStaysOutOfAFolder() {
        var c = config([policy(1), policy(2) { $0.folder = "Work" }, policy(3) { $0.folder = "Work" }])
        c.folders = [Folder(name: "Work")]
        c.add(policy(4), before: 3)
        c.groupFolders()
        #expect(c.policies.map(\.id) == [1, 4, 2, 3])
        c.add(policy(5) { $0.folder = "Work" }, before: 3)
        c.groupFolders()
        #expect(c.policies.map(\.id) == [1, 4, 2, 5, 3])
    }

    /// A rule added a moment ago decides, not the policy in the record.
    @Test func aPolicyThatHasItEndsTheList() {
        var c = config((1...3).map { policy($0) { $0.domains = ["example.org"] } })
        c.policies[1].domains.append("github.com")
        c.policies[1].cidrs = ["203.0.113.0/24"]
        #expect(c.uses(of: site, taker: 3, profile: nil).map(\.policy.id) == [1])
        let api = RecordRule(subject: "api.github.com", text: "api.github.com")
        #expect(c.uses(of: api, taker: 3, profile: nil).map(\.policy.id) == [1])
        #expect(c.uses(of: address, taker: 3, profile: nil).map(\.policy.id) == [1])
        #expect(c.newUse(of: site, taker: 3, profile: nil, intercepts: false).before == 2)
        c.policies[1].enabled = false
        #expect(c.uses(of: site, taker: 3, profile: nil).map(\.policy.id) == [1])
        #expect(c.newUse(of: site, taker: 3, profile: nil, intercepts: false).before == 3)
    }

    @Test func notWhereAnExceptionWins() {
        let api = RecordRule(subject: "api.github.com", text: "api.github.com")
        func offered(_ rule: RecordRule, _ exception: String) -> Bool {
            !config([policy(1) { $0.domains = ["example.org", exception] }]).uses(of: rule, taker: nil, profile: nil).isEmpty
        }
        #expect(!offered(api, "!github.com"))
        #expect(!offered(api, "!*.com"))
        #expect(offered(api, "!hub.com"))
        #expect(offered(api, "!203.0.113.9"))
        for e in ["!203.0.113.9", "!cidr:203.0.113.9/32", "!203.0.113.0/24", "!ip:203.0.113.9"] { #expect(!offered(address, e)) }
        #expect(offered(address, "!198.51.100.0/24"))
        #expect(offered(address, "!github.com"))
        // An exception for the other part of the same connection.
        let c = config([policy(1) { $0.domains = ["example.org", "!github.com"] }])
        #expect(c.uses(of: address, all: [site, address], taker: nil, profile: nil).isEmpty)
    }

    @Test func ranges() {
        #expect(PolicyRules.range("203.0.112.0/23", contains: "203.0.113.9/32"))
        #expect(!PolicyRules.range("203.0.112.0/24", contains: "203.0.113.9/32"))
        #expect(!PolicyRules.range("203.0.113.9/32", contains: "203.0.113.0/24"))
        #expect(PolicyRules.range("2001:db8::/33", contains: "2001:db8::1"))
        #expect(!PolicyRules.range("::/0", contains: "203.0.113.9"))
        #expect(PolicyRules.range("0.0.0.0/0", contains: "203.0.113.9"))
    }

    @Test func aNewPolicyInAFolderAround() {
        var c = config([policy(1) { $0.folder = "Work" }, policy(2) { $0.folder = "Inner" }, policy(3) { $0.folder = "Inner" }])
        c.folders = [Folder(name: "Work"), Folder(name: "Inner")]
        c.folders[1].parent = "Work"
        c.add(policy(4) { $0.folder = "Work" }, before: 3)
        c.groupFolders()
        #expect(c.policies.map(\.id) == [1, 4, 2, 3])
    }

    @Test func aListsExceptionsCount() throws {
        var c = config([policy(1) { $0.lists = ["L"] }])
        let list = #"{"name":"L","domains":["example.org","!github.com"]}"#
        c.ruleLists = [try JSONDecoder().decode(RuleList.self, from: Data(list.utf8))]
        #expect(c.uses(of: site, taker: nil, profile: nil).isEmpty)
        #expect(c.uses(of: address, taker: nil, profile: nil).map(\.policy.id) == [1])
    }
}
