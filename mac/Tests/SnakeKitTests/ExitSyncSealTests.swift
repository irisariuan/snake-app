import Foundation
import Testing
@testable import SnakeKit

/// Records what goes to the cloud.
private actor SpyCloud: SyncCloud {
    private var inner = MemoryCloud(), all: [Data] = [], failWrites: CloudError?
    /// Those that anyone could read.
    var open: Int { all.filter { !String(decoding: $0, as: UTF8.self).contains("sealed") }.count }
    var written: Int { all.count }
    func fail(_ e: CloudError?) { failWrites = e }
    func account() async throws -> String { try await inner.account() }
    func read() async throws -> CloudCopy? { try await inner.read() }
    func write(_ d: Data, over t: CloudTag?) async throws -> CloudTag {
        if let failWrites { throw failWrites }
        all.append(d)
        return try await inner.write(d, over: t)
    }
    func watch() async throws {}
    func put(_ d: Data) async throws { _ = try await inner.write(d, over: inner.read()?.tag) }
    func erase() async { await inner.erase() }
    func empty() async { await inner.empty() }
}

/// What a device does with a copy in iCloud that is locked, old or in the open.
@MainActor @Suite struct ExitSyncSealTests {
    @MainActor final class Device {
        var saved = ClientConfig(), saves = 0, sync: PolicySync!
        init(_ cloud: any SyncCloud, _ safe: MemorySafe, _ tunnels: String...) {
            (saved.profileSwitches, saved.useExits) = (true, true)
            for t in tunnels { saved.tunnels.append(Tunnel(id: "\(t)-here", name: t, type: TunnelType.wireGuard, conf: "secret")) }
            let settings = PolicySync.Settings(ready: { .yes }, read: { [unowned self] in saved }, change: { [unowned self] edit in
                var c = saved
                try edit(&c)
                (saved, saves) = (c, saves + 1)
                return nil
            }, changes: { [unowned self] in saves })
            sync = PolicySync(cloud: cloud, safe: safe, settings: settings, file: nil, wait: .seconds(60))
        }
        func add(_ name: String, _ exit: String, _ t: String...) {
            if !saved.exits.contains(where: { $0.name == exit }) {
                var e = saved.newExit(named: exit)
                e.tunnels = t.map { $0 + "-here" }
                saved.exits.append(e)
            }
            var p = Policy(id: saved.nextPolicyID, name: name)
            p.exit = saved.exits.first { $0.name == exit }?.id
            saved.policies.append(p)
        }
        var names: [String] { saved.policies.map(\.name).sorted() }
    }

    /// Two devices with the same policy, and both keys to change.
    private func pair(_ cloud: SpyCloud, _ tunnels: [String] = []) async -> (Device, Device, MemorySafe, MemorySafe) {
        let ka = MemorySafe(keys: ["a"]), kb = MemorySafe(keys: ["a"]), a = Device(cloud, ka, "Home", "Old"), b = Device(cloud, kb)
        a.add("One", "Out", "Home")
        _ = await a.sync.turnOn()
        for t in tunnels { await a.sync.setSaved(t + "-here", true) }
        _ = await b.sync.turnOn()
        if !tunnels.isEmpty { await b.sync.addTunnels() }
        return (a, b, ka, kb)
    }

    @Test func oneInTheOpenIsNotUsed() async throws {
        let cloud = SpyCloud(), a = Device(cloud, MemorySafe(), "Home")
        a.add("One", "Out", "Home")
        _ = await a.sync.turnOn()
        var older = ClientConfig(), p = Policy(id: 1, name: "Other")
        (p.uid, p.action) = ("other", "direct")
        (older.profileSwitches, older.policies) = (true, [p])
        try await cloud.put(SyncRound(older, state: SyncState(), cloud: nil).doc.data())
        await a.sync.sync()
        #expect(a.sync.isLocked && a.sync.problem != nil && a.names == ["One"])
        await a.sync.startOver()
        #expect(await cloud.open == 0)
        #expect(!a.sync.isLocked && a.sync.problem == nil && a.names == ["One"])
    }

