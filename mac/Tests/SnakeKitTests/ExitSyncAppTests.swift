import Foundation
import Testing
@testable import SnakeKit

/// Exits through iCloud, with the app and its helper.
@MainActor
@Suite struct ExitSyncAppTests {
    typealias Device = SyncAppTests.Device

    private func device(_ cloud: MemoryCloud, _ tunnels: String..., safe: MemorySafe) -> Device {
        let d = Device(cloud, tunnels: tunnels, safe: safe)
        d.saved.useExits = true
        return d
    }

    private func add(_ d: Device, _ name: String, exit: String, _ tunnels: String...) {
        if !d.saved.exits.contains(where: { $0.name == exit }) {
            var e = d.saved.newExit(named: exit)
            e.tunnels = tunnels.map { $0 + "-here" }
            d.saved.exits.append(e)
        }
        var p = Policy(id: d.saved.nextPolicyID, name: name)
        p.exit = d.saved.exits.first { $0.name == exit }?.id
        d.saved.policies.append(p)
    }

    /// As a helper does with settings that came in the older words.
    private func makeExits(_ d: Device) { makeExits(&d.saved) }

    private func makeExits(_ c: inout ClientConfig) {
        for i in c.policies.indices where c.policies[i].exit?.isEmpty != false {
            var e = c.newExit(named: "Made here")
            (e.tunnels, e.missing) = (c.policies[i].tunnels, c.policies[i].missing)
            c.exits.append(e)
            c.policies[i].exit = e.id
        }
    }

