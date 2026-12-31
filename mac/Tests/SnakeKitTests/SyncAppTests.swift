import Foundation
import Testing
@testable import SnakeKit

/// When the sync runs, and what it does when something goes wrong.
@MainActor
@Suite struct SyncAppTests {
    /// An app with its helper.
    @MainActor
    final class Device {
        var saved: ClientConfig
        var refusal: String?
        var shown = ClientConfig()
        var saves = 0
        var ready = PolicySync.Ready.yes
        /// Runs before the settings are changed.
        var meanwhile: (() -> Void)?
        /// What the helper makes of settings that it is given.
        var helper: ((inout ClientConfig) -> Void)?
        private(set) var sync: PolicySync!

        init(_ cloud: MemoryCloud, tunnels: [String] = ["Home"], safe: MemorySafe = MemorySafe(), file: URL? = nil) {
            saved = ClientConfig()
            saved.profileSwitches = true
            for t in tunnels { saved.tunnels.append(Tunnel(id: "\(t)-here", name: t, type: TunnelType.wireGuard, conf: "secret")) }
            sync = PolicySync(cloud: cloud, safe: safe, settings: .init(
                ready: { [unowned self] in ready },
                read: { [unowned self] in saved },
                change: { [unowned self] edit in
                    meanwhile?()
                    meanwhile = nil
                    var c = saved
                    try edit(&c)
                    if let refusal { return refusal }
                    helper?(&c)
                    saved = c
                    saves += 1
                    return nil
                }, changes: { [unowned self] in saves }), file: file, wait: .milliseconds(20))
        }

        func add(_ name: String, tunnels: [String] = ["Home-here"]) {
            var p = Policy(id: saved.nextPolicyID, name: name)
            p.tunnels = tunnels
            saved.policies.append(p)
        }

        var names: [String] { saved.policies.map(\.name) }

        /// Saves every tunnel in iCloud.
        func share() async { await sync.share(saved) }
    }

    @Test func turningItOnSharesThePolicies() async throws {
        let cloud = MemoryCloud()
        let mac = Device(cloud), phone = Device(cloud, tunnels: [])
        mac.add("One")
        #expect(await mac.sync.turnOn() == nil)
        #expect(mac.sync.isOn && mac.sync.last != nil && mac.sync.problem == nil)
        await mac.share()
        #expect(await phone.sync.turnOn() == nil)
        #expect(phone.names == ["One"])
        #expect(phone.saved.missingTunnels.map(\.name) == ["Home"])
        // Nothing changed: nothing is saved or written.
        let (saves, writes) = (phone.saves, await cloud.written)
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(phone.saves == saves)
        #expect(await cloud.written == writes)
        // The person says which tunnel it is.
        phone.saved.tunnels.append(Tunnel(id: "h", name: "Zuhause", type: TunnelType.wireGuard, conf: "k"))
        phone.saved = phone.sync.use("h", for: phone.saved.missingTunnels[0], in: phone.saved)
        #expect(phone.saved.policies[0].tunnels == ["h"])
        await phone.sync.sync()
        #expect(phone.saved.policies[0].tunnels == ["h"])
        #expect(await cloud.written == writes)
        #expect(phone.saved.missingTunnels.isEmpty)
        await mac.sync.sync()
        #expect(mac.saved.policies[0].tunnels == ["Home-here"])
    }

    /// The switch that takes MITM rules at once: off at first, for this device
    /// alone, and no yes to what waited before.
    @Test func acceptsMITMRules() async throws {
        let cloud = MemoryCloud()
        let mac = Device(cloud), phone = Device(cloud)
        for name in ["One", "Two", "Three"] { mac.add(name) }
        mac.saved.policies[0].mitm = ["one.example"]
        _ = await mac.sync.turnOn()
        _ = await phone.sync.turnOn()
        #expect(!phone.saved.intercepts.acceptsIncoming && phone.saved.policies[0].mitmHeld == true)
        phone.saved.intercepts.acceptsIncoming = true
        await phone.sync.sync()
        #expect(phone.saved.policies[0].mitmHeld == true)
        mac.saved.policies[0].mitm = ["**"]
        mac.saved.policies[1].mitm = ["**"]
        (mac.saved.policies[2].mitmAuto, mac.saved.policies[2].domains) = (true, ["redirect:a.example;to:b.example"])
        await mac.sync.sync()
        await phone.sync.sync()
        #expect(phone.saved.policies.map(\.mitmHeld) == [true, nil, nil] && phone.saved.policies[1].mitm == ["**"] && phone.saved.policies[2].mitmAuto)
        // The others hear nothing of it.
        phone.saved.policies[1].mitm = ["phone.example"]
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(!mac.saved.intercepts.acceptsIncoming && mac.saved.policies[1].mitmHeld == true && mac.saved.policies[1].mitmAgreed?.lines == ["**"])
        phone.saved.intercepts.acceptsIncoming = false
        mac.saved.policies[2].mitm = ["new.example"]
        await mac.sync.sync()
        await phone.sync.sync()
        #expect(phone.saved.policies[2].mitmHeld == true && phone.saved.policies[2].mitmAgreed?.auto == true)
    }

    /// A version of a list that waits here, or was turned down, does not come in
    /// through another device that took it.
    @Test func listVersionsStillAsk() async throws {
        for no in [false, true] {
            let cloud = MemoryCloud(), mac = Device(cloud), phone = Device(cloud)
            mac.add("One")
            mac.saved.mitmLists = ["Ads", "Other"].map { MITMList(name: $0, lines: ["ads.example"]) }
            mac.saved.policies[0].mitmLists = ["Ads"]
            mac.add("Two")
            mac.saved.policies[1].mitmLists = ["Other"]
            _ = await mac.sync.turnOn()
            _ = await phone.sync.turnOn()
            for i in phone.saved.policies.indices { phone.saved.policies[i].useMITM() }
            phone.saved.mitmLists[0].offer(MITMUpdate(lines: ["**"], mark: MITMUpdate.mark(of: ["**"])))
            if no { phone.saved.mitmLists[0].answer(false) }
            phone.saved.intercepts.acceptsIncoming = true
            for i in 0 ..< 2 { mac.saved.mitmLists[i].lines = ["**"] }
            await mac.sync.sync()
            await phone.sync.sync()
            #expect(phone.saved.policies.map(\.mitmHeld) == [true, nil] && phone.saved.policies[0].mitmAgreed?.lines == ["ads.example"])
            // After a yes, a later version comes in as any other.
            phone.saved.policies[0].useMITM()
            phone.saved.mitmLists[0].waiting = nil
            mac.saved.mitmLists[0].lines = ["**", "*.example"]
            mac.saved.policies[0].domains = ["one.example"]
            await mac.sync.sync()
            await phone.sync.sync()
            #expect(phone.saved.policies[0].mitmHeld == nil && phone.saved.mitmLists[0].lines.count == 2)
        }
    }

