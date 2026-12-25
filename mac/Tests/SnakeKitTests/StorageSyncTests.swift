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
            let there = Set(doc.split(separator: " ").map(String.init))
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
        StorageSync.owed = true
        try await other.storages.round()
        #expect(other.words == ["a", "b", "c"])
        #expect(!StorageSync.owed)
    }

    @Test func startsOverWithoutTheKey() async throws {
        let cloud = MemoryCloud()
        let mac = await Device(cloud, MemorySafe(), ["a"]), phone = await Device(cloud, MemorySafe(), ["b"])
        try await mac.storages.round()
        await #expect(throws: StorageSync.Problem.self) { try await phone.storages.round() }
        #expect(phone.words == ["b"])
        StorageSync.owed = true
        await #expect(throws: StorageSync.Problem.self) { try await phone.storages.round() }
        #expect(StorageSync.owed)
        StorageSync.owed = false
        #expect(await cloud.written == 1)
        try await phone.storages.round(fresh: true)
        try await phone.storages.round()
        #expect(await cloud.written == 2)
    }

    @Test func goesWithThePolicies() async throws {
        let cloud = MemoryCloud(), device = await Device(cloud, MemorySafe(), ["a"])
        let sync = PolicySync(cloud: MemoryCloud(), safe: MemorySafe(), settings: .init(ready: { .yes }, read: { ClientConfig() }, change: { _ in nil }),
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
