import Foundation
import Testing
@testable import SnakeKit

/// The tunnels in the shared document.
@MainActor
@Suite struct SyncVaultTests {
    typealias Device = SyncAppTests.Device

    private func tunnel(_ d: Device, _ name: String) -> Tunnel? { d.saved.tunnels.first { $0.name == name } }

    private func vault(_ cloud: MemoryCloud) async throws -> SyncVault? {
        try await cloud.read().flatMap { try SyncDoc.read($0.data).vault }.flatMap { $0 == .removed ? nil : $0 }.map { try SyncVault.read($0.data) }
    }

    /// A Mac with two tunnels, and a phone without any.
    private func pair(_ cloud: MemoryCloud, _ safe: MemorySafe = MemorySafe()) async -> (Device, Device) {
        let mac = Device(cloud, tunnels: ["Home", "Spare"], safe: safe), phone = Device(cloud, tunnels: [], safe: safe)
        mac.saved.tunnels[0].username = "me"
        mac.saved.tunnels[0].password = "pw"
        mac.add("One")
        _ = await mac.sync.turnOn()
        _ = await phone.sync.turnOn()
        return (mac, phone)
    }

    @Test func nothingSecretWithoutTheSwitch() async throws {
        let cloud = MemoryCloud()
        let (_, phone) = await pair(cloud)
        let text = String(decoding: try #require(await cloud.read()).data, as: UTF8.self)
        #expect(!text.contains("secret") && !text.contains("pw") && !text.contains("vault"))
        #expect(phone.saved.tunnels.isEmpty && phone.saved.policies[0].missing == [.elsewhere])
    }

    @Test func theTunnelsArrive() async throws {
        let cloud = MemoryCloud()
        let (mac, phone) = await pair(cloud)
        await mac.share()
        // The phone has no such switch on: it hands them on.
        phone.add("Two", tunnels: [])
        phone.saved.policies[1].action = "block"
        await phone.sync.sync()
        #expect(phone.saved.tunnels.isEmpty)
        #expect(try await vault(cloud)?.tunnels.count == 2)
        await phone.share()
        #expect(phone.sync.tunnelProblem == nil)
        #expect(Set(phone.saved.tunnels.map(\.name)) == ["Home", "Spare"])
        let home = try #require(tunnel(phone, "Home"))
        #expect(home.conf == "secret" && home.username == "me" && home.password == "pw")
        #expect(phone.saved.missingTunnels.isEmpty && phone.saved.policies[0].tunnels == [home.id])
        // Then all is quiet.
        await mac.sync.sync()
        let (writes, saves) = (await cloud.written, mac.saves + phone.saves)
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(await cloud.written == writes && mac.saves + phone.saves == saves)
    }

    @Test func changesGoBothWays() async throws {
        let cloud = MemoryCloud()
        let (mac, phone) = await pair(cloud)
        await mac.share()
        await phone.share()
        phone.saved.tunnels[0].enabled = false
        let name = phone.saved.tunnels[0].name, i = try #require(mac.saved.tunnels.firstIndex { $0.name == name })
        phone.saved.tunnels[0].conf = "new"
        mac.saved.tunnels[i].name = "Renamed"
        await phone.sync.sync()
        await mac.sync.sync()
        await phone.sync.sync()
        #expect(mac.saved.tunnels[i].conf == "new" && mac.saved.tunnels[i].name == "Renamed")
        #expect(phone.saved.tunnels[0].conf == "new" && phone.saved.tunnels[0].name == "Renamed")
        // Each device switches its own on and off.
        #expect(mac.saved.tunnels[i].enabled && !phone.saved.tunnels[0].enabled)
        // Both changed how it connects: iCloud's, and the person hears of it.
        phone.saved.tunnels[0].conf = "phone"
        mac.saved.tunnels[i].conf = "mac"
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(mac.saved.tunnels[i].conf == "phone")
        #expect(mac.sync.notes.map(\.what) == [.tunnel(name: "Renamed")])
    }

    @Test func aDeviceKeepsItsOwnTunnel() async throws {
        let cloud = MemoryCloud(), safe = MemorySafe()
        let mac = Device(cloud, tunnels: ["Home"], safe: safe), phone = Device(cloud, tunnels: ["Home"], safe: safe)
        phone.saved.tunnels[0].conf = "phone's key"
        mac.add("One")
        for d in [mac, phone] {
            _ = await d.sync.turnOn()
            if d === mac { await d.share() } else { await d.sync.addTunnels() }
        }
        phone.saved.tunnels[0].conf = "phone's new key"
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(mac.saved.tunnels.map(\.conf) == ["secret"] && phone.saved.tunnels.map(\.conf) == ["phone's new key"])
        // Deleted, the one from iCloud does not come in its place.
        phone.sync.delete(phone.saved.tunnels[0], from: &phone.saved)
        await phone.sync.sync()
        #expect(phone.saved.tunnels.isEmpty && phone.saved.missingTunnels.count == 1)
        await mac.sync.sync()
        #expect(mac.saved.policies[0].tunnels == ["Home-here"])
    }

    @Test func aDeletedTunnelLeavesICloudOnly() async throws {
        let cloud = MemoryCloud()
        let (mac, phone) = await pair(cloud)
        await mac.share()
        await phone.share()
        phone.sync.delete(try #require(tunnel(phone, "Home")), from: &phone.saved)
        await phone.sync.sync()
        #expect(phone.saved.tunnels.map(\.name) == ["Spare"])
        #expect(phone.saved.policies[0].missing == [.elsewhere])
        #expect(try await vault(cloud)?.tunnels.count == 1)
        await mac.sync.sync()
        #expect(tunnel(mac, "Home")?.conf == "secret" && mac.saved.policies[0].tunnels == ["Home-here"])
        await phone.sync.sync()
        #expect(phone.saved.tunnels.count == 1)
        #expect(try await vault(cloud)?.tunnels.count == 1)
        // Added again on the phone it is shared again; the Mac has its own.
        phone.saved.tunnels.append(Tunnel(id: "again", name: "Home", type: TunnelType.wireGuard, conf: "again"))
        phone.saved.policies[0].tunnels = ["again"]
        await phone.sync.sync()
        #expect(try await vault(cloud)?.tunnels.count == 1)
        await phone.share()
        await mac.sync.sync()
        #expect(try await vault(cloud)?.tunnels.count == 2)
        #expect(tunnel(mac, "Home")?.conf == "secret" && mac.saved.tunnels.count == 2)
        #expect(phone.saved.policies[0].tunnels == ["again"])
    }

    @Test func theSameTunnelUnderAnotherNameIsOne() async throws {
        let cloud = MemoryCloud(), safe = MemorySafe()
        let mac = Device(cloud, tunnels: ["Home"], safe: safe), phone = Device(cloud, tunnels: ["Phone"], safe: safe)
        mac.add("One")
        for d in [mac, phone, mac] {
            _ = await d.sync.turnOn()
            await d.share()
            await d.sync.sync()
        }
        #expect(mac.saved.tunnels.map(\.name) == ["Home"] && phone.saved.tunnels.map(\.name) == ["Home"])
        #expect(phone.saved.policies[0].tunnels == ["Phone-here"])
    }

    @Test func removingEndsItEverywhere() async throws {
        let cloud = MemoryCloud()
        let (mac, phone) = await pair(cloud)
        await mac.share()
        await phone.share()
        await phone.sync.leaveTunnels(removing: true)
        #expect(try await vault(cloud) == nil)
        await mac.sync.sync()
        #expect(!mac.sync.withTunnels && mac.sync.isOn && mac.sync.notes.map(\.what) == [.tunnelsRemoved])
        #expect(mac.saved.tunnels.count == 2 && phone.saved.tunnels.count == 2)
        #expect(try await vault(cloud) == nil)
        // Again, from the start.
        await mac.share()
        await phone.share()
        #expect(mac.sync.withTunnels && phone.sync.withTunnels && phone.sync.tunnelProblem == nil)
        #expect(mac.saved.tunnels.count == 2 && phone.saved.tunnels.count == 2)
        #expect(try await vault(cloud)?.tunnels.count == 2)
    }

    @Test func withoutTheKeyThePoliciesStillSync() async throws {
        let cloud = MemoryCloud(), safe = MemorySafe(), late = MemorySafe()
        let mac = Device(cloud, tunnels: ["Home"], safe: safe), phone = Device(cloud, tunnels: ["Phone"], safe: late)
        phone.saved.tunnels[0].conf = "other"
        mac.add("One")
        _ = await mac.sync.turnOn()
        await mac.share()
        _ = await phone.sync.turnOn()
        await phone.share()
        #expect(phone.sync.withTunnels && phone.sync.tunnelProblem != nil && phone.sync.problem == nil)
        #expect(phone.names == ["One"] && phone.saved.tunnels.count == 1)
        #expect(try await vault(cloud)?.tunnels.count == 1)
        late.keys = safe.keys
        await phone.sync.sync()
        #expect(phone.sync.tunnelProblem == nil && phone.saved.tunnels.count == 2)
        await mac.sync.sync()
        #expect(mac.saved.tunnels.map(\.name) == ["Home", "Phone"])
    }

    @Test func keysDoNotGoBackAfterICloudWasErased() async throws {
        let cloud = MemoryCloud()
        let (mac, _) = await pair(cloud)
        await mac.share()
        await cloud.erase()
        await mac.sync.sync()
        #expect(!mac.sync.isOn && !mac.sync.withTunnels)
        #expect(await mac.sync.turnOn() == nil)
        #expect(try await vault(cloud) == nil)
        #expect(mac.saved.tunnels.count == 2)
    }

    @Test func anotherAccountGetsNoTunnels() async throws {
        let cloud = MemoryCloud()
        let (mac, _) = await pair(cloud)
        await mac.share()
        await cloud.empty()
        await cloud.set(owner: "another")
        await mac.sync.sync()
        #expect(!mac.sync.isOn && !mac.sync.withTunnels)
        _ = await mac.sync.turnOn()
        #expect(try await vault(cloud) == nil)
    }

    @Test func whatAnOlderAppDoesNotKnowStays() throws {
        var there = SyncVault()
        let t = Tunnel(id: "a", name: "Home", type: TunnelType.wireGuard, conf: "k")
        there.tunnels["r"] = SyncFields(of: t).without(["id"]).merging(["new": .string("x")]) { a, _ in a }
        var mine = t
        mine.name = "Other"
        let r = try VaultRound([mine], links: ["r": "a"], saved: ["a"], state: VaultState(shared: ["r": "a"]), last: there, theirs: there, newID: { "n" })
        #expect(r.vault.tunnels["r"]?["new"] == .string("x") && r.vault.tunnels["r"]?.text("name") == "Other")
    }

    private func both(_ cloud: MemoryCloud, _ a: MemorySafe, _ b: MemorySafe, _ names: [String] = ["Home"]) async -> (Device, Device) {
        let mac = Device(cloud, tunnels: names, safe: a), phone = Device(cloud, tunnels: [], safe: b)
        mac.add("One", tunnels: ["Home-here"])
        _ = await mac.sync.turnOn(); await mac.share()
        b.keys = a.keys
        _ = await phone.sync.turnOn(); await phone.share()
        return (mac, phone)
    }

    @Test func aRoundWithoutTheKeyChangesNothing() async throws {
        let cloud = MemoryCloud(), a = MemorySafe(), b = MemorySafe()
        let (mac, phone) = await both(cloud, a, b)
        #expect(phone.saved.tunnels.map(\.conf) == ["secret"])
        mac.saved.tunnels[0].conf = "NEW"
        await mac.sync.sync()
        b.keys = []
        await phone.sync.sync()
        #expect(phone.sync.tunnelProblem != nil)
        b.keys = a.keys
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(phone.saved.tunnels.map(\.conf) == ["NEW"])
        #expect(mac.saved.tunnels.map(\.conf) == ["NEW"])
        #expect(mac.sync.notes.isEmpty && phone.sync.notes.isEmpty)
    }

    @Test func anotherTunnelChosenForADeletedOne() async throws {
        let cloud = MemoryCloud(), a = MemorySafe(), b = MemorySafe()
        let (mac, phone) = await both(cloud, a, b, ["Home", "Work"])
        phone.saved.tunnels[phone.saved.tunnels.firstIndex { $0.name == "Work" }!].conf = "workkey"
        await phone.sync.sync(); await mac.sync.sync()
        #expect(Set(mac.saved.tunnels.map(\.conf)) == ["secret", "workkey"])
        // Offline, or within three seconds: delete Home, take Work for it.
        phone.sync.delete(phone.saved.tunnels.first { $0.name == "Home" }!, from: &phone.saved)
        let work = phone.saved.tunnels[0].id
        phone.saved = phone.sync.use(work, for: phone.saved.missingTunnels[0], in: phone.saved)
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(mac.saved.tunnels.map(\.name) == ["Home", "Work"] && mac.saved.tunnels.map(\.conf) == ["secret", "workkey"])
        #expect(phone.saved.tunnels.map(\.name) == ["Work"])
    }

    @Test func removingDuringAnUpload() async throws {
        let cloud = HookCloud(), safe = MemorySafe()
        let mac = HookDevice(cloud, safe)
        _ = await mac.sync.turnOn(); await mac.share()
        mac.saved.tunnels[0].conf = "x"
        let s = mac.sync!
        await cloud.set { Task { @MainActor in await s.leaveTunnels(removing: true) }; try? await Task.sleep(for: .milliseconds(100)) }
        await s.sync()
        try await Task.sleep(for: .milliseconds(200))
        await s.sync()
        #expect(!s.withTunnels)
        #expect(try await vault(cloud.inner) == nil)
    }

    @Test func addingDuringAnUpload() async throws {
        let cloud = HookCloud(), safe = MemorySafe()
        let mac = HookDevice(cloud, safe)
        _ = await mac.sync.turnOn()
        mac.saved.tunnels[0].name = "Home 1"
        mac.saved.policies[0].name = "Changed"
        let s = mac.sync!
        await cloud.set { Task { @MainActor in await mac.share() }; try? await Task.sleep(for: .milliseconds(100)) }
        await s.sync()
        try await Task.sleep(for: .milliseconds(200))
        await s.sync()
        #expect(s.withTunnels)
        #expect(try await vault(cloud.inner)?.tunnels.count == 1)
    }

    @Test func offWhileErased() async throws {
        let cloud = MemoryCloud(), a = MemorySafe()
        let (mac, _) = await both(cloud, a, MemorySafe())
        mac.sync.turnOff()
        await cloud.erase()
        _ = await mac.sync.turnOn()
        #expect(try await vault(cloud) == nil)
    }

    @Test func emptiedThenADeviceWithoutTheSwitch() async throws {
        let cloud = MemoryCloud(), a = MemorySafe()
        let mac = Device(cloud, tunnels: ["Home"], safe: a), phone = Device(cloud, tunnels: [], safe: a)
        mac.add("One"); _ = await mac.sync.turnOn(); await mac.share()
        _ = await phone.sync.turnOn()
        await cloud.empty()
        await phone.sync.sync()
        await mac.sync.sync()
        #expect(mac.sync.withTunnels)
        #expect(try await vault(cloud)?.tunnels.count == 1)
    }

    @Test func linkedByChoiceBeforeTheSwitch() async throws {
        let cloud = MemoryCloud(), a = MemorySafe()
        let mac = Device(cloud, tunnels: ["Home"], safe: a), phone = Device(cloud, tunnels: ["Work"], safe: a)
        phone.saved.tunnels[0].conf = "workkey"
        mac.add("One"); _ = await mac.sync.turnOn(); await mac.share()
        _ = await phone.sync.turnOn()
        phone.saved = phone.sync.use("Work-here", for: phone.saved.missingTunnels[0], in: phone.saved)
        await phone.share()
        await mac.sync.sync()
        // The choice stands, and each is a tunnel of its own.
        #expect(phone.saved.tunnels.map(\.name) == ["Work"] && phone.saved.policies[0].tunnels == ["Work-here"])
        #expect(mac.saved.tunnels.map(\.name) == ["Home", "Work"] && mac.saved.policies[0].tunnels == ["Home-here"])
    }

    @Test func offAndOnWithANewKey() async throws {
        let cloud = MemoryCloud(), a = MemorySafe()
        let mac = Device(cloud, tunnels: ["Home"], safe: a)
        mac.add("One"); _ = await mac.sync.turnOn(); await mac.share()
        await mac.sync.leaveTunnels(removing: false)
        mac.saved.tunnels[0].conf = "NEW"
        await mac.share()
        #expect(try await vault(cloud)?.tunnels.values.first?.text("conf") == "NEW")
    }

    /// The other device slept through all of it.
    @Test(arguments: 0..<4) func aStandInIsNotUploadedAsTheOther(_ n: Int) async throws {
        let cloud = MemoryCloud(), a = MemorySafe(), b = MemorySafe()
        let (mac, phone) = await both(cloud, a, b, ["Home", "Work"])
        phone.saved.tunnels[phone.saved.tunnels.firstIndex { $0.name == "Work" }!].conf = "workkey"
        await phone.sync.sync(); await mac.sync.sync()
        await phone.sync.leaveTunnels(removing: true)
        phone.sync.delete(phone.saved.tunnels.first { $0.name == "Home" }!, from: &phone.saved)
        phone.saved.policies[0].tunnels = [phone.saved.tunnels[0].id]
        await phone.share()
        await mac.sync.sync()
        #expect(mac.saved.tunnels.contains { $0.conf == "secret" })
    }

    /// One device is on again without tunnels; the other had not heard.
    @Test func erasedMeansErasedForAll() async throws {
        let cloud = MemoryCloud(), a = MemorySafe(), b = MemorySafe()
        let (mac, phone) = await both(cloud, a, b)
        await cloud.erase()
        await mac.sync.sync()
        #expect(!mac.sync.isOn)
        _ = await mac.sync.turnOn()
        #expect(try await vault(cloud) == nil)
        await phone.sync.sync()
        #expect(try await vault(cloud) == nil)
        #expect(!phone.sync.withTunnels)
    }

    @Test func removingAlsoEndsItWhereTheKeyIsMissing() async throws {
        let cloud = MemoryCloud(), a = MemorySafe(), b = MemorySafe()
        let mac = Device(cloud, tunnels: ["Home"], safe: a), phone = Device(cloud, tunnels: ["Phone"], safe: b)
        phone.saved.tunnels[0].conf = "phonekey"
        mac.add("One"); _ = await mac.sync.turnOn(); await mac.share()
        _ = await phone.sync.turnOn(); await phone.share()
        #expect(phone.sync.tunnelProblem != nil)
        await mac.sync.leaveTunnels(removing: true)
        await phone.sync.sync()
        #expect(try await vault(cloud) == nil)
        #expect(!phone.sync.withTunnels)
    }

    @Test func aStandInOfTheFirstDevice() async throws {
        let cloud = MemoryCloud(), a = MemorySafe()
        let mac = Device(cloud, tunnels: ["Home"], safe: a), phone = Device(cloud, tunnels: ["Work"], safe: a)
        phone.saved.tunnels[0].conf = "workkey"
        mac.add("One"); _ = await mac.sync.turnOn()
        _ = await phone.sync.turnOn()
        phone.saved.policies[0].tunnels = ["Work-here"]
        await phone.share()
        await mac.share()
        await phone.sync.sync(); await mac.sync.sync()
        #expect(Set(mac.saved.tunnels.map(\.name)) == ["Home", "Work"])
        #expect(phone.saved.policies[0].tunnels.last == "Work-here" && phone.saved.policies[0].tunnels.count == 2)
    }

    @Test func aNewTunnelForADeletedOne() async throws {
        let cloud = MemoryCloud(), a = MemorySafe(), b = MemorySafe()
        let (mac, phone) = await both(cloud, a, b)
        phone.sync.delete(phone.saved.tunnels[0], from: &phone.saved)
        await phone.sync.sync(); await mac.sync.sync()
        mac.sync.delete(mac.saved.tunnels[0], from: &mac.saved)
        mac.saved.tunnels.append(Tunnel(id: "new", name: "New", type: TunnelType.wireGuard, conf: "newkey"))
        #expect(mac.saved.policies[0].missing == [.elsewhere])
        mac.saved.policies[0].tunnels = ["new"]
        await mac.share(); await phone.sync.sync(); await mac.sync.sync()
        #expect(phone.saved.tunnels.map(\.name) == ["New"])
    }

    /// The first device that comes back never got the newest tunnel.
    @Test func emptiedTheNewestTunnelStays() async throws {
        let cloud = MemoryCloud(), a = MemorySafe(), b = MemorySafe()
        let (mac, phone) = await both(cloud, a, b)
        mac.saved.tunnels.append(Tunnel(id: "new", name: "New", type: TunnelType.wireGuard, conf: "newkey"))
        await mac.share()
        await cloud.empty()
        await phone.sync.sync(); await mac.sync.sync(); await phone.sync.sync()
        #expect(phone.saved.tunnels.contains { $0.name == "New" })
    }

    @Test func anUploadWithoutAnAnswer() async throws {
        let cloud = HookCloud(), safe = MemorySafe()
        let mac = HookDevice(cloud, safe)
        _ = await mac.sync.turnOn()
        await cloud.lose()
        await mac.share()
        mac.saved.tunnels[0].conf = "edited"
        await mac.sync.sync()
        #expect(try await vault(cloud.inner)?.tunnels.values.first?.text("conf") == "edited")
    }

    /// Each has its own Home. The phone switches it off everywhere and on again while the Mac sleeps.
    @Test(arguments: [true, false]) func ownTunnelOfTheSameName(removedByPhone: Bool) async throws {
        let cloud = MemoryCloud(), safe = MemorySafe()
        let mac = Device(cloud, tunnels: ["Home"], safe: safe), phone = Device(cloud, tunnels: ["Home"], safe: safe)
        mac.saved.tunnels[0].conf = "mac key"; phone.saved.tunnels[0].conf = "phone key"
        mac.add("One")
        _ = await mac.sync.turnOn(); await mac.share()
        _ = await phone.sync.turnOn()
        if removedByPhone {
            await phone.share()
            #expect(phone.saved.tunnels[0].conf == "phone key")
            await phone.sync.leaveTunnels(removing: true)
        } else { await cloud.empty(); await phone.sync.sync() }
        await phone.share()
        await mac.sync.sync()
        #expect(mac.saved.tunnels.contains { $0.conf == "mac key" })
        #expect(phone.saved.tunnels.contains { $0.conf == "phone key" })
        #expect(mac.sync.notes.map(\.what).contains(.tunnelApart(name: "Home")))
    }

    /// The phone lacks the Mac's newest key, takes the tunnels out and shares them again.
    @Test(arguments: [true, false]) func anOldKeyOverTheNew(removed: Bool) async throws {
        let cloud = MemoryCloud(), safe = MemorySafe()
        let mac = Device(cloud, tunnels: ["Home"], safe: safe), phone = Device(cloud, tunnels: [], safe: safe)
        mac.add("One")
        _ = await mac.sync.turnOn(); await mac.share()
        _ = await phone.sync.turnOn(); await phone.share()
        mac.saved.tunnels[0].conf = "NEW"
        await mac.sync.sync()
        if removed { await phone.sync.leaveTunnels(removing: true); await phone.share() } else { await cloud.empty(); await phone.sync.sync() }
        await mac.sync.sync()
        #expect(mac.saved.tunnels.contains { $0.conf == "NEW" })
    }

    @Test func onlyTheChosenOnesGoThere() async throws {
        let cloud = MemoryCloud()
        let (mac, phone) = await pair(cloud)
        await mac.sync.addTunnels()
        await phone.sync.addTunnels()
        #expect(try await vault(cloud) == nil && phone.saved.tunnels.isEmpty)
        #expect(!mac.sync.isSaved("Home-here"))
        await mac.sync.setSaved("Home-here", true)
        await phone.sync.sync()
        #expect(phone.saved.tunnels.map(\.name) == ["Home"])
        let home = phone.saved.tunnels[0].id
        #expect(phone.sync.isSaved(home) && !mac.sync.isSaved("Spare-here"))
        #expect(phone.saved.policies[0].tunnels == [home] && phone.saved.policies[0].missing == nil)
        // Taken out on the phone: both keep it, each for itself.
        await phone.sync.setSaved(home, false)
        #expect(try await vault(cloud)?.tunnels.isEmpty == true)
        await mac.sync.sync()
        #expect(!mac.sync.isSaved("Home-here") && !phone.sync.isSaved(home))
        mac.saved.tunnels[0].conf = "changed"
        await mac.sync.sync()
        await phone.sync.sync()
        #expect(phone.saved.tunnels.map(\.conf) == ["secret"] && phone.saved.policies[0].tunnels == [home])
        #expect(mac.saved.policies[0].tunnels == ["Home-here"])
        #expect(try await vault(cloud)?.tunnels.isEmpty == true)
        // In again, and the phone keeps its own, which goes there when chosen.
        await mac.sync.setSaved("Home-here", true)
        await phone.sync.sync()
        #expect(phone.saved.tunnels.map(\.conf) == ["secret"] && !phone.sync.isSaved(home))
        await phone.sync.setSaved(home, true)
        await mac.sync.sync()
        await phone.sync.sync()
        #expect(phone.sync.isSaved(home) && Set(mac.saved.tunnels.map(\.conf)) == ["changed", "secret"])
        let written = await cloud.written
        await mac.sync.sync()
        await phone.sync.sync()
        #expect(await cloud.written == written)
    }

    /// Off before the round could send it: the key never goes there.
    @Test func switchedOffInTime() async throws {
        let cloud = MemoryCloud()
        let (mac, _) = await pair(cloud)
        mac.ready = .no("not now")
        await mac.sync.setSaved("Home-here", true)
        #expect(mac.sync.isSaved("Home-here"))
        await mac.sync.setSaved("Home-here", false)
        mac.ready = .yes
        await mac.sync.sync()
        #expect(try await vault(cloud) == nil && mac.sync.withTunnels)
    }

    @Test func switchedOffDuringAnUpload() async throws {
        let cloud = HookCloud(), safe = MemorySafe()
        let mac = HookDevice(cloud, safe)
        _ = await mac.sync.turnOn()
        let s = mac.sync!
        await cloud.set { Task { @MainActor in await s.setSaved("h", false) }; try? await Task.sleep(for: .milliseconds(100)) }
        await s.setSaved("h", true)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!s.isSaved("h"))
        #expect(try await vault(cloud.inner)?.tunnels.isEmpty == true)
    }

    /// The tunnels an older app shared stay there; new ones do not follow.
    @Test func whatAnOlderAppSharedStays() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cloud = MemoryCloud(), safe = MemorySafe()
        let old = Device(cloud, safe: safe, file: file)
        old.add("One")
        _ = await old.sync.turnOn()
        await old.share()
        await old.sync.onDisk()
        var top = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var st = try #require(top["state"] as? [String: Any])
        #expect(st.removeValue(forKey: "saved") != nil && st.removeValue(forKey: "device") != nil)
        top["state"] = st
        try JSONSerialization.data(withJSONObject: top).write(to: file)
        let new = Device(cloud, tunnels: ["Home", "New"], safe: safe, file: file)
        new.saved.policies = old.saved.policies
        new.saved.tunnels = old.saved.tunnels + new.saved.tunnels.suffix(1)
        await new.sync.sync()
        #expect(new.sync.isSaved("Home-here") && !new.sync.isSaved("New-here"))
        #expect(try await vault(cloud)?.tunnels.count == 1)
        #expect(new.saved.policies[0].tunnels == ["Home-here"])
    }

