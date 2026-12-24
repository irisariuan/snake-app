import Foundation
import Testing
@testable import SnakeKit

private extension DemoHelper {
    /// The router's owner had time to decide.
    func askedLongAgo(_ router: String) { sampleFollows[router]?.asked = .distantPast }
}

struct FollowTests {
    private let key = DemoHelper.routerKey

    /// The sample router's policies, followed.
    private func followed() async throws -> DemoHelper {
        let demo = DemoHelper()
        let asked = try await demo.follow(router: key, name: "Mac")
        #expect(asked.following(key)?.isWaiting == true)
        #expect(asked.following(key)?.profile == nil)
        await demo.askedLongAgo(key)
        #expect(try await demo.status().following(key)?.state == "ok")
        return demo
    }

    @Test func theHelpersAnswersAreRead() throws {
        let status = try GoTime.decoder().decode(FollowStatus.self, from: Data(#"""
            {"router":"k","profile":3,"state":"ok","problem":"p","may_edit":true,"checked":"2026-12-23T18:04:05.123456789+08:00","changed":"2026-12-22T10:00:00Z"}
            """#.utf8))
        #expect(status.profile == 3 && status.mayEdit == true && status.problem == "p")
        #expect(status.checked != nil && status.changed != nil)
        let asked = try GoTime.decoder().decode(FollowStatus.self, from: Data(#"{"router":"k","state":"waiting"}"#.utf8))
        #expect(asked.isWaiting && asked.profile == nil && asked.mayEdit == nil && asked.checked == nil)
        let info = try JSONDecoder().decode(FollowInfo.self, from: Data(#"""
            {"name":"Mac","code":"AB","follows":[{"router":"k","state":"ok","others":2,
             "tunnels":[{"id":"wgc1","name":"Tokyo","choice":"","now":"/via"}],"policies":[{"id":4,"notes":["n"]}]},
             {"router":"l","state":"waiting","tunnels":null,"policies":null}]}
            """#.utf8))
        #expect(info.follows[0].tunnels[0].now == FollowDetail.Tunnel.via && info.follows[0].policies[0].notes == ["n"])
        #expect(info.follows[1].tunnels.isEmpty && info.follows[1].others == nil)
        #expect(try JSONDecoder().decode(FollowInfo.self, from: Data(#"{"name":"Mac","follows":null}"#.utf8)).code == nil)
    }

    /// What the helper marks as the router's is known, and kept in a save.
    @Test func theMarksAreKept() throws {
        let c = try ClientConfig.answer(Data(#"""
            {"version":1,"mode":"isolated","tunnels":null,"revision":"a-1",
             "policies":[{"id":1,"name":"P","enabled":true,"apps":null,"all_traffic_rules":true,"from":{"router":"k","id":7}}],
             "profiles":[{"id":2,"name":"Home","policies":[1],"from":{"router":"k"}}],
             "folders":[{"name":"Flat","off":true,"from":{"router":"k"}}],
             "rule_lists":[{"name":"L","from":{"router":"k","name":"Video"}}]}
            """#.utf8))
        #expect(!c.newer)
        #expect(c.policies[0].from == Origin(router: "k", id: 7) && c.policies[0].allTrafficRules == true)
        #expect(c.profiles[0].from == Origin(router: "k") && c.ruleLists[0].from?.name == "Video")
        let again = try ClientConfig.answer(JSONEncoder().encode(c))
        #expect(c.folders[0].from == Origin(router: "k") && again.folders == c.folders)
        #expect(again.policies == c.policies && again.profiles == c.profiles && again.ruleLists == c.ruleLists)
    }

    @Test func theRoutersPoliciesBecomeAProfile() async throws {
        let demo = try await followed()
        let c = try await demo.config()
        let profile = try #require(c.profiles.first { $0.from?.router == key })
        #expect(Set(profile.policies).isSuperset(of: c.policies(from: key).map(\.id)))
        #expect(!c.policies(from: key).isEmpty)
        // Nothing of the router's may go out directly when its tunnel is not here.
        #expect(c.policies(from: key).allSatisfy { $0.killSwitch == true })
        let info = try await demo.following()
        #expect(info.follows.count == 1 && info.follows[0].tunnels.count == 2)
    }

    @Test func theTunnelsAreChosen() async throws {
        let demo = try await followed()
        _ = try await demo.setFollowTunnels(router: key, ["wgc1": FollowDetail.Tunnel.block])
        let t = try #require(try await demo.following().follows[0].tunnels.first { $0.id == "wgc1" })
        #expect(t.label == "Tokyo (WireGuard)")
        #expect(t.choice == FollowDetail.Tunnel.block && t.now == FollowDetail.Tunnel.block)
    }

    /// A change goes to the router, unless it was changed there meanwhile.
    @Test func aPolicyIsChangedOnTheRouter() async throws {
        let demo = try await followed()
        let base = try #require(try await demo.config().policies(from: key).first)
        #expect(try await demo.status().mayEdit(base))
        var new = base
        new.domains.append("more.example")
        _ = try await demo.editFollowed(base: base, policy: new)
        #expect(try await demo.config().policies(from: key).first?.domains.last == "more.example")
        await #expect(throws: HelperError.self) { try await demo.editFollowed(base: base, policy: new) }
    }

    @Test func onlyTheRoutersPartCounts() {
        var a = Policy(id: 1, name: "P", enabled: true)
        a.folder = "F"
        var b = a
        (b.enabled, b.folder, b.mitm) = (false, nil, ["a.example"])
        #expect(a.sameOnRouter(as: b))
        b.domains = ["a.example"]
        #expect(!a.sameOnRouter(as: b))
    }

    @Test func onlyWhatWasEditedIsSavedHere() async throws {
        var c = try await followed().config()
        let opened = c.policies(from: key)[0], profile = c.profiles.first { $0.from == nil }!.id
        let were = c.profiles(using: opened.id), before = c
        // Meanwhile the router changed its rules, and the switch was used.
        var now = opened
        now.enabled.toggle()
        now.domains.append("new.example")
        c.replace(now)
        // And another app took it out of a profile that the editor left alone.
        let gone = were.first!
        c.setProfiles(were.subtracting([gone]), for: opened.id)
        var typed = opened
        (typed.folder, typed.mitm) = ("Mine", ["a.example"])
        c.saveOwn(typed, opened: opened, profiles: were.union([profile]), were: were)
        let saved = c.policies.first { $0.id == opened.id }!
        #expect(saved.domains.last == "new.example" && saved.enabled == now.enabled && saved.folder == "Mine" && saved.mitm == ["a.example"])
        #expect(c.profiles(using: opened.id) == were.subtracting([gone]).union([profile]))
        // Opened again after a refusal, the folder can go back to what it was.
        let again = before.withOwn(of: opened.id, from: c)
        #expect(again.policies.first { $0.id == opened.id }?.folder == "Mine" && again.profiles == c.profiles)
        #expect(again.policies.first { $0.id == opened.id }?.sameOnRouter(as: opened) == true)
    }

    /// Nothing goes in or out of the router's folder, which moves as a whole.
    @Test func theFolderIsTheRouters() async throws {
        var c = try await followed().config()
        let folder = try #require(c.folders.first { $0.from != nil }), theirs = c.policies(from: key)
        #expect(theirs.count == 2 && theirs.allSatisfy { $0.folder == folder.name })
        #expect(c.followedRouter(of: folder.name)?.key == key && !c.openFolders.contains(folder.name))
        let mine = try #require(c.policies.first { $0.from == nil })
        let tree = PolicyTree(c), before = c
        #expect(tree.stays(.policy(theirs[0].id)) && !tree.stays(.policy(mine.id)) && !tree.stays(.folder(folder.name)))
        let moved = [c.move(.policy(mine.id), into: folder.name, at: 0), c.move(.policy(theirs[0].id), into: nil, at: 0),
                     c.move(.policy(theirs[1].id), into: folder.name, at: 0)]
        #expect(moved == [false, false, false] && c.policies == before.policies)
        let whole = c.move(.folder(folder.name), into: nil, at: 0)
        #expect(whole && c.policies.first?.id == theirs[0].id)

        // Dragged over it: between its rows there is no place, and after its
        // last row only the one behind the folder.
        c = before
        let rows = PolicyTree(c).shown()
        let boxes = rows.enumerated().map { PolicyRowBox(row: $1.row, depth: $1.depth, minY: Double($0), maxY: Double($0 + 1)) }
        let first = try #require(rows.firstIndex { $0.row == .policy(theirs[0].id) })
        #expect(PolicyTree(c).plan(dragging: .policy(mine.id), boxes: boxes, y: Double(first)) == nil)
        #expect(PolicyTree(c).plan(dragging: .policy(mine.id), boxes: boxes, y: Double(first + 1)) == nil)
        for y in [1.55, 1.95, 2.4] {
            let plan = try #require(PolicyTree(c).plan(dragging: .policy(mine.id), boxes: boxes, y: Double(first) + y))
            #expect(plan.folder == nil)
        }
        #expect(PolicyTree(c).plan(dragging: .policy(theirs[0].id), boxes: boxes, y: 0) == nil)
    }

    @Test func aPolicyBecomesTheirOwn() async throws {
        for keep in [false, true] {
            let demo = try await followed()
            let before = try await demo.config(), p = try #require(before.policies(from: key).first)
            let profile = try #require(before.profiles.first { $0.from != nil })
            _ = try await demo.makeOwn(p.id, keep: keep)
            let c = try await demo.config()
            let own = try #require(c.policies.first { $0.name == p.name && $0.from == nil })
            #expect(own.folder == nil && own.domains == p.domains.map { $0 == "extension:after-work" ? "extension:after-work-2" : $0 } && own.killSwitch == true)
            #expect(c.isOn(own.id, in: profile.id) && c.policies.count == before.policies.count + (keep ? 1 : 0))
            #expect(c.policies(from: key).count == (keep ? 2 : 1))
            if keep {
                #expect(own.id != p.id && !c.isOn(p.id, in: profile.id))
                continue
            }
            let left = try #require(try await demo.following().follows[0].own.first)
            #expect(left.name == p.name && left.id == p.from?.id)
            _ = try await demo.bringBack(router: key, left.id)
            #expect(try await demo.config().policies(from: key).count == 2)
            #expect(try await demo.following().follows[0].own.isEmpty)
        }
        // Its place: in front of the router's, or behind them.
        for (n, all) in [(0, false), (1, false), (0, true)] {
            for keep in [false, true] {
                var c = try await followed().config()
                let ids = c.policies(from: key).map(\.id)
                if let i = c.policies.firstIndex(where: { $0.id == ids[n] }), all { c.policies[i].allTraffic = true }
                let new = keep ? c.nextPolicyID : ids[n]
                c.makeOwn(ids[n], keep: keep)
                let rest = keep ? ids : ids.filter { $0 != ids[n] }
                let shown = c.policies.map(\.id).filter { $0 == new || rest.contains($0) }
                #expect(shown == (n == 1 ? rest + [new] : [new] + rest))
            }
        }
        // Out of a folder that is off, nothing comes on. The router's list
        // is copied.
        var c = try await followed().config()
        let p = c.policies(from: key)[0], profile = c.profiles.first { $0.from != nil }!
        for i in c.folders.indices where c.folders[i].from != nil { c.folders[i].off = true }
        c.makeOwn(p.id, keep: false)
        let own = c.policies.first { $0.id == p.id }!
        #expect(!own.lists.isEmpty && own.lists.allSatisfy { name in c.ruleLists.contains { $0.name == name && $0.from == nil } })
        #expect(c.ruleLists.allSatisfy { $0.from == nil })
        #expect(!c.isOn(p.id, in: profile.id) && c.policies.first { $0.id == p.id }?.enabled == false)
    }

    /// A router's extension stays its own: a policy that becomes the
    /// person's asks a copy, which does not change with the router.
    @Test func extensionsOfARouter() async throws {
        var c = try await followed().config()
        let theirs = try #require(c.extensions.first { $0.from != nil })
        #expect(theirs.name == "after-work" && theirs.from == Origin(router: key, name: "after-work"))
        // It is kept in a save, and is another one than the person's own.
        let read = try JSONDecoder().decode(ExtensionCode.self, from: JSONEncoder().encode(theirs))
        #expect(read == theirs && read != ExtensionCode(name: theirs.name, code: theirs.code))
        let id = c.policies(from: key)[0].id
        c.policies[c.policies.firstIndex { $0.id == id }!].domains = ["Extension[onfail=block]:After-Work;is:yes # why", "extension:after-work2", "a.example"]
        var kept = c
        kept.makeOwn(id, keep: true)
        #expect(kept.policies.first { $0.name == "Tokyo Apps" && $0.from == nil }?.domains == ["Extension[onfail=block]:after-work-2;is:yes # why", "extension:after-work2", "a.example"])
        #expect(kept.extensions.contains(theirs) && kept.extensions.contains(ExtensionCode(name: "after-work-2", code: theirs.code)))
        // The router's goes when nothing asks it, or is the person's when a
        // policy of theirs does.
        var made = c
        made.makeOwn(id, keep: false)
        #expect(!made.extensions.contains { $0.from != nil || $0.name == "after-work" })
        #expect(made.policies(usingExtension: "after-work-2").map(\.id) == [id])
        var shared = c
        shared.policies.append(Policy(id: 99, name: "Mine"))
        shared.policies[shared.policies.count - 1].domains = ["extension:after-work"]
        shared.makeOwn(id, keep: false)
        #expect(shared.extensions.contains(ExtensionCode(name: "after-work", code: theirs.code)))
        // One of the person's with the same code is used.
        c.extensions.append(ExtensionCode(name: "same", code: theirs.code))
        c.makeOwn(id, keep: false)
        #expect(c.policies.first { $0.id == id }?.domains.first == "Extension[onfail=block]:same;is:yes # why")
    }

    /// Each device gets a router's extension from the router.
    @Test func extensionsOfARouterStayOutOfICloud() async throws {
        let c = try await followed().config()
        #expect(!SyncLocal(c).extensions.contains { $0.text("name") == "after-work" })
        #expect(SyncLocal(c).extensions.count == c.extensions.count - 1)
    }

    /// The router's folder is only on this device, whatever others name theirs.
    @Test func theFolderStaysOutOfICloud() async throws {
        var c = try await followed().config()
        c.fillUIDs()
        let folder = c.folders.first { $0.from != nil }!.name
        #expect(!SyncLocal(c).folders.contains { $0.text("name") == folder })
        c.renameRoutersFolders(but: ["Other"])
        #expect(c.folders.contains { $0.name == folder && $0.from != nil })
        c.renameRoutersFolders(but: [folder, folder + " 2"])
        #expect(c.folders.first { $0.from != nil }?.name == folder + " 3")
        #expect(c.policies(from: key).allSatisfy { $0.folder == folder + " 3" })
    }

    @Test func followingEnds() async throws {
        let kept = try await followed(), removed = try await followed()
        let before = try await kept.config()
        _ = try await kept.stopFollowing(router: key, remove: false)
        _ = try await removed.stopFollowing(router: key, remove: true)
        let k = try await kept.config(), r = try await removed.config()
        #expect(k.policies.count == before.policies.count && k.policies(from: key).isEmpty)
        #expect(k.profiles.count == before.profiles.count && k.profiles.allSatisfy { $0.from == nil })
        #expect(k.extensions == before.extensions.map { ExtensionCode(name: $0.name, code: $0.code) } && r.extensions == before.extensions.filter { $0.from == nil })
        #expect(k.ruleLists.allSatisfy { $0.from == nil } && k.folders.allSatisfy { $0.from == nil })
        #expect(k.folders.count == before.folders.count && r.folders.count == before.folders.count - 1)
        #expect(r.policies.count == before.policies.count - before.policies(from: key).count)
        #expect(r.profiles.count == before.profiles.count - 1 && r.ruleLists.allSatisfy { $0.from == nil })
        #expect(try await kept.status().following(key) == nil)
    }
}