    /// A copy made of a clash waits as the policy did, and the switch can be
    /// turned off until the rules are saved.
    @Test func acceptedMITMRulesEnd() async throws {
        let cloud = MemoryCloud(), mac = Device(cloud), phone = Device(cloud)
        for name in ["One", "Two"] { mac.add(name) }
        mac.saved.policies[0].mitm = ["waits.example"]
        _ = await mac.sync.turnOn()
        _ = await phone.sync.turnOn()
        phone.saved.intercepts.acceptsIncoming = true
        (mac.saved.policies[0].name, phone.saved.policies[0].name) = ("Mac", "Phone")
        (mac.saved.policies[0].viaFallback, phone.saved.policies[0].viaFallback) = ("block", "x")
        await mac.sync.sync()
        await phone.sync.sync()
        let ones = phone.saved.policies.filter { !$0.mitm.isEmpty }
        #expect(ones.count == 2 && ones.allSatisfy { $0.mitmHeld == true })
        let two = try #require(mac.saved.policies.firstIndex { $0.name == "Two" })
        mac.saved.policies[two].mitm = ["**"]
        await mac.sync.sync()
        phone.meanwhile = { phone.saved.intercepts.acceptsIncoming = false }
        await phone.sync.sync()
        #expect(phone.saved.policies.first { $0.name == "Two" }?.mitm == ["**"] && phone.saved.policies.first { $0.name == "Two" }?.mitmHeld == true)
    }

    @Test func whichPoliciesAreOnStaysHere() async throws {
        let cloud = MemoryCloud(), file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let mac = Device(cloud), phone = Device(cloud, file: file)
        mac.add("One")
        _ = await mac.sync.turnOn()
        _ = await phone.sync.turnOn()
        #expect(phone.sync.withSwitches && phone.saved.policies[0].enabled)
        await phone.sync.keepSwitches()
        let writes = await cloud.written
        phone.saved.policies[0].enabled = false
        await phone.sync.sync()
        #expect(await cloud.written == writes)
        await mac.sync.sync()
        #expect(mac.saved.policies[0].enabled && !phone.saved.policies[0].enabled)
        // Also after a restart, and nothing changes by a look.
        await phone.sync.onDisk()
        let again = Device(cloud, file: file)
        again.saved = phone.saved
        #expect(!again.sync.withSwitches)
        let shown = try #require(await again.sync.switchesToTake())
        #expect(shown.map(\.name) == ["One"] && shown[0].on)
        #expect(!again.saved.policies[0].enabled && !again.sync.withSwitches)
        // Without iCloud or the helper there is nothing to show.
        await cloud.set(failure: .unreachable)
        #expect(await again.sync.switchesToTake() == nil)
        await cloud.set(failure: nil)
        again.ready = .notYet
        #expect(await again.sync.switchesToTake() == nil)
        again.ready = .yes
        // More changed since it was shown: it asks again.
        mac.add("Two")
        await mac.sync.sync()
        await again.sync.sync()
        #expect(again.saved.policies.map(\.enabled) == [false, false])
        #expect(await again.sync.takeSwitches(shown)?.map(\.name) == ["One", "Two"])
        #expect(again.saved.policies.map(\.enabled) == [false, false] && !again.sync.withSwitches)
        // What was agreed to is done at once, and what is switched before
        // iCloud can be reached again stays.
        let now = try #require(await again.sync.switchesToTake())
        await cloud.set(failure: .unreachable)
        #expect(await again.sync.takeSwitches(now) == [])
        #expect(again.saved.policies.map(\.enabled) == [true, true] && again.sync.withSwitches)
        again.saved.policies[1].enabled = false
        await cloud.set(failure: nil)
        await again.sync.sync()
        await mac.sync.sync()
        #expect(again.saved.policies.map(\.enabled) == [true, false] && mac.saved.policies.map(\.enabled) == [true, false])
        // From here on it goes along.
        again.saved.policies[0].enabled = false
        await again.sync.sync()
        await mac.sync.sync()
        #expect(!mac.saved.policies[0].enabled)
    }

    @Test func anEmptyDeviceWritesNothing() async {
        let cloud = MemoryCloud()
        let mac = Device(cloud)
        #expect(await mac.sync.turnOn() == nil)
        #expect(await cloud.written == 0)
    }

    @Test func aChangeIsSharedSoon() async throws {
        let cloud = MemoryCloud()
        let mac = Device(cloud)
        mac.add("One")
        _ = await mac.sync.turnOn()
        mac.add("Two")
        mac.sync.changed()
        mac.sync.changed()
        #expect(mac.sync.pending)
        for _ in 0..<200 where mac.sync.pending { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await cloud.written == 2)
    }

