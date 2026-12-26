import Foundation
import Testing
@testable import SnakeKit

/// Policies' exits (Exits.swift). What an exit has a policy do is the same in
/// snake-core (shared/config/exit.go), Kotlin and C#.
struct ExitsTests {
    private func config() -> ClientConfig {
        var c = ClientConfig()
        c.useExits = true
        c.tunnels = ["a", "b"].map { Tunnel(id: $0, name: $0.uppercased(), type: TunnelType.wireGuard, conf: "") }
        c.routers = [RouterLink(key: "R", name: "Flat")]
        c.routers[0].tunnel = "b"
        var one = Exit(id: "e1", name: "One")
        (one.tunnels, one.killSwitch) = (["a"], true)
        var flat = Exit(id: "e2", name: "Flat", kind: .router)
        (flat.router, flat.routerPolicy) = ("R", "Apps")
        c.exits = [one, flat]
        c.policies = [Policy(id: 1, name: "P"), Policy(id: 2, name: "Q")]
        c.policies[0].exit = "e1"
        c.policies[1].exit = Exit.blockID
        var home = Profile(id: 1, name: "Home")
        (home.routers, home.policies, home.exits) = (["R"], [1, 2], ["1": "e2"])
        c.profiles = [home, Profile(id: 2, name: "Away")]
        return c
    }

    @Test func readsAndWrites() throws {
        let c = config()
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(c.asSent)) as! [String: Any]
        #expect(sent["exits_known"] as? Bool == true && sent["use_exits"] as? Bool == true)
        #expect(((sent["profiles"] as! [[String: Any]])[0]["exits"] as? [String: String]) == ["1": "e2"])
        let exits = sent["exits"] as! [[String: Any]]
        #expect(exits[0]["kill_switch"] as? Bool == true && exits[1]["kind"] as? String == "router" && exits[1]["router_policy"] as? String == "Apps")
        var older = c
        older.olderWords = true
        #expect(older.asSent.exitsKnown == nil && older.same(as: c))
        #expect(ClientConfig().asSent.exitsKnown == nil)
        // The helper's own spelling, and one with a setting not known here.
        #expect(try !ClientConfig.answer(Data(#"{"version":1,"mode":"isolated","use_exits":true,"exits":[{"id":"e1","name":"One","leak":{"block_dot":true}}]}"#.utf8)).newer)
        #expect(try ClientConfig.answer(Data(#"{"version":1,"mode":"isolated","exits":[{"id":"e1","name":"One","new":1}]}"#.utf8)).newer)
    }

    @Test func goesByTheProfilesExit() {
        let c = config()
        let p = c.policies[0]
        #expect(c.exitID(of: p, in: nil) == "e1" && c.exitID(of: p, in: 1) == "e2" && c.exitID(of: p, in: 2) == "e1")
        let away = c.effective(p, in: 2)
        #expect(away.tunnels == ["a"] && away.killSwitch == true && c.place(of: away, at: "R").kind == .tunnel)
        let home = c.effective(p, in: 1)
        #expect(home.awayAction == .via && c.place(of: home, at: "R") == Place(action: .routerPolicy, routerPolicy: "Apps"))
        #expect(c.place(of: home, at: "other").kind == .via)
        #expect(c.ways(p).count == 2)
        #expect(c.policies(using: "b") == ["P"] && c.policies(using: "a") == ["P"])
        var followed = p
        followed.from = Origin(router: "R")
        #expect(c.exitID(of: followed, in: 1) == nil)
    }

    @Test func choosesATunnelOrRouterAlone() {
        var c = config()
        c.setExit(Exit.only(tunnel: "a"), policy: 2, in: nil)
        c.setExit(Exit.only(tunnel: "b"), policy: 1, in: 2)
        c.setExit(Exit.only(router: "R"), policy: 2, in: 1)
        #expect(c.exit(c.policies[1].exit)?.tunnels == ["a"])
        c.settleExits()
        #expect(c.policies[1].exit == "e1")
        #expect(c.exits.count == 4 && c.exits.last?.killSwitch == true)
        #expect(c.exit(c.exitID(of: c.policies[0], in: 2))?.tunnels == ["b"])
        // "Flat" leads to one of the router's policies, so this is another.
        #expect(c.exit(c.exitID(of: c.policies[1], in: 1))?.name == "Flat 2")
        let once = c
        c.settleExits()
        #expect(c == once)
    }

    @Test func profilesSayOnlyWhatIsOther() {
        var c = config()
        c.setExit("e1", policy: 1, in: 1)
        #expect(c.profiles[0].exits == nil)
        c.setExits("e1", in: [1: "e2", 2: "e1"], policy: 2)
        #expect(c.policies[1].exit == "e1" && c.profiles[0].exits == ["2": "e2"] && c.profiles[1].exits == nil)
        c.removeExit(id: "e2", for: "e1")
        #expect(c.profiles[0].exits?.isEmpty != false && c.exits.map(\.id) == ["e1"])
        c = config()
        c.removePolicy(id: 1)
        #expect(c.profiles[0].exits == nil && c.profiles[0].policies == [2])
    }

    @Test func deletesATunnel() {
        var c = config()
        #expect(c.exits(keeping: "a").map(\.id) == ["e1"] && c.exits(keeping: "b").map(\.id) == ["e2"])
        #expect(c.policies(keeping: "a").names.isEmpty)
        var spare = Exit(id: "e3", name: "Spare")
        spare.tunnels = ["b"]
        c.exits.append(spare)
        #expect(c.exits(keeping: "b").map(\.id) == ["e2"])
        // Gone on another device: blocked here, never out directly.
        c.removeTunnel(id: "b", leaving: Missing(kind: Missing.tunnel, id: "x", name: "B"))
        #expect(c.exits.map(\.id) == ["e1", "e2"] && c.exits[1].missing == [Missing(kind: Missing.choice)])
        c.removeTunnel(id: "a", leaving: Missing(kind: Missing.tunnel, id: "y", name: "A"))
        #expect(c.exits[0].tunnels.isEmpty && c.exits[0].missing?.first?.name == "A")
        #expect(c.effective(c.policies[0], in: nil).killSwitch == true)
    }

    @Test func forgetsARouter() {
        var c = config()
        c.forgetRouter(key: "R")
        #expect(c.exits.map(\.id) == ["e1"] && c.exitID(of: c.policies[0], in: 1) == Exit.directID)
        c = config()
        c.exits[1].fallback = "block"
        c.forgetRouter(key: "R")
        #expect(c.exitID(of: c.policies[0], in: 1) == Exit.blockID)
        c = config()
        c.exits[1].tunnels = ["a"]
        c.forgetRouter(key: "R")
        #expect(c.exits[1].kind == .tunnels && c.exits[1].router == nil && c.exitID(of: c.policies[0], in: 1) == "e2")
    }

    @Test func savedByTheHelperInItsWay() {
        let sent = config()
        var has = sent
        // It writes the older settings by the exits.
        has.policies[0].tunnels = ["a"]
        has.policies[1].action = "block"
        #expect(has.holds(sent))
        has.exits[0].killSwitch = false
        #expect(!has.holds(sent))
    }

    @Test func newPolicies() {
        var c = config()
        #expect(c.newPolicy().exit == "e1")
        c.exits = []
        #expect(c.newPolicy().exit == "tunnel:a")
        c.tunnels = []
        #expect(c.newPolicy().exit == "router:R")
        c.routers = []
        #expect(c.newPolicy().exit == nil)
    }

    /// iCloud has the older settings; which exits do that is each device's.
    @Test func staysOutOfICloud() throws {
        var c = config()
        c.fillUIDs()
        let local = SyncLocal(c)
        #expect(local.policies[0]["exit"] == nil && local.profiles[0]["exits"] == nil)
        let round = try SyncRound(c, state: SyncState(), cloud: nil)
        #expect(round.config.policies.map(\.exit) == ["e1", Exit.blockID] && round.config.profiles[0].exits == ["1": "e2"])
    }
}

