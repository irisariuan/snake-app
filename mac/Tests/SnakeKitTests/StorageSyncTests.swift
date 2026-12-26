import Foundation
import Testing
@testable import SnakeKit

/// How what extensions store gets to iCloud and back.
@MainActor
@Suite(.serialized) struct StorageSyncTests {
    /// Stands for the core of a device: puts words together, as that does
    /// with values.
    @MainActor
    final class Device {
        let demo = DemoHelper()
        var words: Set<String>
        private(set) var storages: StorageSync!

        init(_ cloud: MemoryCloud, _ safe: MemorySafe, _ words: Set<String>, asks: Bool = true) async {
            self.words = words
            storages = StorageSync(cloud: cloud, safe: safe) { [demo] in demo }
            await demo.setCloud(asks: asks) { [weak self] doc in
                guard let self else { return nil }
                return await self.meet(doc)
            }
        }

        private func meet(_ doc: String) -> String? {
            let there = doc.hasPrefix("{") ? [] : Set(doc.split(separator: " ").map(String.init))
            words.formUnion(there)
            return words == there ? nil : words.sorted().joined(separator: " ")
        }
    }

    @Test func bringsThemTogether() async throws {
        let cloud = MemoryCloud(), safe = MemorySafe()
        let mac = await Device(cloud, safe, ["a"]), phone = await Device(cloud, safe, ["b"])
        try await mac.storages.round()
        try await phone.storages.round()
        try await mac.storages.round()
        #expect(mac.words == ["a", "b"] && phone.words == ["a", "b"])
        let writes = await cloud.written
        try await phone.storages.round()
        #expect(await cloud.written == writes)
        #expect(writes == 2)
        // One whose extensions do not ask for it takes no part.
        let other = await Device(cloud, safe, ["c"], asks: false)
        try await other.storages.round()
        #expect(other.words == ["c"])
        // But when one was emptied before its extension was deleted.
        StorageSync.owed = "1"
        try await other.storages.round()
        #expect(other.words == ["a", "b", "c"])
        #expect(StorageSync.owed == nil)
    }

    @Test func rests() async throws {
        let cloud = MemoryCloud(), device = await Device(cloud, MemorySafe(), ["a"])
        try await device.storages.round()
        device.words.insert("b")
        try await device.storages.round()
        #expect(await cloud.written == 1)
        try await device.storages.round(urgent: true)
        #expect(await cloud.written == 2)
        // Nothing goes there once it is switched off.
        device.words.insert("c")
        await #expect(throws: CancellationError.self) { try await device.storages.round(urgent: true, isOn: { false }) }
        #expect(await cloud.written == 2)
    }

    @Test func knowsWhatPasses() {
        #expect(StorageSync.passes(HelperError.refused("what extensions stored cannot be read now: try it again later")))
        #expect(StorageSync.passes(HelperError.refused("routing is starting: try it again")))
        let damaged = HelperError.refused("what extensions stored in iCloud cannot be read")
        #expect(!StorageSync.passes(damaged) && StorageSync.cannotOpen(damaged))
        #expect(!StorageSync.cannotOpen(HelperError.refused("what extensions stored cannot be read now: try it again later")))
    }

    @Test func startsOverWithoutTheKey() async throws {
        let cloud = MemoryCloud()
        let mac = await Device(cloud, MemorySafe(), ["a"]), phone = await Device(cloud, MemorySafe(), ["b"])
        try await mac.storages.round()
        await #expect(throws: StorageSync.Problem.self) { try await phone.storages.round() }
        #expect(phone.words == ["b"])
        StorageSync.owed = "2"
        await #expect(throws: StorageSync.Problem.self) { try await phone.storages.round() }
        #expect(StorageSync.owed == "2")
        StorageSync.owed = nil
        #expect(await cloud.written == 1)
        // Also when there is nothing here to put in its place.
        phone.words = []
        try await phone.storages.round(fresh: true)
        try await phone.storages.round()
        #expect(await cloud.written == 2)
    }

    @Test func goesWithThePolicies() async throws {
        let cloud = MemoryCloud(), device = await Device(cloud, MemorySafe(), ["a"])
        let sync = PolicySync(cloud: MemoryCloud(), safe: MemorySafe(), settings: .init(ready: { .yes }, read: { ClientConfig() }, change: { _ in nil }, changes: { 0 }),
                              storages: device.storages, file: nil)
        await sync.sync()
        #expect(await cloud.written == 0)
        _ = await sync.turnOn()
        #expect(await cloud.written == 1)
        #expect(sync.storageProblem == nil)
        // Of another device whose key is not here.
        let sealed = try JSONEncoder().encode(SealedVault(key: "other", data: Data("b".utf8)))
        _ = try await cloud.write(sealed, over: cloud.read()?.tag)
        await sync.syncNow()
        #expect(sync.storagesLocked && sync.storageProblem != nil && sync.problem == nil)
        await sync.startStoragesOver()
        #expect(!sync.storagesLocked && sync.storageProblem == nil)
        #expect(await cloud.written == 3)
    }
}