    /// Switched on after another device took everything out: nothing goes
    /// back that was not chosen again.
    @Test func removedWhileSwitchedOff() async throws {
        let cloud = MemoryCloud()
        let (mac, phone) = await pair(cloud)
        await mac.share()
        await phone.sync.addTunnels()
        await phone.sync.leaveTunnels(removing: false)
        await mac.sync.leaveTunnels(removing: true)
        await phone.sync.addTunnels()
        await phone.sync.sync()
        #expect(phone.sync.withTunnels && phone.sync.notes.isEmpty)
        #expect(!phone.saved.tunnels.contains { phone.sync.isSaved($0.id) })
        #expect(try await vault(cloud) == nil)
        #expect(phone.saved.policies[0].tunnels.count == 1 && mac.saved.policies[0].tunnels == ["Home-here"])
    }

    /// What the app on main wrote to disk.
    @Test func stateOfTheAppBefore() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cloud = MemoryCloud()
        let mac = Device(cloud, file: file); mac.add("One")
        _ = await mac.sync.turnOn(); await mac.sync.onDisk()
        var top = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var st = try #require(top["state"] as? [String: Any])
        #expect(st.removeValue(forKey: "picked") != nil)
        top["state"] = st
        try JSONSerialization.data(withJSONObject: top).write(to: file)
        #expect(Device(cloud, file: file).sync.isOn)
    }
}