@Test func exitsInTheEditor() {
    var c = ClientConfig()
    var p = Policy(id: 1, name: "a")
    (p.exit, p.enabled) = ("e1", true)
    var home = Profile(id: 1, name: "Home"), away = Profile(id: 2, name: "Away")
    (home.policies, home.exits) = ([1], ["1": "e2"])
    away.policies = [1]
    (c.policies, c.profiles) = ([p], [home, away])
    var way = PolicyExits(p, in: c)
    #expect(way.single(p) == nil && way.exit(p, in: 1) == "e2" && way.exit(p, in: 2) == "e1")
    // Its own exit is only for while no profile runs: the others stay.
    way.set("e3", &p, in: nil)
    #expect(p.exit == "e3" && way.exit(p, in: 1) == "e2" && way.exit(p, in: 2) == "e1")
    way.setOn(false, &p, in: 1)
    c.policies = [p]
    c.apply(way, to: 1)
    #expect(c.profiles[0].policies == [] && c.profiles[1].exits == ["1": "e1"])
    way.setAll("e2", &p)
    #expect(way.single(p) == "e2" && !way.isOn(p, in: 1))
    c.policies = [p]
    c.apply(way, to: 1)
    #expect(c.profiles.allSatisfy { $0.exits == nil })
    // The first choice of a new one is its own exit too.
    var new = Policy(id: 2, name: "b")
    var its = PolicyExits(new, in: c, profiles: [1])
    its.set("e1", &new, in: 1)
    #expect(new.exit == "e1" && its.other.isEmpty)
}
