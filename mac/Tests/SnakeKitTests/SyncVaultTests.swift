import Foundation
import Testing
@testable import SnakeKit

/// The tunnels in the shared document.
@MainActor
@Suite struct SyncVaultTests {
    typealias Device = SyncAppTests.Device

    private func tunnel(_ d: Device, _ name: String) -> Tunnel? { d.saved.tunnels.first { $0.name == name } }

    private func vault(_ cloud: MemoryCloud) async throws -> SyncVault? {
        try await cloud.read().flatMap { try SyncDoc.read($0.data).vault }.map { try SyncVault.read($0.data) }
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
        #expect(phone.saved.tunnels.isEmpty && phone.saved.missingTunnels.count == 1)
    }

    @Test func theTunnelsArrive() async throws {
        let cloud = MemoryCloud()
        let (mac, phone) = await pair(cloud)
        await mac.sync.addTunnels()
        // The phone has no such switch on: it hands them on.
        phone.add("Two", tunnels: [])
        phone.saved.policies[1].action = "block"
        await phone.sync.sync()
        #expect(phone.saved.tunnels.isEmpty)
        #expect(try await vault(cloud)?.tunnels.count == 2)
        await phone.sync.addTunnels()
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
        await mac.sync.addTunnels()
        await phone.sync.addTunnels()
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
            await d.sync.addTunnels()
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
        await mac.sync.addTunnels()
        await phone.sync.addTunnels()
        phone.sync.delete(try #require(tunnel(phone, "Home")), from: &phone.saved)
        await phone.sync.sync()
        #expect(phone.saved.tunnels.map(\.name) == ["Spare"])
        #expect(phone.saved.missingTunnels.map(\.name) == ["Home"])
        #expect(try await vault(cloud)?.tunnels.count == 1)
        await mac.sync.sync()
        #expect(tunnel(mac, "Home")?.conf == "secret" && mac.saved.policies[0].tunnels == ["Home-here"])
        await phone.sync.sync()
        #expect(phone.saved.tunnels.count == 1)
        #expect(try await vault(cloud)?.tunnels.count == 1)
        // Added again on the phone it is shared again; the Mac has its own.
        phone.saved.tunnels.append(Tunnel(id: "again", name: "Home", type: TunnelType.wireGuard, conf: "again"))
        await phone.sync.sync()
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
            await d.sync.addTunnels()
            await d.sync.sync()
        }
        #expect(mac.saved.tunnels.map(\.name) == ["Home"] && phone.saved.tunnels.map(\.name) == ["Home"])
        #expect(phone.saved.policies[0].tunnels == ["Phone-here"])
    }

    @Test func removingEndsItEverywhere() async throws {
        let cloud = MemoryCloud()
        let (mac, phone) = await pair(cloud)
        await mac.sync.addTunnels()
        await phone.sync.addTunnels()
        await phone.sync.leaveTunnels(removing: true)
        #expect(try await vault(cloud) == nil)
        await mac.sync.sync()
        #expect(!mac.sync.withTunnels && mac.sync.isOn && mac.sync.tunnelProblem != nil)
        #expect(mac.saved.tunnels.count == 2 && phone.saved.tunnels.count == 2)
        #expect(try await vault(cloud) == nil)
        // Again, from the start.
        await mac.sync.addTunnels()
        await phone.sync.addTunnels()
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
        await mac.sync.addTunnels()
        _ = await phone.sync.turnOn()
        await phone.sync.addTunnels()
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
        await mac.sync.addTunnels()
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
        await mac.sync.addTunnels()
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
        let r = try VaultRound([mine], links: ["r": "a"], state: VaultState(shared: ["r"]), last: there, theirs: there, newID: { "n" })
        #expect(r.vault.tunnels["r"]?["new"] == .string("x") && r.vault.tunnels["r"]?.text("name") == "Other")
    }
}
