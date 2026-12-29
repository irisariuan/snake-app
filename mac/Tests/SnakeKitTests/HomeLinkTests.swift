import Foundation
import Testing
@testable import SnakeKit

/// This Mac joins iCloud with the home device of Windows and Android devices
/// (HomeLink.swift). What the helper makes of the two is tested in snake-core.
@MainActor
@Suite struct HomeLinkTests {
    /// A helper whose home device has some policies.
    actor Helper: HomeLinkAPI {
        var view = HomeLinkView()
        /// Of the Windows and Android devices, by uid.
        var there: [SyncFields] = []
        var asked: [SyncDoc] = []
        var arrived: [String] = []
        var anew: [Bool] = []
        var saved: [[String]?] = []
        var refuses = false, isGone = false
        /// Runs before a joining is answered.
        var meanwhile: (@Sendable () async -> Void)?

        init(on: Bool = true) {
            view.home = "Home PC"
            view.on = on
        }

        func add(_ name: String) {
            there.append(["uid": .string("home-\(name)"), "name": .string(name), "exit": .string(Exit.directID), "enabled": .bool(true), "domains": .array([.string("example.com")])])
            view.waiting = true
        }

        func set(refuses: Bool) { self.refuses = refuses }
        func set(gone: Bool) { isGone = gone }
        func set(meanwhile: (@Sendable () async -> Void)?) { self.meanwhile = meanwhile }

        func homeLinkCall(_ method: String, _ path: String, body: Data?, timeout: Int) async throws -> Data {
            if isGone { throw HelperError.notRunning("no helper") }
            struct Question: Decodable { var doc: SyncDoc?, saved: [String]?, anew: Bool?, version: String?, on: Bool? }
            let q = try body.map { try JSONDecoder().decode(Question.self, from: $0) }
            if let on = q?.on { view.on = on }
            if path == "/link/arrived" { arrived.append(q?.version ?? "") }
            var said = try JSONDecoder().decode(SyncFields.self, from: JSONEncoder().encode(view))
            guard path == "/link/join", var doc = q?.doc else { return try JSONEncoder().encode(said) }
            asked.append(doc)
            anew.append(q?.anew == true)
            saved.append(q?.saved)
            await meanwhile?()
            meanwhile = nil
            said["on"] = .bool(view.on)
            said["joined"] = .bool(!refuses)
            view.waiting = false
            let new = there.filter { p in !doc.policies.contains { $0.text("uid") == p.text("uid") } }
            if !refuses, !new.isEmpty {
                doc.policies += new
                doc.count = (doc.count ?? 0) + 1
                said["doc"] = .object(try JSONDecoder().decode(SyncFields.self, from: doc.data()))
                said["version"] = .string("v\(asked.count)")
            }
            return try JSONEncoder().encode(said)
        }
    }

    private func mac(_ cloud: MemoryCloud, _ helper: Helper, safe: MemorySafe = MemorySafe()) async -> (KeepHereAppTests.Device, HomeLink) {
        let d = KeepHereAppTests.Device(cloud, safe), link = HomeLink(helper: helper)
        d.sync.link = link
        await link.refresh()
        return (d, link)
    }

    @Test func bringsWhatIsThereToICloudAndHere() async throws {
        let cloud = MemoryCloud(), helper = Helper(), safe = MemorySafe()
        let (mac, link) = await mac(cloud, helper, safe: safe)
        mac.add("One")
        await helper.add("Two")
        #expect(await mac.sync.turnOn() == nil)
        #expect(mac.names == ["One", "Two"] && link.problem == nil && mac.sync.problem == nil)
        // The helper got it open, iCloud has it locked with the same key.
        #expect(await helper.asked.first?.policies.map { $0.text("name") } == ["One"])
        #expect(await helper.arrived == ["v1"])
        #expect(safe.keys.count == 1)
        let copy = try #require(await cloud.read())
        #expect(!String(decoding: copy.data, as: UTF8.self).contains("example.com"))
        #expect(try SyncDoc.open(copy.data, with: safe).doc.policies.count == 2)
        // Nothing changed: it is not asked again.
        let asked = await helper.asked.count
        await mac.sync.sync()
        #expect(await helper.asked.count == asked)
        // A change here goes on to the home device.
        mac.saved.policies[0].name = "First"
        await mac.sync.sync()
        #expect(await helper.asked.count == asked + 1)
        #expect(await helper.asked.last?.policies.contains { $0.text("name") == "First" } == true)
    }

