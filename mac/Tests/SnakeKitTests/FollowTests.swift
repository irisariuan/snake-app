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
             "rule_lists":[{"name":"L","from":{"router":"k","name":"Video"}}]}
            """#.utf8))
        #expect(!c.newer)
        #expect(c.policies[0].from == Origin(router: "k", id: 7) && c.policies[0].allTrafficRules == true)
        #expect(c.profiles[0].from == Origin(router: "k") && c.ruleLists[0].from?.name == "Video")
        let again = try ClientConfig.answer(JSONEncoder().encode(c))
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
        (b.enabled, b.folder) = (false, nil)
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
        typed.folder = "Mine"
        c.saveOwn(typed, opened: opened, profiles: were.union([profile]), were: were)
        let saved = c.policies.first { $0.id == opened.id }!
        #expect(saved.domains.last == "new.example" && saved.enabled == now.enabled && saved.folder == "Mine")
        #expect(c.profiles(using: opened.id) == were.subtracting([gone]).union([profile]))
        // Opened again after a refusal, the folder can go back to what it was.
        let again = before.withOwn(of: opened.id, from: c)
        #expect(again.policies.first { $0.id == opened.id }?.folder == "Mine" && again.profiles == c.profiles)
        #expect(again.policies.first { $0.id == opened.id }?.sameOnRouter(as: opened) == true)
    }

    @Test func followingEnds() async throws {
        let kept = try await followed(), removed = try await followed()
        let before = try await kept.config()
        _ = try await kept.stopFollowing(router: key, remove: false)
        _ = try await removed.stopFollowing(router: key, remove: true)
        let k = try await kept.config(), r = try await removed.config()
        #expect(k.policies.count == before.policies.count && k.policies(from: key).isEmpty)
        #expect(k.profiles.count == before.profiles.count && k.profiles.allSatisfy { $0.from == nil })
        #expect(k.ruleLists.allSatisfy { $0.from == nil })
        #expect(r.policies.count == before.policies.count - before.policies(from: key).count)
        #expect(r.profiles.count == before.profiles.count - 1 && r.ruleLists.allSatisfy { $0.from == nil })
        #expect(try await kept.status().following(key) == nil)
    }
}
