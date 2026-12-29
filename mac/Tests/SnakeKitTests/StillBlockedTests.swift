import Testing
@testable import SnakeKit

/// Which options of another policy count for this one too (StillBlocked.swift).
/// The same cases in Kotlin and C#.
struct StillBlockedTests {
    /// "Wide" blocks QUIC and IPv6, between two policies of the other exit.
    private func config() -> ClientConfig {
        var c = ClientConfig()
        c.useExits = true
        c.routers = [RouterLink(key: "R", name: "Flat")]
        var strict = Exit(id: "e1", name: "Strict"), open = Exit(id: "e2", name: "Open")
        strict.tunnels = ["a"]
        open.tunnels = ["a"]
        var leak = Leak()
        (leak.blockQUIC, leak.ipv6) = (true, "block")
        strict.leak = leak
        c.exits = [strict, open]
        c.policies = [("Above", "e2"), ("Wide", "e1"), ("Below", "e2")].enumerated().map { i, x in
            var p = Policy(id: i + 1, name: x.0)
            (p.exit, p.domains) = (x.1, ["\(i).example"])
            return p
        }
        return c
    }

    private let some = "Still blocked for “Below” because of a policy higher in the list: “Wide”"
    private let all = "Still blocked because of a policy higher in the list: “Wide”"

    private func quic(_ c: ClientConfig, at key: String? = nil) -> String? { c.stillBlocked(.quic, for: .exit("e2"), at: key) }

    @Test func saysWhichPolicy() {
        var c = config()
        #expect(quic(c) == some && c.stillBlocked(.ipv6, for: .exit("e2"), at: nil) == some)
        #expect(c.stillBlocked(.dnsOverTLS, for: .exit("e2"), at: nil) == nil && c.stillBlocked(.dnsOverHTTPS, for: .exit("e2"), at: nil) == nil)
        // Its own exit's switch is the one shown.
        #expect(c.stillBlocked(.quic, for: .exit("e1"), at: nil) == nil)
        #expect(c.stillBlocked(.quic, for: .exit("new"), at: nil) == nil)
        #expect(c.stillBlocked(.quic, for: .policy(3), at: nil) == all && c.stillBlocked(.quic, for: .policy(1), at: nil) == nil)
        c.policies.removeFirst()
        #expect(quic(c) == all)
    }

    @Test func onlyWhereItCounts() {
        func with(_ edit: (inout ClientConfig) -> Void) -> String? {
            var c = config()
            edit(&c)
            return quic(c)
        }
        // For its own apps only.
        #expect(with { $0.policies[1].apps = ["name:Browser"] } == nil)
        #expect(with { ($0.policies[1].apps, $0.policies[1].domains) = (["[tag=b;route=false]:name:Browser"], ["app[tag=b]:b.example"]) } == nil)
        #expect(with { $0.policies[1].apps = ["[tag=b;route=false]:name:Browser"] } == some)
        #expect(with { $0.policies[1].domains = ["app:(name:Browser):b.example"] } == nil)
        // An app that it leaves out.
        #expect(with { ($0.policies[1].excludeApps, $0.policies[2].apps) = (["name:Browser"], ["name:Browser"]) } == nil)
        #expect(with { $0.policies[1].excludeApps = ["name:Browser"] } == some)
        #expect(with { ($0.policies[1].excludeApps, $0.policies[2].apps) = (["name:Browser"], ["[tag=b]:name:Browser"]) } == nil)
        // One above takes everything, or it does itself.
        #expect(with { $0.policies[0].allTraffic = true } == nil)
        #expect(with { ($0.policies[0].allTraffic, $0.policies[0].enabled) = (true, false) } == some)
        #expect(with { $0.policies[1].allTraffic = true } == some)
        // Off, or without a tunnel.
        #expect(with { $0.policies[1].enabled = false } == nil)
        #expect(with { $0.exits[0].kind = .direct } == nil)
        #expect(with { $0.exits[0].leak?.blockQUIC = nil } == nil)
        // By a rule list.
        #expect(with {
            var list = RuleList(name: "L")
            list.asns = [64496]
            $0.ruleLists = [list]
            ($0.policies[1].domains, $0.policies[1].lists) = (["app:(name:Browser):b.example"], ["L"])
        } == some)
    }

    @Test func goesByThePlaceAndProfile() {
        var c = config()
        c.exits[0].kind = .router
        c.exits[0].router = "R"
        // On the router's own network the router carries it.
        #expect(quic(c) == some && quic(c, at: "R") == nil && quic(c, at: "other") == some)
        c = config()
        var home = Profile(id: 1, name: "Home")
        (home.routers, home.policies) = (["R"], [1, 3])
        c.profiles = [home]
        #expect(quic(c) == some && quic(c, at: "R") == nil)
        c.profiles[0].policies = [1, 2, 3]
        c.profiles[0].exits = ["2": "e2", "3": "e1"]
        #expect(quic(c, at: "R") == nil)
    }
}