    /// The helper hears which tunnels are saved in iCloud, but gets none.
    @Test func saysWhichTunnelsAreSaved() async throws {
        let cloud = MemoryCloud(), helper = Helper(), safe = MemorySafe()
        let (mac, link) = await mac(cloud, helper, safe: safe)
        mac.add("One")
        mac.saved.tunnels = [Tunnel(id: "t1", name: "Office", type: TunnelType.wireGuard, conf: "PRIVATE")]
        #expect(await mac.sync.turnOn() == nil)
        await helper.add("Two")
        await link.refresh()
        await mac.sync.sync()
        #expect(await helper.saved.last == .some([]))
        await mac.sync.setSaved("t1", true)
        let copy = try #require(await cloud.read())
        let vault = try #require(try SyncDoc.open(copy.data, with: safe).doc.vault)
        let ids = try SyncVault.read(safe.open(vault)).tunnels.keys.sorted()
        #expect(ids.count == 1)
        #expect(await helper.saved.last == .some(ids))
        #expect(await helper.asked.allSatisfy { !String(decoding: (try? $0.data()) ?? Data(), as: UTF8.self).contains("PRIVATE") })
    }

    /// Only the home device has something: iCloud gets its first document.
    @Test func thisMacHasNothing() async throws {
        let cloud = MemoryCloud(), helper = Helper()
        let (mac, _) = await mac(cloud, helper)
        await helper.add("Two")
        #expect(await mac.sync.turnOn() == nil)
        #expect(mac.names == ["Two"])
    }

    @Test func iCloudChangesMeanwhile() async throws {
        let cloud = MemoryCloud(), helper = Helper(), safe = MemorySafe()
        let (mac, link) = await mac(cloud, helper, safe: safe)
        let phone = KeepHereAppTests.Device(cloud, safe)
        mac.add("One")
        #expect(await mac.sync.turnOn() == nil)
        #expect(await phone.sync.turnOn() == nil)
        await helper.add("Two")
        await helper.set(meanwhile: { @MainActor in
            phone.add("Three")
            await phone.sync.sync()
        })
        await link.refresh()
        await mac.sync.sync()
        #expect(mac.names == ["One", "Three", "Two"] && link.problem == nil)
        await phone.sync.sync()
        #expect(phone.names == ["One", "Three", "Two"])
    }

    @Test func waitsAfterARefusal() async throws {
        let cloud = MemoryCloud(), helper = Helper()
        let (mac, link) = await mac(cloud, helper)
        mac.add("One")
        await helper.set(refuses: true)
        #expect(await mac.sync.turnOn() == nil)
        // The sync with iCloud goes on without it.
        #expect(mac.sync.problem == nil && mac.sync.last != nil)
        await mac.sync.sync()
        #expect(await helper.asked.count == 1)
        await helper.set(refuses: false)
        link.beginAnew()
        await mac.sync.sync()
        #expect(await helper.anew == [false, true])
        link.retry()
        await mac.sync.sync()
        #expect(await helper.anew == [false, true, false])
    }

    @Test func offOrAnotherAccount() async throws {
        let cloud = MemoryCloud(), helper = Helper(on: false)
        let (mac, link) = await mac(cloud, helper)
        mac.add("One")
        #expect(await mac.sync.turnOn() == nil)
        #expect(await helper.asked.isEmpty)
        link.line.add({ $0.on = true }, send: { try await helper.setHomeLink(on: true) }, refused: { _, _ in })
        await link.line.last?.value
        await mac.sync.sync()
        #expect(await helper.asked.count == 1)
        // The policies do not go on to another person's iCloud by themselves.
        await cloud.set(owner: "other")
        await mac.sync.sync()
        for _ in 0..<200 where await helper.view.on { try await Task.sleep(for: .milliseconds(10)) }
        await link.refresh()
        #expect(!mac.sync.isOn && link.view?.isLinked == false)
        #expect(await helper.view.on == false)
    }