    @Test func withAnOlderHelperNothingIsReplaced() async throws {
        let cloud = SpyCloud(), a = Device(cloud, MemorySafe(), "Home"), b = Device(cloud, MemorySafe(), "Home")
        a.add("One", "Out", "Home")
        _ = await a.sync.turnOn()
        b.saved.useExits = nil
        _ = await b.sync.turnOn()
        #expect(!b.sync.isLocked && b.sync.problem != nil)
        await b.sync.startOver()
        #expect(await cloud.written == 1)
    }

    @Test func theTunnelsGetTheKeyOfTheDocument() async throws {
        let cloud = SpyCloud(), ka = MemorySafe(keys: ["a"]), kb = MemorySafe(keys: ["b"]), a = Device(cloud, ka, "Home"), b = Device(cloud, kb)
        a.add("One", "Out", "Home")
        _ = await a.sync.turnOn()
        await a.sync.setSaved("Home-here", true)
        _ = await b.sync.turnOn()
        await b.sync.startOver()
        ka.keys = ["a", "b"]
        await a.sync.sync()
        await b.sync.addTunnels()
        #expect(b.sync.tunnelProblem == nil && b.saved.tunnels.map(\.name) == ["Home"])
    }

    @Test func aStartOverThatFailsStaysLocked() async throws {
        let cloud = SpyCloud(), (a, b, _, kb) = await pair(cloud)
        kb.keys = []
        a.add("Two", "Out")
        await a.sync.sync()
        await b.sync.sync()
        await cloud.fail(.unreachable)
        await b.sync.startOver()
        await cloud.fail(nil)
        await b.sync.sync()
        #expect(b.sync.isLocked && b.sync.problem != nil)
        kb.keys = ["a"]
        await b.sync.sync()
        #expect(b.names == ["One", "Two"] && b.sync.problem == nil)
    }

    /// One that knew less is first to fill it again.
    @Test(arguments: [true, false]) func emptiedNothingIsDeleted(erased: Bool) async throws {
        let cloud = SpyCloud(), (a, b, _, _) = await pair(cloud)
        a.add("Two", "Out")
        await a.sync.sync()
        if erased {
            await cloud.erase()
            for d in [a, b] { await d.sync.sync() }
            for d in [b, a] { _ = await d.sync.turnOn() }
        } else {
            await cloud.empty()
        }
        for d in [b, a, b] { await d.sync.sync() }
        #expect(a.names == ["One", "Two"] && b.names == a.names && a.sync.notes.isEmpty)
    }

