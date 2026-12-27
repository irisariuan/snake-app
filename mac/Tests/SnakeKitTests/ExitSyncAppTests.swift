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
    private func makeExits(_ d: Device) {
        for i in d.saved.policies.indices where d.saved.policies[i].exit?.isEmpty != false {
            var e = d.saved.newExit(named: "Made here")
            (e.tunnels, e.missing) = (d.saved.policies[i].tunnels, d.saved.policies[i].missing)
            d.saved.exits.append(e)
            d.saved.policies[i].exit = e.id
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
        #expect(throws: SyncError.newerApp) { try SyncDoc.open(Data(#"{"format":10}"#.utf8), with: safe) }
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