/// Runs a hook once, right after the upload went through.
actor HookCloud: SyncCloud {
    let inner = MemoryCloud()
    var lost = false
    func lose() { lost = true }
    var hook: (@Sendable () async -> Void)?
    func set(_ h: @escaping @Sendable () async -> Void) { hook = h }
    func account() async throws -> String { try await inner.account() }
    func read() async throws -> CloudCopy? { try await inner.read() }
    func write(_ d: Data, over t: CloudTag?) async throws -> CloudTag {
        let r = try await inner.write(d, over: t)
        if lost { lost = false; throw CloudError.unreachable }
        if let h = hook { hook = nil; await h() }
        return r
    }
    func watch() async throws {}
}

@MainActor final class HookDevice {
    var saved = ClientConfig()
    var sync: PolicySync!
    init(_ cloud: HookCloud, _ safe: MemorySafe) {
        saved.profileSwitches = true
        saved.tunnels = [Tunnel(id: "h", name: "Home", type: TunnelType.wireGuard, conf: "secret")]
        var p = Policy(id: 1, name: "One"); p.tunnels = ["h"]; p.domains = ["a.com"]; saved.policies = [p]
        sync = PolicySync(cloud: cloud, safe: safe, settings: .init(ready: { .yes }, read: { [unowned self] in saved },
            change: { [unowned self] edit in var c = saved; try edit(&c); saved = c; return nil }, changes: { 0 }), file: nil)
    }
    func share() async { await sync.share(saved) }
}