    private func document(_ cloud: MemoryCloud) async throws -> SyncDoc {
        struct Opener: SyncSafe {
            func open(_ sealed: SealedVault, about: String) -> Data { sealed.data }
            func seal(_ data: Data, with key: String?, about: String) -> SealedVault { SealedVault(key: key ?? "", data: data) }
        }
        return try SyncDoc.open(#require(await cloud.read()).data, with: Opener()).doc
    }

    @Test func exitsAreSharedFromTheFirstRound() async throws {
        let cloud = MemoryCloud(), safe = MemorySafe(), mac = device(cloud, "Home", "Mac", safe: safe), phone = device(cloud, safe: safe)
        add(mac, "One", exit: "Out", "Home")
        #expect(await mac.sync.turnOn() == nil)
        await mac.share()
        await mac.sync.setSaved("Mac-here", false)
        #expect(mac.sync.sharesByExit)
        #expect(try await document(cloud).format == 9)
        #expect(await phone.sync.turnOn() == nil)
        #expect(phone.saved.exits.map(\.name) == ["Out"] && phone.saved.policies[0].exit == phone.saved.exits[0].id)
        #expect(phone.saved.missingTunnels.map(\.name) == ["Home"] && phone.saved.exits[0].holds)
        // One of this device in its place.
        phone.saved.tunnels.append(Tunnel(id: "h", name: "Zuhause", type: TunnelType.wireGuard, conf: "k"))
        phone.saved = phone.sync.use("h", for: phone.saved.missingTunnels[0], in: phone.saved)
        #expect(phone.saved.exits[0].tunnels == ["h"] && phone.saved.missingTunnels.isEmpty)
        let writes = await cloud.written
        for d in [phone, mac] { await d.sync.sync() }
        #expect(await cloud.written == writes && mac.saved.exits[0].tunnels == ["Home-here"])
        // The whole list: asked about a tunnel that is only here.
        let uid = try #require(mac.saved.exits[0].uid)
        await mac.sync.setTunnelsShared(of: uid, .all)
        var new = mac.saved
        new.exits[0].tunnels.append("Mac-here")
        #expect(mac.sync.toAsk(new, since: mac.saved).map(\.name) == ["Mac"])
        mac.saved = new
        for d in [mac, phone] { await d.sync.sync() }
        #expect(phone.sync.tunnelsShared(of: uid) == .all && phone.saved.missingTunnels.map(\.name) == ["Mac"])
        await mac.sync.setTunnelsShared(of: uid, .own)
        for d in [phone, mac] { await d.sync.sync() }
        #expect(phone.saved.exits[0].tunnels == ["h"] && phone.saved.missingTunnels.isEmpty && mac.saved.exits[0].tunnels == ["Home-here", "Mac-here"])
        #expect(mac.sync.notes.isEmpty && phone.sync.notes.isEmpty)
    }

    /// iCloud's copy from before exits is written anew by the first device
    /// that is the same, and the others follow.
    @Test func aCopyFromBeforeExitsIsWrittenAnew() async throws {
        let cloud = MemoryCloud(), safe = MemorySafe(), mac = device(cloud, "Home", safe: safe), phone = device(cloud, "Home", safe: safe)
        for d in [mac, phone] { d.saved.useExits = nil }
        mac.add("One")
        mac.saved.policies[0].killSwitch = true
        _ = await mac.sync.turnOn()
        await mac.share()
        _ = await phone.sync.turnOn()
        await phone.sync.addTunnels()
        #expect(try await !document(cloud).byExits && !phone.sync.sharesByExit)
        for d in [mac, phone] {
            d.saved.useExits = true
            makeExits(d)
            d.saved.exits[0].killSwitch = true
        }
        phone.saved.exits[0].name = "Phone's"
        for d in [mac, phone, mac] { await d.sync.sync() }
        #expect(try await document(cloud).byExits)
        for d in [mac, phone] {
            #expect(d.sync.problem == nil && d.sync.sharesByExit)
            #expect(d.saved.exits.map(\.name) == ["Made here"] && d.saved.exits[0].tunnels == ["Home-here"])
        }
        let writes = await cloud.written
        for d in [phone, mac] { await d.sync.sync() }
        #expect(await cloud.written == writes)
    }

    /// A new device meets a copy from before exits: its helper makes the
    /// exits first, then the copy is written anew.
    @Test func aNewDeviceMeetsAnOlderCopy() async throws {
        let cloud = MemoryCloud(), safe = MemorySafe(), old = device(cloud, "Home", safe: safe), phone = device(cloud, safe: safe)
        old.saved.useExits = nil
        old.add("One")
        _ = await old.sync.turnOn()
        await old.share()
        #expect(await phone.sync.turnOn() == nil)
        #expect(phone.names == ["One"] && phone.saved.policies[0].exit == nil)
        #expect(try await !document(cloud).byExits)
        makeExits(phone)
        await phone.sync.sync()
        #expect(try await document(cloud).byExits)
        #expect(phone.saved.missingTunnels.map(\.name) == ["Home"])
        // The one with the older helper keeps what it has and says why.
        let had = old.saved
        await old.sync.sync()
        #expect(old.saved == had && old.sync.problem == SyncError.noExits.errorDescription)
    }

    /// A rule that an older app reads as something else is never in a copy from
    /// before exits, and nothing that is there gets lost by that.
    @Test(arguments: [true, false]) func newStarsMeetAnOlderCopy(joins: Bool) async throws {
        let cloud = MemoryCloud(), safe = MemorySafe(), old = device(cloud, "Home", safe: safe), phone = device(cloud, "Home", safe: safe)
        for d in [old, phone] { d.saved.useExits = nil }
        old.add("Work")
        _ = await old.sync.turnOn()
        await old.share()
        if !joins {
            _ = await phone.sync.turnOn()
            await phone.sync.addTunnels()
            old.saved.policies[0].killSwitch = true
            await old.sync.sync()
        }
        phone.saved.useExits = true
        phone.helper = { c in
            self.makeExits(&c)
            guard c.olderWords == true else { return }
            for p in c.policies where p.name == "Work" {
                if let i = c.exits.firstIndex(where: { $0.id == p.exit }) { c.exits[i].killSwitch = p.killSwitch == true }
            }
        }
        makeExits(phone)
        add(phone, "Mine", exit: "Out", "Home")
        phone.saved.policies[phone.saved.policies.count - 1].mitm = ["*"]
        if joins { _ = await phone.sync.turnOn() } else { await phone.sync.sync() }
        let now = try await document(cloud)
        #expect(now.format == 10 && now.policies.count == 2 && phone.sync.problem == nil)
        let work = try #require(phone.saved.policies.first { $0.name == "Work" }), exit = try #require(phone.saved.exits.first { $0.id == work.exit })
        #expect(exit.name.hasPrefix("Made here") && exit.killSwitch == !joins)
        #expect(exit.tunnels == ["Home-here"] || exit.missing?.count == 1)
        #expect(now.exits.contains { $0.text("uid") == exit.uid && $0["kill_switch"] == (joins ? nil : .bool(true)) })
        #expect(phone.saved.policies.first { $0.name == "Mine" }?.mitm == ["*"])
    }

    /// How a policy's tunnels are shared stays, too, when that policy itself has
    /// such a rule and other changes come at the same time.
    @Test(arguments: [PolicyTunnels.own, .saved, .all], ["*", "x.example"]) func newStarsKeepTheSharing(shared: PolicyTunnels, line: String) async throws {
        let cloud = MemoryCloud(), safe = MemorySafe(), old = device(cloud, "Home", safe: safe), phone = device(cloud, "Phone", safe: safe)
        for d in [old, phone] { d.saved.useExits = nil }
        old.add("Work")
        _ = await old.sync.turnOn()
        await old.share()
        _ = await phone.sync.turnOn()
        await phone.sync.addTunnels()
        await old.sync.setTunnelsShared(of: try #require(old.saved.policies[0].uid), shared)
        for d in [old, phone] { await d.sync.sync() }
        if shared == .own {
            phone.saved.policies[0].tunnels = ["Phone-here"]
            for d in [phone, old] { await d.sync.sync() }
        }
        for d in [old, phone] { d.saved.useExits = true }
        for d in [old, phone] { makeExits(d) }
        phone.saved.policies[0].mitm = [line, "own.example"]
        old.saved.policies[0].mitm = ["added.example"]
        old.saved.policies[0].domains = ["a.example"]
        phone.saved.policies[0].name = "Work 2"
        for d in [phone, old, phone, old] { await d.sync.sync() }
        let now = try await document(cloud)
        #expect(now.format == (line == "*" ? 10 : 9) && old.sync.problem == nil && phone.sync.problem == nil)
        #expect(now.shares.values.map { $0 } == (shared == .saved ? [] : [shared]))
        let there = try #require(old.saved.policies.first), here = try #require(phone.saved.policies.first)
        #expect(there.name == "Work 2" && here.domains == ["a.example"] && here.mitm.contains(line))
        #expect(old.saved.exits.first { $0.id == there.exit }?.tunnels == ["Home-here"])
        if shared == .own { #expect(phone.saved.exits.first { $0.id == here.exit }?.tunnels == ["Phone-here"]) }
    }

    /// While iCloud's copy is from before exits, such a rule meets what another
    /// device changed as any other rule does.
    @Test(arguments: [true, false]) func newStarsMeetChanges(older: Bool) async throws {
        func pair(_ line: String, theirs: (inout ClientConfig) -> Void, mine: (inout ClientConfig) -> Void = { _ in }) async throws -> ClientConfig {
            let cloud = MemoryCloud(), safe = MemorySafe(), old = device(cloud, "Home", safe: safe), phone = device(cloud, "Home", safe: safe)
            if older { for d in [old, phone] { d.saved.useExits = nil } }
            old.add("Work")
            if !older { makeExits(old) }
            (old.saved.policies[0].domains, old.saved.policies[0].mitm, old.saved.policies[0].mitmLists) = (["a.example"], ["bank.example"], ["M"])
            old.saved.mitmLists = [MITMList(name: "M", lines: ["m.example"])]
            _ = await old.sync.turnOn()
            await old.share()
            _ = await phone.sync.turnOn()
            await phone.sync.addTunnels()
            phone.saved.policies[0].useMITM()
            for d in [phone, old] { await d.sync.sync() }
            theirs(&old.saved)
            await old.sync.sync()
            if older {
                phone.saved.useExits = true
                phone.helper = { self.makeExits(&$0) }
                makeExits(phone)
            }
            phone.saved.policies[0].mitm.insert(line, at: 0)
            mine(&phone.saved)
            await phone.sync.sync()
            #expect(phone.sync.problem == nil)
            #expect(try await document(cloud).byExits)
            return phone.saved
        }
        // It would open another site: that needs a yes.
        let more = try await pair("*") { $0.policies[0].domains.append("new.example") }
        #expect(more.policies[0].domains.count == 2 && more.policies[0].mitm == ["*", "bank.example"] && more.policies[0].mitmHeld == true)
        for line in ["*", "x.example"] {
            let renamed = try await pair(line) { $0.mitmLists[0].name = "M2"; $0.policies[0].mitmLists = ["M2"] } mine: { $0.mitmLists[0].lines.append(line) }
            #expect(renamed.mitmLists.contains { $0.lines == ["m.example", line] })
            let gone = try await pair(line) { $0.policies.removeAll() }
            #expect(gone.policies.first?.mitm == [line, "bank.example"])
        }
        // As with another rule, both versions stay.
        let (star, plain) = (try await pair("*") { $0.policies[0].mitm = [] }, try await pair("x.example") { $0.policies[0].mitm = [] })
        #expect(star.policies.map(\.mitm) == plain.policies.map { $0.mitm.map { $0 == "x.example" ? "*" : $0 } })
        #expect(star.policies.map(\.mitmHeld) == plain.policies.map(\.mitmHeld))
    }

    @Test func whichPoliciesAreOnAndTheExits() async throws {
        let cloud = MemoryCloud(), safe = MemorySafe(), mac = device(cloud, "Home", safe: safe), phone = device(cloud, "Home", safe: safe)
        add(mac, "One", exit: "Out", "Home")
        _ = await mac.sync.turnOn()
        await mac.share()
        _ = await phone.sync.turnOn()
        await phone.sync.keepSwitches()
        add(mac, "Two", exit: "Second", "Home")
        for d in [mac, phone] { await d.sync.sync() }
        #expect(phone.saved.exits.map(\.name) == ["Out", "Second"] && phone.saved.policies.map(\.enabled) == [true, false])
        phone.saved.policies[1].exit = Exit.blockID
        phone.saved.removeExit(id: phone.saved.exits[1].id, for: Exit.blockID)
        for d in [phone, mac] { await d.sync.sync() }
        #expect(mac.saved.exits.map(\.name) == ["Out"] && mac.saved.policies[1].exit == Exit.blockID && mac.saved.policies[1].enabled)
    }

    /// Only the format is in the open, and without the key nothing changes.
    @Test func theWholeDocumentIsSealed() async throws {
        let cloud = MemoryCloud(), safe = MemorySafe(), mac = device(cloud, "Home", safe: safe), phone = device(cloud, "Phone", safe: MemorySafe())
        add(mac, "One", exit: "Out", "Home")
        _ = await mac.sync.turnOn()
        let data = try #require(await cloud.read()).data
        let outside = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(outside.keys) == ["format", "sealed"] && outside["format"] as? Int == 9)
        #expect(throws: SyncError.unreadable) { try SyncDoc.open(Data(#"{"format":9,"policies":[]}"#.utf8), with: safe) }
        #expect(throws: SyncError.newerApp) { try SyncDoc.open(Data(#"{"format":12}"#.utf8), with: safe) }
        add(phone, "Two", exit: "Way", "Phone")
        let writes = await cloud.written
        #expect(await phone.sync.turnOn() == nil)
        #expect(phone.sync.isOn && phone.sync.isLocked && phone.sync.problem != nil && phone.names == ["Two"])
        #expect(await cloud.written == writes)
        try await opened(mac, phone, cloud, safe)
    }

    private func opened(_ mac: Device, _ phone: Device, _ cloud: MemoryCloud, _ safe: MemorySafe) async throws {
        // Without the key it starts over: the Mac loses nothing by that.
        await phone.sync.startOver()
        #expect(!phone.sync.isLocked && phone.sync.problem == nil && phone.names == ["Two"])
        await mac.sync.sync()
        #expect(mac.sync.isLocked && mac.names == ["One"])
        safe.keys.insert(try key(await cloud.read()?.data))
        await mac.sync.sync()
        #expect(!mac.sync.isLocked && Set(mac.names) == ["One", "Two"])
        await phone.sync.sync()
        #expect(Set(phone.names) == ["One", "Two"] && Set(phone.saved.exits.map(\.name)) == Set(mac.saved.exits.map(\.name)))
        let writes = await cloud.written
        for d in [mac, phone] { await d.sync.sync() }
        #expect(await cloud.written == writes)
    }

    private func key(_ data: Data?) throws -> String {
        let outside = try JSONSerialization.jsonObject(with: #require(data)) as? [String: Any]
        return try #require((outside?["sealed"] as? [String: Any])?["key"] as? String)
    }

    /// One that starts over from an older state deletes nothing elsewhere.
    @Test func startingOverDeletesNothing() async throws {
        let cloud = MemoryCloud(), macs = MemorySafe(), phones = MemorySafe()
        let mac = device(cloud, "Home", safe: macs), phone = device(cloud, "Home", safe: phones)
        add(mac, "One", exit: "Out", "Home")
        _ = await mac.sync.turnOn()
        phones.keys = macs.keys
        _ = await phone.sync.turnOn()
        add(mac, "Two", exit: "Second", "Home")
        await mac.sync.sync()
        phones.keys = []
        await phone.sync.sync()
        #expect(phone.sync.isLocked && phone.names == ["One"])
        await phone.sync.startOver()
        macs.keys.formUnion(phones.keys)
        for d in [mac, phone, mac] { await d.sync.sync() }
        for d in [mac, phone] { #expect(d.names.sorted() == ["One", "Two"] && d.saved.exits.map(\.name).sorted() == ["Out", "Second"] && d.sync.notes.isEmpty) }
    }
}
