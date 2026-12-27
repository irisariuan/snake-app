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

    /// As the helper writes the older settings by the exits.
    private func mirrored(_ config: ClientConfig) -> ClientConfig {
        var c = config
        (c.policies[0].tunnels, c.policies[0].killSwitch) = (["a"], true)
        c.policies[1].action = "block"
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

    /// Blocked for want of a way, it opens only when it has one.
    @Test func blockedStaysBlocked() {
        var c = config()
        c.routers[0].tunnel = nil
        c.exits[1].missing = [Missing(kind: Missing.choice)]
        var e = c.exits[1]
        e.name = "Other"
        c.saveExit(e)
        #expect(c.exits[1].missing?.count == 1 && c.exits[1].holds)
        #expect(c.detail(of: c.exits[1], here: "this Mac").hasSuffix("else blocked"))
        var gone = c
        gone.forgetRouter(key: "R")
        #expect(gone.exitID(of: gone.policies[0], in: 1) == Exit.blockID)
        c.routers[0].tunnel = "b"
        c.saveExit(e)
        #expect(c.exits[1].missing == nil)
        // One with a tunnel left keeps to that.
        c.exits[1].tunnels = ["a"]
        c.exits[1].missing = [Missing(kind: Missing.tunnel, id: "x", name: "X")]
        c.forgetRouter(key: "R")
        #expect(c.exits[1].kind == .tunnels && c.exits[1].holds && !c.exits[1].killSwitch)
    }

    @Test func anEditorKeepsWhatWasMadeMeanwhile() {
        var c = config()
        var old = c.policies[0]
        old.exit = nil
        var before = c
        before.profiles = [c.profiles[1]]
        before.policies[0] = old
        let way = PolicyExits(old, in: before)
        old.name = "New name"
        c.save(old, way)
        #expect(c.policies[0].name == "New name" && c.policies[0].exit == "e1")
        #expect(c.profiles[0].policies == [1, 2] && c.profiles[0].exits == ["1": "e2"])
        // Chosen in the editor, it counts; the new profile stays.
        old.exit = Exit.blockID
        c.save(old, way)
        #expect(c.policies[0].exit == Exit.blockID && c.profiles[0].exits == ["1": "e2"])
        // In a profile that came meanwhile it goes on as it went, or as
        // the person said there.
        c = config()
        c.profiles[1].policies = [1]
        let own = PolicyExits(c.policies[0], in: { var o = c; o.profiles = [c.profiles[0]]; return o }())
        var p = c.policies[0], chosen = own
        p.exit = Exit.directID
        var d = c
        d.save(p, own)
        #expect(d.exitID(of: d.policies[0], in: 2) == "e1")
        p = c.policies[0]
        chosen.set(Exit.blockID, &p, in: 2)
        c.save(p, chosen)
        #expect(c.exitID(of: c.policies[0], in: 2) == Exit.blockID)
    }

    /// iCloud changed the older settings: the exits made of the old ones go.
    @Test func dropsExitsThatICloudChanged() throws {
        var c = config()
        c = mirrored(c)
        c.policies[0].enabled = true
        var hand = Profile(id: 3, name: "By hand")
        hand.policies = [1]
        c.profiles.append(hand)
        c.defaultProfile = 2
        c.fillUIDs()
        var cloud = try SyncRound(c, state: SyncState(), cloud: nil, byExits: false).doc
        let same = try SyncRound(c, state: SyncState(), cloud: cloud).config
        #expect(same.policies.map(\.exit) == ["e1", Exit.blockID] && same.profiles[0].exits == ["1": "e2"])
        let state = try SyncRound(c, state: SyncState(), cloud: nil, byExits: false).done
        let k = try #require(cloud.policies.firstIndex { $0.text("name") == "P" })
        cloud.policies[k]["kill_switch"] = .bool(false)
        let new = try SyncRound(c, state: state, cloud: cloud).config
        #expect(new.policies.map(\.exit) == [nil, Exit.blockID] && new.policies[0].killSwitch == false)
        #expect(new.profiles[0].exits == nil && new.profiles[2].exits == ["1": "e1"])
        // It is saved when the helper has it, whatever exits it made.
        var sent = new
        sent.olderWords = true
        var has = sent
        has.policies[0].exit = "e3"
        has.exits.append(Exit(id: "e3", name: "A"))
        has.exits[2].tunnels = ["a"]
        has.profiles[2].exits = nil
        #expect(has.holds(sent))
        has.policies[0].killSwitch = true
        #expect(!has.holds(sent))
        #expect(!c.holds(sent))
    }

    /// Forgetting a router is about this device: what the helper then writes
    /// by the exits is no word about the policies elsewhere.
    @Test func forgettingARouterStaysHere() throws {
        for own in [[], ["a"]] {
            var c = config()
            c.profiles = []
            c.policies = [c.policies[0]]
            c.policies[0].exit = "e2"
            (c.exits[1].killSwitch, c.exits[1].tunnels, c.exits[1].routerPolicy) = (true, own, nil)
            func written(_ c: ClientConfig) -> ClientConfig {
                var c = c
                let p = c.effective(c.policies[0], in: nil)
                c.policies[0] = c.policies[0].withOlder(of: p)
                if p.leak == nil || p.leak == Leak() { c.policies[0].leak = Leak(); c.policies[0].leak?.blockDoT = false }
                return c
            }
            c = written(c)
            c.fillUIDs()
            let first = try SyncRound(c, state: SyncState(), cloud: nil, byExits: false)
            var gone = first.config
            gone.forgetRouter(key: "R")
            gone = written(gone)
            let second = try SyncRound(gone, state: first.done, cloud: first.doc)
            #expect(second.doc.policies == first.doc.policies)
            // Another way chosen since is one.
            gone.policies[0].exit = Exit.directID
            let third = try SyncRound(written(gone), state: first.done, cloud: first.doc)
            #expect(third.doc.policies[0].text("action") == "direct")
        }
    }

    /// The helper writes at_routers and tunnels by the exits of all places:
    /// what a router saved or forgotten here changes in them is no word.
    @Test func onlyWhatExitsDoIsAWord() throws {
        func helper(_ c: ClientConfig) -> ClientConfig {
            var c = c
            let p = c.policies[0], home = c.profiles[0], there = home.routers.contains("R") ? c.effective(p, in: 1) : nil
            c.policies[0] = p.withOlder(of: c.effective(p, in: 2))
            c.policies[0].leak = Leak()
            c.policies[0].leak?.blockDoT = false
            c.policies[0].killSwitch = there?.killSwitch == true || c.policies[0].killSwitch == true
            c.policies[0].atRouters = Dictionary(uniqueKeysWithValues: c.routers.map { r in
                (r.key, home.routers.contains(r.key) ? Place(action: .routerDecides) : Place(action: .tunnel))
            })
            if c.routers.isEmpty { c.policies[0].atRouters = nil }
            if c.policies[0].tunnels.isEmpty { c.policies[0].tunnels = there?.tunnels ?? [] }
            return c
        }
        var c = config()
        c.policies = [c.policies[0]]
        c.policies[0].exit = Exit.directID
        c.exits[1].tunnels = ["a"]
        c.exits[1].routerPolicy = nil
        (c.profiles[0].routers, c.profiles[1].policies, c.defaultProfile) = (["R"], [1], 2)
        c.fillUIDs()
        c = helper(c)
        #expect(c.policies[0].tunnels == ["a"])
        let first = try SyncRound(c, state: SyncState(), cloud: nil, byExits: false)
        // Saved here: its place is written, and the others get no word of it.
        var more = c
        more.routers.append(RouterLink(key: "N", name: "New"))
        #expect(try SyncRound(helper(more), state: first.done, cloud: first.doc).doc.policies == first.doc.policies)
        // Forgotten: the home exit is its tunnel now, and no older setting says so.
        var gone = c
        gone.forgetRouter(key: "R")
        gone = helper(gone)
        #expect(gone.policies[0].tunnels.isEmpty && gone.exits[1].kind == .tunnels)
        let second = try SyncRound(gone, state: first.done, cloud: first.doc)
        // Only that this device has no tunnel of its own there any more.
        let said = first.doc.policies.map { $0.without([OwnTunnels.field]) }
        #expect(second.doc.policies == said)
        // Nor what the helper makes of the settings that come back.
        var state = second.done
        let has = helper(second.config)
        state.took(has)
        #expect(try SyncRound(has, state: state, cloud: second.doc).doc.policies == said)
        // A kill switch of the exit is one, with the rest as it was.
        c.exits[1].killSwitch = false
        c = helper(c)
        let open = try SyncRound(c, state: SyncState(), cloud: nil, byExits: false)
        c.exits[1].killSwitch = true
        c.exits[1].country = "JP"
        c.policies[0].country = "JP"
        c.forgetRouter(key: "R")
        c = helper(c)
        c.policies[0].country = "JP"
        let word = try SyncRound(c, state: open.done, cloud: open.doc).doc.policies[0]
        #expect(word.text("expected_country") == "JP" && word["at_routers"] == open.doc.policies[0]["at_routers"] && word["tunnels"] == open.doc.policies[0]["tunnels"])
    }

    /// A change that did not reach iCloud is still one in the next round.
    @Test func aFailedWriteLosesNothing() throws {
        var c = config()
        (c.profiles, c.defaultProfile) = ([], nil)
        c = mirrored(c)
        c.fillUIDs()
        let first = try SyncRound(c, state: SyncState(), cloud: nil, byExits: false)
        for to in [Exit.blockID, "e2"] {
            var d = c
            d.policies[0].exit = to
            (d.policies[0].action, d.policies[0].tunnels) = to == "e2" ? ("via", []) : ("block", [])
            d.policies[0].via = to == "e2" ? "R" : nil
            let round = try SyncRound(d, state: first.done, cloud: first.doc)
            #expect(round.uploads && round.waiting == [c.policies[0].uid!])
            var state = round.pulled
            state.took(round.config, waiting: round.waiting)
            let again = try SyncRound(round.config, state: state, cloud: first.doc)
            #expect(again.config.policies[0].exit == to && again.doc.policies == round.doc.policies)
        }
    }

    /// Where a policy goes is asked by place: a profile that is made or removed
    /// says something only where it runs.
    @Test func newSinceGoesByPlace() {
        var c = config()
        (c.profiles, c.defaultProfile) = ([], nil)
        c.fillUIDs()
        let uid = c.policies[0].uid!
        var d = c
        d.addProfile(name: "Home")
        #expect(d.newSince(c, uid: uid) == [])
        d.routers = [RouterLink(key: "R", name: "Flat")]
        (d.profiles[0].routers, d.profiles[0].exits) = (["R"], ["1": Exit.blockID])
        #expect(d.newSince(c, uid: uid) == nil && c.newSince(d, uid: uid) == nil)
    }

    /// A profile that comes before its exits are made keeps its own.
    @Test func anEditorWaitsForTheExits() {
        var c = config()
        var p = c.policies[0]
        var way = PolicyExits(p, in: c)
        let first = way
        c.profiles.append(Profile(id: 9, name: "New"))
        c.profiles[c.profiles.count - 1].policies = [1]
        let made = c.policies[0].exit
        c.policies[0].exit = nil
        way.meet(c, &p)
        #expect(way.isOn(p, in: 9))
        // "Goes To" for all counts there, too.
        var (all, q) = (way, p)
        all.setAll(Exit.directID, &q)
        c.policies[0].exit = made
        c.profiles[c.profiles.count - 1].exits = ["1": Exit.blockID]
        way.meet(c, &p)
        #expect(way.exit(p, in: 9) == Exit.blockID && way != first)
        all.meet(c, &q)
        #expect(all.exit(q, in: 9) == Exit.directID)
    }

    /// An open editor goes on with what came since.
    @Test func anEditorMeetsWhatCame() {
        let c = config()
        var before = c, p = c.policies[0]
        p.exit = nil
        before.policies[0].exit = nil
        before.profiles = [before.profiles[1]]
        var way = PolicyExits(p, in: before)
        way.meet(c, &p)
        #expect(p.exit == "e1" && way == PolicyExits(c.policies[0], in: c))
        way.set(Exit.blockID, &p, in: 1)
        way.meet(c, &p)
        var d = c
        d.save(p, way)
        #expect(d.policies[0].exit == "e1" && d.exitID(of: d.policies[0], in: 1) == Exit.blockID)
        // Off there counts too.
        way.setOn(false, &p, in: 1)
        d.save(p, way)
        #expect(!d.profiles[0].policies.contains(1))
        // Without a change nothing is left over.
        d = c
        d.profiles[1].policies = [1]
        d.save(c.policies[0], PolicyExits(c.policies[0], in: before))
        #expect(d.profiles[1].exits == nil)
    }

    @Test func aKillSwitchFromElsewhereCountsWhileBlocked() throws {
        var c = config()
        c.exits[0].killSwitch = false
        c.exits[0].missing = [Missing(kind: Missing.tunnel, id: "x", name: "X")]
        c = mirrored(c)
        c.policies[0].missing = c.exits[0].missing
        c.fillUIDs()
        var new = c
        new.dropExits(changedSince: c)
        #expect(new.policies[0].exit == nil)
        new = c
        new.policies[0].killSwitch = false
        new.dropExits(changedSince: c)
        #expect(new.policies[0].exit == "e1" && new.policies[0].killSwitch == true)
    }

    @Test func blockWithoutTheRouterIsAKillSwitch() {
        var c = config()
        c.exits[1].fallback = "block"
        c.saveExit(c.exits[1])
        #expect(c.exits[1].killSwitch)
        // Not of a router any more.
        var e = c.exits[1]
        (e.kind, e.tunnels, e.missing) = (.tunnels, ["a"], [Missing(kind: Missing.router, id: "Q", name: "Q")])
        c.saveExit(e)
        #expect(c.exits[1].missing == nil && c.exits[1].router == nil)
    }

    @Test func aProfileKeepsWhatWasMadeMeanwhile() {
        var c = config()
        var old = c.profiles[0]
        (old.exits, old.routers, old.name) = (nil, ["R", "S"], "New")
        c.profiles[1].routers = ["S"]
        let p = c.withMade(old, since: old)
        #expect(p.exits == ["1": "e2"] && p.routers == ["R"] && p.name == "New")
        // One linked in the editor moves here.
        var one = old
        one.routers = ["R"]
        #expect(c.withMade(old, since: one).routers == ["R", "S"])
        // An exit chosen meanwhile stays.
        one = old
        one.exits = ["1": Exit.blockID]
        #expect(c.withMade(one, since: old).exits?["1"] == Exit.blockID)
        one = c.withMade(old, since: old)
        one.exits = nil
        #expect(c.withMade(one, since: c.profiles[0]).exits?.isEmpty != false)
        c.useExits = nil
        #expect(c.withMade(old, since: old) == old)
    }

    /// A tunnel this device lacks blocks here, and nowhere else.
    @Test func blockingHereIsNotSynced() {
        var c = config()
        c.exits[0].killSwitch = false
        c.exits[0].missing = [Missing(kind: Missing.tunnel, id: "x", name: "X")]
        (c.policies[0].killSwitch, c.policies[0].missing) = (true, c.exits[0].missing)
        c.fillUIDs()
        #expect(SyncLocal(c).policies[0]["kill_switch"] == .bool(false))
        c.exits[0].killSwitch = true
        #expect(SyncLocal(c).policies[0]["kill_switch"] == .bool(true))
    }

    @Test func makingExitsIsOneSave() {
        var sent = config()
        sent.exits = []
        sent.profiles[0].exits = nil
        for i in sent.policies.indices { sent.policies[i].exit = nil }
        var has = config()
        has.profiles.append(Profile(id: 3, name: "Router"))
        has.defaultProfile = 3
        #expect(has.holds(sent))
        has.policies[0].name = "Else"
        #expect(!has.holds(sent))
    }

    @Test func newPolicies() {
        var c = config()
        #expect(c.newPolicy().exit == "e1")
        // One that lets traffic out without its tunnel is not the usual one.
        c.exits[0].killSwitch = false
        #expect(c.newPolicy().exit == "tunnel:b")
        c.exits = []
        #expect(c.newPolicy().exit == "tunnel:a")
        c.tunnels = []
        #expect(c.newPolicy().exit == "router:R")
        c.routers = []
        #expect(c.newPolicy().exit == nil)
    }

    /// In the words from before exits, iCloud has the older settings; which exits do that is each device's.
    @Test func staysOutOfICloud() throws {
        var c = mirrored(config())
        c.fillUIDs()
        let local = SyncLocal(c)
        #expect(local.policies[0]["exit"] == nil && local.profiles[0]["exits"] == nil)
        let round = try SyncRound(c, state: SyncState(), cloud: nil, byExits: false)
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