    /// Asked for while the round before it writes its state to disk.
    @Test(.timeLimit(.minutes(1))) func aRoundAskedForAtTheEndOfAnotherRuns() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let cloud = MemoryCloud()
        let mac = Device(cloud, file: file)
        _ = await mac.sync.turnOn()
        for n in 1...20 {
            let last = mac.sync.last
            mac.add("A\(n)")
            let first = Task { await mac.sync.sync() }
            while mac.sync.last == last { await Task.yield() }
            mac.add("B\(n)")
            await mac.sync.sync()
            #expect(try await SyncDoc.read(#require(cloud.read()).data).policies.count == 2 * n)
            await first.value
        }
    }

    @Test func itGoesOffAgainWithoutAnAccount() async {
        let cloud = MemoryCloud()
        await cloud.set(failure: .noAccount)
        let mac = Device(cloud)
        #expect(await mac.sync.turnOn() == CloudError.noAccount.localizedDescription)
        #expect(!mac.sync.isOn)
        // Without a network it waits, and once it is on it stays on.
        await cloud.set(failure: .unreachable)
        #expect(await mac.sync.turnOn() == nil)
        #expect(mac.sync.isOn && mac.sync.problem != nil)
        await cloud.set(failure: .noAccount)
        await mac.sync.sync()
        #expect(mac.sync.isOn && mac.sync.problem == CloudError.noAccount.localizedDescription)
        await cloud.set(failure: nil)
        await mac.sync.sync()
        #expect(mac.sync.problem == nil && mac.sync.last != nil)
    }

    @Test func anotherAccountGetsNothing() async throws {
        let cloud = MemoryCloud()
        let mac = Device(cloud)
        mac.add("One")
        _ = await mac.sync.turnOn()
        await cloud.empty()
        await cloud.set(owner: "another")
        await mac.sync.sync()
        #expect(!mac.sync.isOn && mac.sync.problem != nil)
        #expect(try await cloud.read() == nil)
        #expect(mac.names == ["One"])
        // Unless the person says so.
        #expect(await mac.sync.turnOn() == nil)
        #expect(try await cloud.read() != nil)
    }

    @Test func dataDeletedInTheSettingsTurnsItOff() async {
        let cloud = MemoryCloud()
        let mac = Device(cloud)
        mac.add("One")
        _ = await mac.sync.turnOn()
        await cloud.erase()
        await mac.sync.sync()
        #expect(!mac.sync.isOn && mac.sync.problem == CloudError.erased.localizedDescription)
        #expect(mac.names == ["One"])
        #expect(await mac.sync.turnOn() == nil)
        await mac.sync.sync()
        #expect(mac.sync.isOn && mac.sync.problem == nil)
        #expect(await cloud.written == 2)
    }

    @Test func aRefusalIsSaidAndNotRepeated() async {
        let cloud = MemoryCloud()
        let mac = Device(cloud), phone = Device(cloud)
        mac.add("One")
        _ = await mac.sync.turnOn()
        _ = await phone.sync.turnOn()
        mac.add("Two")
        await mac.sync.sync()
        phone.refusal = "no"
        var asked = 0
        phone.meanwhile = { asked += 1 }
        await phone.sync.sync()
        #expect(phone.sync.problem?.contains("no") == true && phone.sync.isOn)
        phone.meanwhile = { asked += 1 }
        await phone.sync.sync()
        #expect(asked == 1 && phone.sync.problem?.contains("no") == true)
        #expect(phone.names == ["One"])
        phone.refusal = nil
        await phone.sync.syncNow()
        #expect(Set(phone.names) == ["One", "Two"] && phone.sync.problem == nil)
        phone.add("Three")
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(Set(phone.names) == ["One", "Two", "Three"] && mac.names == phone.names)
    }

    @Test func aChangeMadeMeanwhileStays() async {
        let cloud = MemoryCloud()
        let mac = Device(cloud), phone = Device(cloud)
        mac.add("One")
        _ = await mac.sync.turnOn()
        phone.meanwhile = { phone.add("Mine") }
        #expect(await phone.sync.turnOn() == nil)
        #expect(Set(phone.names) == ["One", "Mine"])
        await mac.sync.sync()
        #expect(mac.names == phone.names)
    }

    @Test func itGoesOnAfterARestart() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "sync-\(UUID().uuidString)/s.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let cloud = MemoryCloud()
        let mac = Device(cloud, file: file), phone = Device(cloud)
        mac.add("One")
        mac.add("Two")
        _ = await mac.sync.turnOn()
        _ = await phone.sync.turnOn()
        phone.saved.policies.removeAll { $0.name == "One" }
        await phone.sync.sync()
        await mac.sync.onDisk()
        let again = Device(cloud, file: file)
        again.saved = mac.saved
        #expect(again.sync.isOn && again.sync.last != nil)
        await again.sync.sync()
        #expect(again.names == ["Two"])
        again.sync.turnOff()
        await again.sync.onDisk()
        #expect(!Device(cloud, file: file).sync.isOn)
    }

    @Test func itWaitsForTheHelper() async throws {
        let cloud = MemoryCloud()
        let mac = Device(cloud)
        mac.add("One")
        mac.ready = .no("old")
        #expect(await mac.sync.turnOn() == "old")
        mac.ready = .notYet
        #expect(await mac.sync.turnOn() == nil)
        #expect(await cloud.written == 0)
        mac.ready = .yes
        for _ in 0..<200 where mac.sync.pending { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await cloud.written == 1)
    }

    @Test func aTunnelDeletedHereStaysOnTheOthers() async {
        let cloud = MemoryCloud()
        let mac = Device(cloud, tunnels: ["Home", "Work"]), phone = Device(cloud, tunnels: ["Home", "Work"])
        mac.add("One", tunnels: ["Work-here", "Home-here"])
        mac.add("Two")
        mac.saved.global = { var g = PolicySettings(); g.tunnels = ["Home-here"]; return g }()
        _ = await mac.sync.turnOn()
        await mac.share()
        _ = await phone.sync.turnOn()
        let home = phone.saved.tunnels[0]
        phone.sync.delete(home, from: &phone.saved)
        // Said at once, before a round.
        #expect(phone.saved.policies[1].missing?.map(\.name) == ["Home"])
        #expect(phone.saved.effective(phone.saved.policies[1]).killSwitch == true)
        let before = phone.saved
        await phone.sync.sync()
        #expect(phone.saved.same(as: before))
        await mac.sync.sync()
        #expect(mac.saved.policies.map(\.tunnels) == [["Work-here", "Home-here"], ["Home-here"]])
        #expect(mac.saved.global?.tunnels == ["Home-here"])
    }

    @Test func choosingATunnelKeepsTheOrderElsewhere() async throws {
        let cloud = MemoryCloud()
        let mac = Device(cloud, tunnels: ["A", "B", "C"]), phone = Device(cloud, tunnels: ["A", "C"])
        mac.add("One", tunnels: ["B-here", "A-here", "C-here"])
        _ = await mac.sync.turnOn()
        await mac.share()
        _ = await phone.sync.turnOn()
        phone.saved = phone.sync.use("C-here", for: try #require(phone.saved.missingTunnels.first), in: phone.saved)
        #expect(phone.saved.policies[0].tunnels == ["C-here", "A-here"])
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(phone.saved.policies[0].tunnels == ["C-here", "A-here"])
        #expect(mac.saved.policies[0].tunnels == ["B-here", "A-here", "C-here"])
    }

    @Test func anotherWayNeedsNoChoice() {
        var old = ClientConfig()
        old.policies = [Policy(id: 1, name: "One"), Policy(id: 2, name: "Two")]
        old.policies[0].missing = [Missing(kind: Missing.choice)]
        old.policies[1].awayAction = .via
        old.policies[1].via = "gone"
        old.policies[1].missing = [Missing(kind: Missing.router, id: "gone"), Missing(kind: Missing.tunnel, id: "t")]
        var new = old
        new.policies[0].domains = ["a.example"]
        new.tidyMissing(since: old)
        #expect(new.policies[0].missing?.count == 1)
        new.policies[0].awayAction = .direct
        new.policies[1].awayAction = .tunnel
        new.policies[1].via = nil
        new.tidyMissing(since: old)
        #expect(new.policies[0].missing == nil)
        #expect(new.policies[1].missing?.map(\.kind) == [Missing.tunnel])
    }

    /// In the place of another device's own tunnel: one chosen here settles
    /// it at once, and none on purpose is not asked for again.
    @Test func aTunnelInsteadOfTheOthersOwn() async throws {
        let cloud = MemoryCloud()
        let mac = Device(cloud), phone = Device(cloud, tunnels: ["Phone"])
        mac.add("One")
        mac.add("Two")
        mac.saved.policies[1].folder = "F"
        mac.saved.folders = [Folder(name: "F")]
        _ = await mac.sync.turnOn()
        _ = await phone.sync.turnOn()
        #expect(phone.saved.policies.map(\.missing) == [[.elsewhere], [.elsewhere]] && phone.saved.missingTunnels.isEmpty)
        let old = phone.saved
        phone.saved.policies[0].tunnels = ["Phone-here"]
        phone.saved.policies[1].missing = nil
        phone.saved.folders[0].tunnels = ["Phone-here"]
        phone.saved.tidyMissing(since: old)
        #expect(phone.saved.policies.map(\.missing) == [nil, nil])
        let chosen = phone.saved
        await phone.sync.sync()
        mac.saved.policies[1].domains = ["a.example"]
        await mac.sync.sync()
        await phone.sync.sync()
        #expect(phone.saved.policies.map(\.tunnels) == chosen.policies.map(\.tunnels) && phone.saved.policies.map(\.missing) == [nil, nil])
        #expect(phone.saved.policies[1].domains == ["a.example"])
        #expect(mac.saved.policies.map(\.tunnels) == [["Home-here"], ["Home-here"]] && mac.saved.folders[0].tunnels == nil)
        // Deleted here, the policy is blocked again.
        phone.sync.delete(phone.saved.tunnels[0], from: &phone.saved)
        #expect(phone.saved.policies[0].missing == [.elsewhere])
        await phone.sync.sync()
        #expect(phone.saved.policies[0].missing == [.elsewhere])
    }

    /// The names of the tunnels in iCloud.
    private func inICloud(_ cloud: MemoryCloud) async throws -> [String] {
        guard let c = try await cloud.read(), let v = try SyncDoc.read(c.data).vault, v != .removed else { return [] }
        return try SyncVault.read(v.data).tunnels.values.compactMap { $0.text("name") }.sorted()
    }

    @Test func oneChosenBeforeTheRemovalWentThrough() async throws {
        let cloud = MemoryCloud()
        let mac = Device(cloud, tunnels: ["A", "B"])
        _ = await mac.sync.turnOn()
        await mac.share()
        mac.ready = .no("offline")
        await mac.sync.leaveTunnels(removing: true)
        await mac.sync.setSaved("A-here", true)
        mac.ready = .yes
        await mac.sync.sync()
        #expect(try await inICloud(cloud) == ["A"] && !mac.sync.isSaved("B-here"))
    }

    @Test func aDeviceThatSleptPutsNoneBack() async throws {
        let cloud = MemoryCloud(), safe = MemorySafe()
        let mac = Device(cloud, tunnels: ["A", "B"], safe: safe), phone = Device(cloud, tunnels: [], safe: safe)
        _ = await mac.sync.turnOn()
        await mac.share()
        _ = await phone.sync.turnOn()
        await phone.sync.addTunnels()
        await phone.sync.leaveTunnels(removing: true)
        #expect(try await inICloud(cloud) == [])
        try await phone.sync.setSaved(#require(phone.saved.tunnels.first { $0.name == "A" }).id, true)
        await mac.sync.sync()
        await phone.sync.sync()
        #expect(try await inICloud(cloud) == ["A"] && mac.sync.isSaved("A-here") && !mac.sync.isSaved("B-here"))
    }

    /// Both have a tunnel of that name: another device adds the one in iCloud
    /// to a policy, and takes it out again.
    @Test(arguments: [true, false]) func oneOfTheSameNameStaysItsOwn(withTunnels: Bool) async throws {
        let cloud = MemoryCloud(), safe = MemorySafe()
        let mac = Device(cloud, safe: safe), phone = Device(cloud, safe: safe)
        phone.saved.tunnels[0].conf = "other"
        mac.add("One")
        _ = await mac.sync.turnOn()
        if withTunnels { await mac.sync.addTunnels() }
        _ = await phone.sync.turnOn()
        await phone.sync.setSaved("Home-here", true)
        await mac.sync.sync()
        (phone.saved.policies[0].tunnels, phone.saved.policies[0].missing) = (["Home-here"], nil)
        for _ in 0..<2 {
            await phone.sync.sync()
            await mac.sync.sync()
        }
        #expect(mac.saved.policies[0].tunnels == ["Home-here"] && phone.saved.policies[0].tunnels == ["Home-here"])
        phone.saved.policies[0].tunnels = []
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(mac.saved.policies[0].tunnels == ["Home-here"])
        // Taken out here, it is out.
        mac.saved.policies[0].tunnels = []
        await mac.sync.sync()
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(mac.saved.policies[0].tunnels == [])
    }

    @Test func deletingOneAddsNoneToAPolicy() async throws {
        let cloud = MemoryCloud(), safe = MemorySafe()
        let mac = Device(cloud, tunnels: ["Home", "Tokyo"], safe: safe), phone = Device(cloud, safe: safe)
        phone.saved.tunnels[0].conf = "other"
        mac.add("One")
        mac.add("Two", tunnels: ["Tokyo-here"])
        _ = await mac.sync.turnOn()
        await mac.sync.setSaved("Home-here", true)
        _ = await phone.sync.turnOn()
        (phone.saved.policies[1].tunnels, phone.saved.policies[1].missing) = (["Home-here"], nil)
        await phone.sync.sync()
        phone.sync.delete(phone.saved.tunnels[0], from: &phone.saved)
        #expect(phone.saved.policies.map { $0.missing?.map(\.isElsewhere) } == [[false], [true]])
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(mac.saved.policies.map(\.tunnels) == [["Home-here"], ["Tokyo-here"]])
    }

    /// The other device made the vault anew, and its key has not come here.
    @Test func withoutTheKeyItsTunnelsStay() async throws {
        let cloud = MemoryCloud(), here = MemorySafe(), there = MemorySafe()
        let mac = Device(cloud, safe: here), phone = Device(cloud, tunnels: ["Phone"], safe: there)
        mac.add("One")
        _ = await mac.sync.turnOn()
        await mac.share()
        _ = await phone.sync.turnOn()
        await phone.sync.addTunnels()
        #expect(phone.sync.tunnelProblem != nil)
        await phone.sync.leaveTunnels(removing: true)
        await phone.sync.setSaved("Phone-here", true)
        await mac.sync.sync()
        #expect(mac.sync.tunnelProblem != nil && mac.saved.policies[0].tunnels == ["Home-here"])
        here.keys.formUnion(there.keys)
        await mac.sync.sync()
        #expect(mac.sync.tunnelProblem == nil && mac.saved.policies[0].tunnels == ["Home-here"])
        #expect(try await inICloud(cloud) == ["Phone"])
    }

    /// A policy in a folder that uses the Mac's own tunnel.
    private func inAFolder(via: Bool) async -> (mac: Device, phone: Device) {
        let cloud = MemoryCloud(), mac = Device(cloud), phone = Device(cloud, tunnels: ["Phone"])
        for d in [mac, phone] {
            d.saved.mode = Mode.isolated
            d.saved.routers = [RouterLink(key: "r1", name: "R")]
        }
        mac.add("One", tunnels: [])
        if via { (mac.saved.policies[0].awayAction, mac.saved.policies[0].via) = (.via, "r1") }
        mac.saved.policies[0].folder = "F"
        mac.saved.folders = [Folder(name: "F")]
        mac.saved.folders[0].tunnels = ["Home-here"]
        if !via { phone.saved.global = { var g = PolicySettings(); g.tunnels = ["Phone-here"]; return g }() }
        _ = await mac.sync.turnOn()
        _ = await phone.sync.turnOn()
        return (mac, phone)
    }

    private func isBlocked(_ d: Device) -> Bool {
        let p = d.saved.effective(d.saved.policies[0])
        return p.killSwitch == true && p.missing?.isEmpty == false
    }

    @Test func aFolderClearedElsewhereSendsNothingDirectly() async {
        let (mac, phone) = await inAFolder(via: true)
        #expect(isBlocked(phone))
        mac.saved.folders[0].tunnels = nil
        await mac.sync.sync()
        await phone.sync.sync()
        #expect(isBlocked(phone))
    }

    @Test(arguments: [true, false]) func aFolderRenamedWhereItIsBlockedStaysBlocked(via: Bool) async {
        let (mac, phone) = await inAFolder(via: via)
        #expect(isBlocked(phone))
        phone.saved.folders[0].name = "G"
        phone.saved.policies[0].folder = "G"
        await phone.sync.sync()
        #expect(isBlocked(phone))
        await mac.sync.sync()
        await phone.sync.sync()
        #expect(isBlocked(phone) && mac.saved.folders[0].name == "G" && mac.saved.folders[0].tunnels == ["Home-here"])
    }

    /// The phone's own Home stands for the Mac's, which is in iCloud.
    @Test func aRenamedFolderKeepsTheTunnelInICloud() async {
        let cloud = MemoryCloud(), mac = Device(cloud), phone = Device(cloud)
        phone.saved.tunnels[0].conf = "other"
        mac.add("One", tunnels: [])
        mac.saved.policies[0].folder = "F"
        mac.saved.folders = [Folder(name: "F")]
        mac.saved.folders[0].tunnels = ["Home-here"]
        _ = await mac.sync.turnOn()
        await mac.share()
        _ = await phone.sync.turnOn()
        #expect(phone.saved.folders[0].tunnels == ["Home-here"])
        phone.saved.folders[0].name = "G"
        phone.saved.policies[0].folder = "G"
        await phone.sync.sync()
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(mac.saved.folders.map(\.name) == ["G"] && mac.saved.folders[0].tunnels == ["Home-here"])
        mac.saved.folders[0].tunnels = nil
        await mac.sync.sync()
        await phone.sync.sync()
        #expect((phone.saved.folders[0].tunnels ?? []).isEmpty)
    }

    @Test func aFolderRenamedHereKeepsItsOwnTunnel() async {
        let (mac, phone) = await inAFolder(via: false)
        mac.saved.folders[0].name = "G"
        mac.saved.policies[0].folder = "G"
        for _ in 0..<2 {
            await mac.sync.sync()
            await phone.sync.sync()
        }
        #expect(mac.saved.folders[0].tunnels == ["Home-here"] && isBlocked(phone))
    }

    /// Each deletes its own tunnel before it hears of the other.
    @Test func bothDeleteTheirsAndStayBlocked() async {
        let (mac, phone) = await inAFolder(via: false)
        phone.saved.folders[0].tunnels = ["Phone-here"]
        phone.saved.tidyMissing(since: phone.saved)
        await phone.sync.sync()
        await mac.sync.sync()
        for d in [mac, phone] {
            d.saved.tunnels.append(Tunnel(id: "g", name: "Global", type: TunnelType.wireGuard, conf: "g"))
            var g = PolicySettings()
            g.tunnels = ["g"]
            d.saved.global = g
            d.sync.delete(d.saved.tunnels[0], from: &d.saved)
        }
        mac.saved.folders[0].leak = { var l = Leak(); l.blockQUIC = true; return l }()
        await mac.sync.sync()
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(isBlocked(mac) && isBlocked(phone))
    }

    @Test func aChosenTunnelIsNotForgottenByARestart() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let cloud = MemoryCloud(), safe = MemorySafe()
        let mac = Device(cloud, tunnels: ["A", "B"], safe: safe, file: file)
        _ = await mac.sync.turnOn()
        await mac.share()
        await mac.sync.leaveTunnels(removing: true)
        await mac.sync.addTunnels()
        mac.ready = .no("offline")
        await mac.sync.setSaved("A-here", true)
        await mac.sync.onDisk()
        let again = Device(cloud, tunnels: ["A", "B"], safe: safe, file: file)
        again.saved = mac.saved
        await again.sync.sync()
        #expect(try await inICloud(cloud) == ["A"] && again.sync.isSaved("A-here") && !again.sync.isSaved("B-here"))
    }

    /// A Mac and a phone that share Home and Work, with the policy One.
    private func sharing(_ cloud: MemoryCloud) async -> (mac: Device, phone: Device) {
        let safe = MemorySafe(), mac = Device(cloud, tunnels: ["Home", "Work"], safe: safe), phone = Device(cloud, tunnels: ["Home", "Work"], safe: safe)
        for d in [mac, phone] { d.saved.tunnels[1].conf = "work" }
        mac.add("One")
        _ = await mac.sync.turnOn()
        await mac.share()
        _ = await phone.sync.turnOn()
        await phone.sync.addTunnels()
        return (mac, phone)
    }

    @Test func eachDeviceChoosesTheTunnelsOfAPolicy() async throws {
        let cloud = MemoryCloud(), (mac, phone) = await sharing(cloud), uid = try #require(mac.saved.policies[0].uid)
        #expect(phone.saved.policies[0].tunnels == ["Home-here"])
        await mac.sync.setTunnelsShared(of: uid, .own)
        await phone.sync.sync()
        #expect(mac.sync.tunnelsShared(of: uid) == .own && phone.sync.tunnelsShared(of: uid) == .own)
        // Each keeps what it has, and none hears of the other's choice.
        #expect([mac, phone].allSatisfy { $0.saved.policies[0].tunnels == ["Home-here"] && $0.saved.policies[0].missing == nil })
        phone.saved.policies[0].tunnels = ["Work-here"]
        phone.saved.policies[0].domains = ["a.example"]
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(mac.saved.policies[0].tunnels == ["Home-here"] && mac.saved.policies[0].domains == ["a.example"])
        let doc = try #require(await cloud.read()).data
        #expect(try SyncDoc.read(doc).policies[0].texts("tunnels").isEmpty)
        // A device that has none yet is blocked until one is chosen.
        let pad = Device(cloud, tunnels: [])
        _ = await pad.sync.turnOn()
        #expect(pad.saved.policies[0].missing == [.elsewhere] && pad.sync.tunnelsShared(of: uid) == .own)
        // Together again: the others take over this one's.
        await phone.sync.setTunnelsShared(of: uid, .saved)
        await mac.sync.sync()
        #expect(mac.sync.tunnelsShared(of: uid) == .saved && mac.saved.policies.map(\.tunnels) == [["Work-here"]])
        let writes = await cloud.written
        for d in [phone, mac, phone] { await d.sync.sync() }
        #expect(await cloud.written == writes)
        #expect(phone.saved.policies.map(\.tunnels) == [["Work-here"]] && mac.sync.notes.isEmpty && phone.sync.notes.isEmpty)
    }

    @Test func aPolicySwitchedOffline() async throws {
        let cloud = MemoryCloud(), (mac, phone) = await sharing(cloud), uid = try #require(mac.saved.policies[0].uid)
        phone.ready = .no("offline")
        await phone.sync.setTunnelsShared(of: uid, .own)
        #expect(phone.sync.tunnelsShared(of: uid) == .own)
        // Meanwhile the other one chooses another tunnel for all.
        mac.saved.policies[0].tunnels = ["Work-here"]
        await mac.sync.sync()
        phone.ready = .yes
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(phone.saved.policies.map(\.tunnels) == [["Home-here"]] && mac.saved.policies.map(\.tunnels) == [["Work-here"]])
        #expect(mac.sync.tunnelsShared(of: uid) == .own && phone.sync.tunnelsShared(of: uid) == .own)
    }

    /// The Default page has a tunnel; the Mac follows it from now on.
    @Test func aDeviceWithoutATunnelStaysBlockedWhateverOthersChoose() async throws {
        let cloud = MemoryCloud(), (mac, phone) = await sharing(cloud), uid = try #require(mac.saved.policies[0].uid)
        mac.saved.global = { var g = PolicySettings(); g.tunnels = ["Work-here"]; return g }()
        await mac.sync.setTunnelsShared(of: uid, .own)
        await phone.sync.sync()
        phone.sync.delete(phone.saved.tunnels[0], from: &phone.saved)
        await phone.sync.sync()
        #expect(isBlocked(phone))
        mac.saved.policies[0].tunnels = []
        for d in [mac, phone, mac, phone] { await d.sync.sync() }
        #expect(isBlocked(phone) && mac.saved.policies[0].missing == nil)
        // Taken away by the person, it stays away.
        phone.saved.policies[0].missing = nil
        for d in [phone, mac, phone] { await d.sync.sync() }
        #expect(phone.saved.policies[0].missing == nil && phone.saved.effective(phone.saved.policies[0]).tunnels == ["Work-here"])
    }

    /// Also where the tunnels are only matched by name.
    @Test(arguments: [true, false]) func sharedAgainTheOthersFollow(withTunnels: Bool) async throws {
        let cloud = MemoryCloud(), (mac, phone) = await sharing(cloud), uid = try #require(mac.saved.policies[0].uid)
        if !withTunnels { await phone.sync.leaveTunnels(removing: false) }
        await mac.sync.setTunnelsShared(of: uid, .own)
        await phone.sync.sync()
        mac.saved.policies[0].tunnels = ["Work-here"]
        await mac.sync.setTunnelsShared(of: uid, .saved)
        for d in [phone, mac, phone] { await d.sync.sync() }
        #expect(phone.saved.policies.map(\.tunnels) == [["Work-here"]] && mac.saved.policies.map(\.tunnels) == [["Work-here"]])
        // With none, the policy goes the way of its folder everywhere.
        await mac.sync.setTunnelsShared(of: uid, .own)
        await phone.sync.sync()
        mac.saved.global = { var g = PolicySettings(); g.tunnels = ["Home-here"]; return g }()
        mac.saved.policies[0].tunnels = []
        await mac.sync.setTunnelsShared(of: uid, .saved)
        for d in [phone, mac, phone] { await d.sync.sync() }
        for d in [mac, phone] {
            #expect(d.saved.policies.map(\.tunnels) == [[]] && d.saved.effective(d.saved.policies[0]).tunnels == ["Home-here"])
        }
    }

    @Test func switchedBeforeTheFirstRound() async throws {
        let cloud = MemoryCloud(), mac = Device(cloud), phone = Device(cloud)
        for d in [mac, phone] { d.add("One") }
        _ = await mac.sync.turnOn()
        phone.ready = .notYet
        phone.saved.fillUIDs()
        let turning = Task { await phone.sync.turnOn() }
        while !phone.sync.isOn { await Task.yield() }
        try await phone.sync.setTunnelsShared(of: #require(phone.saved.policies[0].uid), .own)
        phone.ready = .yes
        _ = await turning.value
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(phone.names == ["One"] && mac.names == ["One"] && phone.saved.policies[0].tunnels == ["Home-here"])
        #expect(try mac.sync.tunnelsShared(of: #require(mac.saved.policies[0].uid)) == .own && phone.sync.tunnelsShared(of: #require(phone.saved.policies[0].uid)) == .own)
    }

    /// The Default page has a tunnel, which must not take the traffic of a
    /// device that waits for one of its own.
    @Test(arguments: [true, false]) func sharedAgainByABlockedDevice(offline: Bool) async throws {
        let cloud = MemoryCloud(), safe = MemorySafe(), mac = Device(cloud, tunnels: ["Home", "All"], safe: safe)
        let phone = Device(cloud, tunnels: ["All"], safe: safe), pad = Device(cloud, tunnels: ["All"], safe: safe)
        mac.saved.tunnels[1].conf = "all"
        for d in [phone, pad] { d.saved.tunnels[0].conf = "all" }
        mac.add("One")
        mac.saved.global = { var g = PolicySettings(); g.tunnels = ["All-here"]; return g }()
        _ = await mac.sync.turnOn()
        await mac.sync.setSaved("All-here", true)
        for d in [phone, pad] { _ = await d.sync.turnOn() }
        #expect(isBlocked(phone) && isBlocked(pad) && phone.saved.global?.tunnels == ["All-here"])
        let uid = try #require(mac.saved.policies[0].uid)
        // Offline, both turns of the switch come to iCloud as one.
        if offline { pad.ready = .no("offline") }
        await pad.sync.setTunnelsShared(of: uid, .own)
        if !offline { for d in [mac, phone] { await d.sync.sync() } }
        await pad.sync.setTunnelsShared(of: uid, .saved)
        pad.ready = .yes
        for d in [pad, mac, phone, pad, mac, phone] { await d.sync.sync() }
        #expect(isBlocked(phone) && isBlocked(pad) && mac.saved.policies.map(\.tunnels) == [["Home-here"]])
    }

    @Test func sharedAgainByOneThatDeletedItsTunnel() async throws {
        let cloud = MemoryCloud(), (mac, phone) = await sharing(cloud), uid = try #require(mac.saved.policies[0].uid)
        mac.saved.global = { var g = PolicySettings(); g.tunnels = ["Work-here"]; return g }()
        await mac.sync.setTunnelsShared(of: uid, .own)
        await phone.sync.sync()
        mac.sync.delete(mac.saved.tunnels[0], from: &mac.saved)
        await mac.sync.sync()
        #expect(isBlocked(mac))
        await mac.sync.setTunnelsShared(of: uid, .saved)
        for d in [phone, mac, phone] { await d.sync.sync() }
        #expect(isBlocked(mac) && phone.saved.policies.map(\.tunnels) == [["Home-here"]])
    }

    /// Taken out of iCloud meanwhile, a tunnel is the device's own.
    @Test func sharedAgainWithoutATunnelTakenOut() async throws {
        let cloud = MemoryCloud(), (mac, phone) = await sharing(cloud), uid = try #require(mac.saved.policies[0].uid)
        await mac.sync.setTunnelsShared(of: uid, .own)
        await phone.sync.sync()
        await mac.sync.setSaved("Home-here", false)
        await phone.sync.sync()
        mac.saved.policies[0].tunnels = ["Work-here"]
        await mac.sync.setTunnelsShared(of: uid, .saved)
        for d in [phone, mac, phone] { await d.sync.sync() }
        #expect(Set(phone.saved.policies[0].tunnels) == ["Home-here", "Work-here"] && mac.saved.policies[0].tunnels == ["Work-here"])
    }

    /// The one that shares again has only a tunnel that stays on it.
    @Test func sharedAgainWithNoneInICloud() async throws {
        let cloud = MemoryCloud(), (mac, phone) = await sharing(cloud), uid = try #require(mac.saved.policies[0].uid)
        await mac.sync.setTunnelsShared(of: uid, .own)
        await phone.sync.sync()
        mac.saved.tunnels.append(Tunnel(id: "own", name: "Own", type: TunnelType.wireGuard, conf: "own"))
        mac.saved.policies[0].tunnels = ["own"]
        await mac.sync.sync()
        await mac.sync.setTunnelsShared(of: uid, .saved)
        for d in [phone, mac, phone, mac] { await d.sync.sync() }
        #expect(phone.saved.policies.map(\.tunnels) == [["Home-here"]] && mac.saved.policies[0].tunnels.contains("own"))
        #expect(try await inICloud(cloud) == ["Home", "Work"])
    }

    /// Each has a tunnel that is only on it; One uses the Mac's.
    private func apart(_ cloud: MemoryCloud, phone tunnels: [String] = ["Phone"]) async throws -> (mac: Device, phone: Device, uid: String) {
        let safe = MemorySafe(), mac = Device(cloud, tunnels: ["Home", "Mac"], safe: safe), phone = Device(cloud, tunnels: tunnels, safe: safe)
        mac.saved.tunnels[1].conf = "mac"
        for i in phone.saved.tunnels.indices { phone.saved.tunnels[i].conf = "phone" }
        mac.add("One", tunnels: ["Mac-here"])
        _ = await mac.sync.turnOn()
        await mac.sync.setSaved("Home-here", true)
        _ = await phone.sync.turnOn()
        await phone.sync.addTunnels()
        return (mac, phone, try #require(mac.saved.policies[0].uid))
    }

    private func missing(_ d: Device) -> [String] { d.saved.missingTunnels.compactMap(\.name) }

    @Test func aPolicySharesItsWholeList() async throws {
        let cloud = MemoryCloud(), (mac, phone, uid) = try await apart(cloud)
        func format() async throws -> Int { try SyncDoc.read(#require(await cloud.read()).data).format }
        #expect(missing(phone).isEmpty && phone.saved.policies[0].missing == [.elsewhere])
        #expect(try await format() == 3)
        await mac.sync.setTunnelsShared(of: uid, .all)
        await phone.sync.sync()
        #expect(missing(phone) == ["Mac"] && isBlocked(phone) && phone.sync.tunnelsShared(of: uid) == .all)
        // Only its name went there.
        #expect(try await inICloud(cloud) == ["Home"] && !mac.sync.isSaved("Mac-here"))
        #expect(try await format() == 4)
        // One of the phone's own shows on the Mac.
        phone.saved.policies[0].tunnels = ["Phone-here"]
        for d in [phone, mac] { await d.sync.sync() }
        #expect(mac.saved.policies[0].tunnels == ["Mac-here"] && missing(mac) == ["Phone"])
        // Taken out on one device it is gone on both, whoever edits next.
        phone.saved.policies[0].missing = nil
        for d in [phone, mac] { await d.sync.sync() }
        #expect(mac.saved.policies[0].tunnels.isEmpty && missing(mac) == ["Phone"] && isBlocked(mac))
        for (i, d) in [mac, phone, mac, phone].enumerated() {
            d.saved.policies[0].domains = ["\(i).example"]
            for d in [d, mac, phone] { await d.sync.sync() }
        }
        #expect(phone.saved.policies[0].tunnels == ["Phone-here"] && missing(phone).isEmpty)
        #expect(mac.saved.policies[0].tunnels.isEmpty && missing(mac) == ["Phone"] && isBlocked(mac))
        let writes = await cloud.written
        for d in [mac, phone] { await d.sync.sync() }
        #expect(await cloud.written == writes && mac.sync.notes.isEmpty && phone.sync.notes.isEmpty)
    }

    /// With a yes the keys go along, in the same round.
    @Test func theWholeListWithItsKeys() async throws {
        let cloud = MemoryCloud(), (mac, phone, uid) = try await apart(cloud), writes = await cloud.written
        await mac.sync.setTunnelsShared(of: uid, .all, saving: ["Mac-here"])
        #expect(await cloud.written == writes + 1)
        await phone.sync.sync()
        #expect(try await inICloud(cloud) == ["Home", "Mac"] && mac.sync.isSaved("Mac-here"))
        let new = try #require(phone.saved.tunnels.first { $0.name == "Mac" })
        #expect(phone.saved.policies[0].tunnels == [new.id] && phone.saved.policies[0].missing == nil && new.conf == "mac")
        // Later a yes brings one that was only named.
        phone.saved.policies[0].tunnels.append("Phone-here")
        for d in [phone, mac] { await d.sync.sync() }
        #expect(missing(mac) == ["Phone"])
        await phone.sync.saveInICloud(["Phone-here"])
        await mac.sync.sync()
        #expect(missing(mac).isEmpty && mac.saved.policies[0].tunnels.count == 2)
        // Out of iCloud again, it is still the policy's.
        await mac.sync.setSaved("Mac-here", false)
        for d in [phone, mac] { await d.sync.sync() }
        for d in [mac, phone] { #expect(d.saved.policies[0].tunnels.count == 2 && missing(d).isEmpty) }
    }

    /// Everyone keeps what it has when less is shared, and nobody hears of
    /// what is only on another device.
    @Test(arguments: [PolicyTunnels.saved, .own]) func lessIsSharedAgain(_ less: PolicyTunnels) async throws {
        let cloud = MemoryCloud(), (mac, phone, uid) = try await apart(cloud)
        await mac.sync.setTunnelsShared(of: uid, .all)
        await phone.sync.sync()
        phone.saved.policies[0].tunnels = ["Phone-here"]
        for d in [phone, mac] { await d.sync.sync() }
        await mac.sync.setTunnelsShared(of: uid, less)
        for d in [phone, mac, phone] { await d.sync.sync() }
        #expect(mac.saved.policies[0].tunnels == ["Mac-here"] && phone.saved.policies[0].tunnels == ["Phone-here"])
        #expect([mac, phone].allSatisfy { $0.saved.policies[0].missing == nil && $0.sync.tunnelsShared(of: uid) == less })
        let doc = try SyncDoc.read(#require(await cloud.read()).data)
        #expect(!doc.tunnels.values.contains { ["Mac", "Phone"].contains($0.name) } && doc.format == 3)
        // All again: the others take over this one's list.
        await phone.sync.setTunnelsShared(of: uid, .all)
        for d in [mac, phone, mac] { await d.sync.sync() }
        #expect(mac.saved.policies[0].tunnels.isEmpty && missing(mac) == ["Phone"] && phone.saved.policies[0].tunnels == ["Phone-here"])
        #expect(isBlocked(mac) && mac.saved.policies.count == 1)
    }

    /// The Default page has a tunnel, which must not take the traffic.
    @Test func aWholeListFromABlockedDevice() async throws {
        let cloud = MemoryCloud(), (mac, phone, uid) = try await apart(cloud, phone: [])
        mac.saved.global = { var g = PolicySettings(); g.tunnels = ["Home-here"]; return g }()
        for d in [mac, phone] { await d.sync.sync() }
        #expect(isBlocked(phone))
        await phone.sync.setTunnelsShared(of: uid, .all)
        #expect(isBlocked(phone))
        for d in [mac, phone, mac] { await d.sync.sync() }
        #expect(mac.saved.policies[0].tunnels == ["Mac-here"] && isBlocked(phone) && missing(phone) == ["Mac"])
        // The Mac deletes it: nobody has a tunnel there, and nobody goes out.
        mac.sync.delete(mac.saved.tunnels[1], from: &mac.saved)
        for d in [mac, phone, mac] { await d.sync.sync() }
        #expect(isBlocked(mac) && isBlocked(phone))
    }

    /// Two choices before they hear of each other: the first one holds.
    @Test func chosenOnTwoDevices() async throws {
        let cloud = MemoryCloud(), (mac, phone, uid) = try await apart(cloud)
        phone.ready = .no("offline")
        await phone.sync.setTunnelsShared(of: uid, .own)
        await mac.sync.setTunnelsShared(of: uid, .all)
        phone.ready = .yes
        for d in [phone, mac, phone] { await d.sync.sync() }
        for d in [mac, phone] { #expect(d.sync.tunnelsShared(of: uid) == .all && d.saved.policies.count == 1) }
        #expect(mac.saved.policies[0].tunnels == ["Mac-here"] && isBlocked(phone))
    }

    /// The Mac does not look into iCloud's tunnels any more.
    @Test(arguments: [true, false]) func lessIsSharedWhileTheOtherKeepsNone(closed: Bool) async throws {
        let cloud = MemoryCloud(), (mac, phone, uid) = try await apart(cloud)
        mac.saved.global = { var g = PolicySettings(); g.tunnels = ["Home-here"]; return g }()
        await mac.sync.setTunnelsShared(of: uid, .all)
        await phone.sync.sync()
        phone.saved.policies[0].tunnels = ["Phone-here"]
        for d in [phone, mac] { await d.sync.sync() }
        if closed { await mac.sync.leaveTunnels(removing: false) }
        await phone.sync.setTunnelsShared(of: uid, .saved)
        phone.saved.policies[0].tunnels = []
        for d in [phone, mac] { await d.sync.sync() }
        #expect(mac.saved.policies[0].tunnels == ["Mac-here"])
    }

    /// Two made the same policy; in iCloud it shares its whole list.
    @Test(arguments: [["Work-here"], ["Home-here"], []]) func aTwinWithAnotherListStays(_ tunnels: [String]) async throws {
        let cloud = MemoryCloud(), mac = Device(cloud, tunnels: ["Home", "Work"]), phone = Device(cloud, tunnels: ["Home", "Work"])
        mac.add("One", tunnels: tunnels)
        phone.add("One", tunnels: ["Work-here"])
        _ = await mac.sync.turnOn()
        await mac.sync.setTunnelsShared(of: try #require(mac.saved.policies[0].uid), .all)
        _ = await phone.sync.turnOn()
        #expect(phone.saved.policies.contains { $0.tunnels == ["Work-here"] })
        #expect(phone.saved.policies.count == (tunnels == ["Work-here"] ? 1 : 2))
    }

    @Test func anEditThatLeavesNoWayStaysBlocked() throws {
        var old = ClientConfig()
        old.profileSwitches = true
        old.routers = [RouterLink(key: "r1"), RouterLink(key: "r2")]
        old.policies = [Policy(id: 1, name: "One")]
        old.policies[0].awayAction = .via
        old.policies[0].via = "r2"
        old.policies[0].missing = [Missing(kind: Missing.choice)]
        var new = old
        new.policies[0].atRouters = ["r1": Place(action: .block)]
        new.tidyMissing(since: old)
        #expect(new.effective(new.policies[0]).killSwitch == true)
        // Taking the missing tunnel out leaves none either, also a folder's.
        old.policies[0].missing = nil
        old.global = PolicySettings()
        old.global?.missing = [Missing(kind: Missing.tunnel, id: "t")]
        new = old
        new.global = nil
        new.tidyMissing(since: old)
        #expect(new.policies[0].missing?.map(\.kind) == [Missing.choice])
        new.policies[0].viaFallback = "block"
        var last = new
        last.policies[0].domains = ["a.example"]
        last.tidyMissing(since: new)
        #expect(last.policies[0].missing == nil)
    }

    @Test func aTunnelChosenDuringARoundStays() async throws {
        let cloud = MemoryCloud()
        let mac = Device(cloud, tunnels: ["A", "B", "C"]), phone = Device(cloud, tunnels: ["A", "C", "X"])
        mac.add("One", tunnels: ["A-here", "B-here", "C-here"])
        _ = await mac.sync.turnOn()
        await mac.share()
        _ = await phone.sync.turnOn()
        let lacks = try #require(phone.saved.missingTunnels.first)
        mac.add("Two", tunnels: ["B-here"])
        await mac.sync.sync()
        // While the round saves its settings.
        phone.meanwhile = { phone.saved = phone.sync.use("X-here", for: lacks, in: phone.saved) }
        await phone.sync.sync()
        #expect(phone.saved.policies.map(\.tunnels) == [["A-here", "X-here", "C-here"], ["X-here"]])
        #expect(phone.saved.missingTunnels.isEmpty)
        let written = await cloud.written
        await phone.sync.sync()
        #expect(await cloud.written == written)
    }
}

extension PolicySync {
    func share(_ c: ClientConfig) async {
        await addTunnels()
        for t in c.tunnels where !isSaved(t.id) { await setSaved(t.id, true) }
    }
}