    /// The helper did not hear of the other account: nothing is joined before
    /// it has.
    @Test func anotherAccountWithoutTheHelper() async throws {
        let cloud = MemoryCloud(), helper = Helper()
        let (mac, _) = await mac(cloud, helper)
        mac.add("One")
        #expect(await mac.sync.turnOn() == nil)
        let asked = await helper.asked.count
        await helper.add("Home")
        await helper.set(gone: true)
        await cloud.set(owner: "other")
        await mac.sync.sync()
        #expect(!mac.sync.isOn)
        await helper.set(gone: false)
        #expect(await mac.sync.turnOn() == nil)
        await mac.sync.sync()
        #expect(await helper.asked.count == asked && mac.names == ["One"])
        #expect(await helper.view.on == false)
    }

    @Test func anotherAccountDuringAJoining() async throws {
        let cloud = MemoryCloud(), helper = Helper()
        let (mac, _) = await mac(cloud, helper)
        mac.add("One")
        await helper.add("Home")
        await helper.set(meanwhile: {
            await cloud.set(owner: "other")
            await cloud.empty()
        })
        _ = await mac.sync.turnOn()
        #expect(await helper.asked.count == 1)
        #expect(mac.names == ["One"])
        #expect(try await cloud.read() == nil)
    }

    @Test func switchedOffDuringAJoining() async throws {
        let cloud = MemoryCloud(), helper = Helper()
        let (mac, link) = await mac(cloud, helper)
        mac.add("One")
        await helper.add("Home")
        await helper.set(meanwhile: { @MainActor in
            link.line.add({ $0.on = false }, send: { try await helper.setHomeLink(on: false) }, refused: { _, _ in })
            await link.line.last?.value
        })
        #expect(await mac.sync.turnOn() == nil)
        await mac.sync.sync()
        #expect(mac.names == ["One"])
        #expect(await helper.arrived.isEmpty)
    }

    /// What the person presses while a joining is under way counts for the next.
    @Test(arguments: [true, false]) func pressedDuringAJoining(refuses: Bool) async throws {
        let cloud = MemoryCloud(), helper = Helper()
        let (mac, link) = await mac(cloud, helper)
        mac.add("One")
        await helper.set(refuses: refuses)
        await helper.set(meanwhile: { @MainActor in link.beginAnew() })
        #expect(await mac.sync.turnOn() == nil)
        await mac.sync.sync()
        #expect(await helper.anew == [false, true])
    }

    /// Rounds that do not get as far as the joining come further and further apart.
    @Test func looksLessOftenWhileItDoesNotHelp() async throws {
        let link = HomeLink(helper: Helper())
        _ = link.mayJoin(CloudTag(version: "1"))
        var rounds = 0
        link.start(every: .milliseconds(5)) { rounds += 1 }
        try await Task.sleep(for: .milliseconds(500))
        link.stop()
        #expect((1...8).contains(rounds))
    }

    @Test func readsWhatTheHelperSays() throws {
        func read(_ json: String) throws -> HomeLinkView { try GoTime.decoder().decode(HomeLinkView.self, from: Data(json.utf8)) }
        let none = try read(#"{"home":"","on":false,"busy":false,"has_key":false,"notes":[]}"#)
        #expect(!none.isLinked && none.need == nil)
        let v = try read("""
        {"home":"PC","addr":"192.168.1.20:7447","on":true,"busy":false,"has_key":true,"last":"2026-12-29T08:00:00.5Z","problem":"another device is the link to iCloud","needs":"link",
         "link_name":"Studio","waiting":true,"here":true,"notes":[{"id":"1","at":"2026-12-29T08:00:00Z","kind":"policy_twice","name":"Work","copy":"Work (Pixel)"},{"id":"2","at":"2026-12-29T08:00:00Z","kind":"new_kind"}]}
        """)
        #expect(v.isLinked && v.need == .link && v.linkName == "Studio" && v.waiting && v.here && v.last != nil)
        #expect(v.notes[0].text.contains("Work (Pixel)") && !v.notes[1].text.isEmpty)
    }
}