    @Test func anOldCopyDeletesNothing() async throws {
        let cloud = SpyCloud(), (a, b, _, _) = await pair(cloud)
        let old = try #require(await cloud.read()).data
        for (d, n) in [(a, "Two"), (b, "Three")] {
            d.add(n, "Out")
            await d.sync.sync()
        }
        try await cloud.put(old)
        for d in [a, b, a] { await d.sync.sync() }
        for d in [a, b] { #expect(d.names == ["One", "Three", "Two"] && d.sync.notes.isEmpty) }
        let n = await cloud.written
        for d in [a, b] { await d.sync.sync() }
        #expect(await cloud.written == n)
    }

    /// Deleted (or taken out of iCloud) while the other device was locked out,
    /// which then starts over.
    @Test(arguments: [true, false], [true, false]) func tunnelsTakenOutStayOut(all: Bool, refused: Bool) async throws {
        let cloud = SpyCloud(), (a, b, ka, kb) = await pair(cloud, ["Home", "Old"])
        if all {
            await a.sync.leaveTunnels(removing: true)
        } else {
            a.sync.delete(a.saved.tunnels[1], from: &a.saved)
            await a.sync.sync()
        }
        kb.keys = ["b"]
        await b.sync.sync()
        await b.sync.startOver()
        ka.keys = ["a", "b"]
        if refused {
            await cloud.fail(.unreachable)
            await a.sync.sync()
            await cloud.fail(nil)
        }
        for d in [a, b, a] { await d.sync.sync() }
        #expect(a.saved.tunnels.map(\.name) == (all ? ["Home", "Old"] : ["Home"]))
        #expect(a.sync.isSaved("Home-here") != all && b.saved.tunnels.count == 2)
        let vault = try SyncDoc.open(#require(await cloud.read()).data, with: ka).doc.vault
        #expect((vault == .removed) == all)
        let n = await cloud.written
        for d in [a, b] { await d.sync.sync() }
        #expect(await cloud.written == n)
    }

    /// Taken out once, a tunnel can be saved again in a document begun anew.
    @Test(arguments: [true, false], [true, false]) func aTunnelSavedAgainStays(all: Bool, emptied: Bool) async throws {
        let cloud = SpyCloud(), (a, b, ka, kb) = await pair(cloud, ["Home", "Old"])
        if all { await a.sync.leaveTunnels(removing: true) } else { await a.sync.setSaved("Old-here", false) }
        await b.sync.sync()
        if emptied {
            await cloud.empty()
        } else {
            kb.keys = ["b"]
            a.add("Two", "Out")
            await a.sync.sync()
            await b.sync.sync()
            #expect(b.sync.isLocked)
            await b.sync.startOver()
            ka.keys = ["a", "b"]
        }
        let old = try #require(b.saved.tunnels.first { $0.name == "Old" }).id
        await b.sync.setSaved(old, true)
        for d in [a, b, a, b] { await d.sync.sync() }
        #expect(b.sync.isSaved(old) && b.sync.withTunnels && a.saved.tunnels.count == 2)
        let n = await cloud.written
        for d in [a, b] { await d.sync.sync() }
        #expect(await cloud.written == n)
    }

    /// A new device begins anew with its own tunnel, which nobody took out.
    @Test func anotherDevicesTunnelStays() async throws {
        let cloud = SpyCloud(), (a, _, ka, _) = await pair(cloud, ["Home"]), kc = MemorySafe(keys: ["c"]), c = Device(cloud, kc, "Mine")
        await a.sync.leaveTunnels(removing: true)
        _ = await c.sync.turnOn()
        await c.sync.startOver()
        await c.sync.setSaved("Mine-here", true)
        ka.keys = ["a", "c"]
        for d in [a, c] { await d.sync.sync() }
        #expect(c.sync.isSaved("Mine-here") && c.sync.withTunnels && !a.sync.withTunnels)
    }

    /// Emptied before the other device heard of it.
    @Test func aDeletedTunnelStaysDeletedInANewDocument() async throws {
        let cloud = SpyCloud(), (a, b, _, _) = await pair(cloud, ["Home", "Old"])
        a.sync.delete(a.saved.tunnels[1], from: &a.saved)
        await a.sync.sync()
        await cloud.empty()
        for d in [a, b, a] { await d.sync.sync() }
        #expect(a.saved.tunnels.map(\.name) == ["Home"] && b.saved.tunnels.count == 2 && a.sync.isSaved("Home-here"))
    }

    /// A device without any began anew, so nothing there says it.
    @Test(arguments: [true, false]) func removedIsSaidAgain(refused: Bool) async throws {
        let cloud = SpyCloud(), (a, b, ka, kb) = await pair(cloud, ["Home", "Old"])
        await a.sync.leaveTunnels(removing: true)
        await b.sync.sync()
        let c = Device(cloud, MemorySafe(keys: ["c"]))
        _ = await c.sync.turnOn()
        await c.sync.startOver()
        (ka.keys, kb.keys) = (["a", "c"], ["a", "c"])
        let old = try #require(b.saved.tunnels.first { $0.name == "Old" }).id
        if refused { await cloud.fail(.unreachable) }
        await b.sync.setSaved(old, true)
        await cloud.fail(nil)
        for d in [b, a, b] { await d.sync.sync() }
        #expect(b.sync.isSaved(old) && b.sync.withTunnels)
    }
}
