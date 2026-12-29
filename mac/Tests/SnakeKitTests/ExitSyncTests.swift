import Foundation
import Testing
@testable import SnakeKit

/// Exits through iCloud: by name, and which one each profile uses.
@Suite struct ExitSyncTests {
    struct Device {
        var config = ClientConfig()
        var state = SyncState()
        var shares: [String: PolicyTunnels] = [:]
        private static let safe = MemorySafe()

        init(_ tunnels: String..., routers: [String] = []) {
            for t in tunnels { config.tunnels.append(Tunnel(id: "\(t)-here", name: t, type: TunnelType.wireGuard, conf: "secret \(t)")) }
            for r in routers { config.routers.append(RouterLink(key: r, name: "R\(r)")) }
            (config.profileSwitches, config.useExits) = (true, true)
        }

        mutating func share() {
            state.vault = state.vault ?? VaultState()
            state.saved = Set(config.tunnels.map(\.id))
        }

        func round(_ cloud: SyncDoc?, byExits: Bool? = nil) throws -> SyncRound {
            try SyncRound(config, state: state, cloud: cloud, shares: shares, byExits: byExits, safe: Self.safe)
        }

        @discardableResult
        mutating func sync(_ cloud: inout SyncDoc?, byExits: Bool? = nil) throws -> [SyncNotice] {
            let r = try round(cloud, byExits: byExits)
            (config, state, shares) = (r.config, r.done, [:])
            if r.uploads { cloud = try SyncDoc.read(r.doc.data()) }
            return r.notices
        }

        mutating func exit(_ name: String, _ tunnels: String..., edit: (inout Exit) -> Void = { _ in }) {
            var e = config.newExit(named: name)
            e.tunnels = tunnels.map { $0 + "-here" }
            edit(&e)
            config.exits.append(e)
        }

        mutating func add(_ name: String, _ exit: String, _ edit: (inout Policy) -> Void = { _ in }) {
            var p = Policy(id: config.nextPolicyID, name: name)
            p.domains = ["\(name.lowercased()).example"]
            p.exit = config.exits.first { $0.name == exit }?.id ?? exit
            edit(&p)
            config.policies.append(p)
        }

        mutating func edit(_ exit: String, _ change: (inout Exit) -> Void) {
            if let i = config.exits.firstIndex(where: { $0.name == exit }) { change(&config.exits[i]) }
        }

        func id(_ exit: String) -> String { config.exits.first { $0.name == exit }?.id ?? exit }
        func policy(_ name: String) -> Policy { config.policies.first { $0.name == name } ?? Policy(id: -1, name: "none") }
        func exit(_ name: String) -> Exit? { config.exits.first { $0.name == name } }
        /// The name of the exit a policy has in a profile.
        func goes(_ policy: String, _ profile: String? = nil) -> String? {
            let id = config.exitID(of: self.policy(policy), in: profile.flatMap { n in config.profiles.first { $0.name == n }?.id })
            return config.exits.first { $0.id == id }?.name ?? id
        }
    }

    /// Two devices that have the same: one policy, two exits, a profile that
    /// is only picked by hand.
    private func pair() throws -> (Device, Device, SyncDoc?) {
        var a = Device("Home", "Work"), b = Device("Home", "Work"), cloud: SyncDoc?
        a.share()
        b.share()
        a.exit("Out", "Home", "Work")
        a.exit("Office", "Work")
        a.add("One", "Out")
        a.config.addProfile(name: "Travel")
        a.config.profiles[0].policies = [1]
        a.config.setExit(a.id("Office"), policy: 1, in: 1)
        try a.sync(&cloud)
        try b.sync(&cloud)
        try a.sync(&cloud)
        return (a, b, cloud)
    }

    /// Each change is written down with its writer. snake-core compares the rest
    /// with its own (TestRoundsAsSwift).
    @Test func historyIsWritten() throws {
        var (a, b, cloud) = try pair()
        let before = try #require(cloud?.history)
        b.add("Fresh", "Work")
        _ = try b.sync(&cloud)
        let after = try #require(cloud?.history), uid = try #require(b.policy("Fresh").uid)
        let change = try #require(after.change(of: ["policies", uid, "name"]))
        #expect(change.n > before.seen[change.by] ?? 0)
        #expect(try SyncDoc.read(#require(cloud).data()).history == after)
        // An app that knows none wrote it: only the home link begins one again.
        cloud?.history = nil
        a.config.policies.removeAll { $0.name != "Fresh" }
        _ = try a.sync(&cloud)
        #expect(cloud != nil && cloud?.history == nil)
        for bad in [#"{"writers":["a"],"seen":[],"at":{}}"#, #"{"writers":["a"],"seen":[1],"at":{"tunnels":{"x":"0.2"}}}"#, #"{"writers":["a"],"seen":[1],"at":{},"gone":{"tunnels":{"x":"0.1"}}}"#] {
            #expect(throws: SyncError.unreadable) { try JSONDecoder().decode(SyncHistory.self, from: Data(bad.utf8)) }
        }
    }

    @Test func namesAndProfilesComeAlong() throws {
        var (a, b, cloud) = try pair()
        #expect(cloud?.format == 9)
        #expect(b.config.useExits == true && b.config.hasExits)
        #expect(b.exit("Out")?.tunnels == ["Home-here", "Work-here"] && b.exit("Out")?.killSwitch == true && b.exit("Out")?.leak == .usual)
        #expect(b.goes("One") == "Out" && b.goes("One", "Travel") == "Office")
        let doc = String(decoding: try #require(cloud).data(), as: UTF8.self)
        #expect(!doc.contains("secret") && !doc.contains("at_routers"))
        // Nothing changed: nothing goes there, also after the helper wrote the older settings.
        #expect(try !b.round(cloud).uploads)
        b.config.policies[0].tunnels = ["Home-here"]
        b.config.policies[0].killSwitch = true
        #expect(try !b.round(cloud).uploads)
        #expect(try b.round(cloud).config == b.config)
        // A name and a kill switch, changed on two devices, are both kept.
        a.edit("Out") { $0.name = "Way Out" }
        b.edit("Out") { $0.country = "JP" }
        try a.sync(&cloud)
        #expect(try b.sync(&cloud).isEmpty)
        try a.sync(&cloud)
        #expect(a.exit("Way Out")?.country == "JP" && b.exit("Way Out")?.country == "JP")
        #expect(b.policy("One").tunnels == ["Home-here"])
        // And another exit in the profile only.
        b.config.setExit(Exit.blockID, policy: 1, in: b.config.profiles[0].id)
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.goes("One", "Travel") == Exit.blockID && a.goes("One") == "Way Out")
    }

    @Test func aTunnelNotHereBlocks() throws {
        var a = Device("Home", "Work"), b = Device("Home"), cloud: SyncDoc?
        a.share()
        a.exit("Office", "Work")
        a.exit("Mine", "Home")
        a.add("One", "Office")
        a.add("Two", "Mine")
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.exit("Office")?.tunnels == [] && b.exit("Office")?.missing?.map(\.name) == ["Work"] && b.exit("Office")?.holds == true)
        #expect(b.exit("Mine")?.tunnels == ["Home-here"])
        #expect(b.config.missingTunnels.map(\.name) == ["Work"])
        #expect(try !b.round(cloud).uploads)
        // Not in iCloud: only that another device has one there.
        a.config.tunnels.append(Tunnel(id: "p", name: "Private", type: TunnelType.wireGuard, conf: ""))
        a.exit("Own") { $0.tunnels = ["p"] }
        a.add("Three", "Own")
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(!String(decoding: try #require(cloud).data(), as: UTF8.self).contains("Private"))
        #expect(b.exit("Own")?.tunnels == [] && b.exit("Own")?.missing == [.elsewhere])
        // Its own there is no word for the others.
        b.edit("Own") { ($0.tunnels, $0.missing) = (["Home-here"], nil) }
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.exit("Own")?.tunnels == ["p"] && b.exit("Own")?.tunnels == ["Home-here"])
    }

    @Test func anExitSaysWhichTunnelsAreShared() throws {
        var a = Device("Home"), b = Device("Home"), cloud: SyncDoc?
        a.exit("Out", "Home")
        a.add("One", "Out")
        try a.sync(&cloud)
        let uid = try #require(a.exit("Out")?.uid)
        a.shares = [uid: .all]
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(cloud?.shares == [uid: .all] && b.exit("Out")?.tunnels == ["Home-here"])
        b.config.tunnels.append(Tunnel(id: "w", name: "Work", type: TunnelType.wireGuard, conf: ""))
        b.edit("Out") { $0.tunnels.append("w") }
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.exit("Out")?.missing?.map(\.name) == ["Work"])
        b.shares = [uid: .own]
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(cloud?.tunnels.isEmpty == true && a.exit("Out")?.tunnels == ["Home-here"] && b.exit("Out")?.tunnels == ["Home-here", "w"])
    }

    @Test func deletedWhileTheOtherUsesIt() throws {
        var (a, b, cloud) = try pair()
        a.config.removeExit(id: a.id("Office"), for: Exit.blockID)
        b.add("Two", "Office")
        try a.sync(&cloud)
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.goes("Two") == "Office" && b.goes("Two") == "Office" && a.config.exits.count == b.config.exits.count)
        #expect(a.goes("One", "Travel") == Exit.blockID && b.goes("One", "Travel") == Exit.blockID)
        // Nobody uses it any more: it goes everywhere.
        a.config.removeExit(id: a.id("Office"), for: a.id("Out"))
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.exit("Office") == nil && b.goes("Two") == "Out")
    }

    @Test func bothChangedIt() throws {
        var (a, b, cloud) = try pair()
        a.edit("Out") { $0.selection = "latency"; $0.killSwitch = false }
        b.edit("Out") { $0.selection = "speed" }
        try a.sync(&cloud)
        #expect(try b.sync(&cloud) == [.exit(name: "Out")])
        try a.sync(&cloud)
        #expect(a.exit("Out")?.selection == "latency" && b.exit("Out")?.selection == "latency")
        // Two new ones of the same name.
        a.exit("New", "Home")
        b.exit("New", "Work")
        a.add("Two", "New")
        b.add("Three", "New")
        try a.sync(&cloud)
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(b.goes("Two") == "New" && b.goes("Three") == "New 2")
        #expect(a.exit("New 2")?.tunnels == ["Work-here"] && Set(a.config.exits.map(\.id)).count == a.config.exits.count)
        // Sent out directly here, with more sites there: not both.
        a.config.setExit(Exit.directID, policy: 1, in: nil)
        b.config.policies[0].domains.append("bank.example")
        try a.sync(&cloud)
        let notices = try b.sync(&cloud)
        #expect(notices.count == 1 && b.goes("One") == Exit.directID && !b.policy("One").domains.contains("bank.example"))
        #expect(b.goes("One (other version)") == "Out")
    }

    @Test func aRouterIsSavedOnOneDevice() throws {
        var a = Device("Home", routers: ["r1"]), b = Device("Home"), cloud: SyncDoc?
        a.share()
        a.config.routers[0].tunnel = "Home-here"
        a.exit("Flat") { ($0.kind, $0.router, $0.routerPolicy) = (.router, "r1", "Video") }
        a.exit("Out", "Home")
        a.add("One", "Flat")
        a.add("Two", "Out")
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.exit("Flat")?.missing == [Missing(kind: Missing.router, id: "r1", name: "Rr1")] && b.exit("Flat")?.router == "r1")
        #expect(try !b.round(cloud).uploads)
        // Forgotten here: no word for the others.
        a.config.forgetRouter(key: "r1")
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.exit("Flat") != nil && b.goes("One") == "Flat" && a.goes("One") == "Flat" && a.exit("Flat")?.holds == true)
        // Saved there, without a tunnel to it: it would go out directly.
        b.edit("Flat") { $0.killSwitch = false }
        b.config.saveRouter(RouterLink(key: "r1", name: "Flat"))
        try b.sync(&cloud)
        #expect(b.exit("Flat")?.missing == [Missing(kind: Missing.choice)])
        #expect(try !b.round(cloud).uploads)
    }

    /// Two devices that met before exits: each has made its own of the same
    /// settings. The first one writes iCloud's copy anew.
    @Test(arguments: [PolicyTunnels.saved, .all, .own]) func fromBeforeExits(shared: PolicyTunnels) throws {
        var a = Device("Home", "Work"), b = Device("Home", "Work"), cloud: SyncDoc?
        a.share()
        if shared == .saved { b.share() }
        (a.config.useExits, b.config.useExits) = (nil, nil)
        var p = Policy(id: 1, name: "One")
        (p.tunnels, p.killSwitch) = (["Work-here", "Home-here"], true)
        a.config.policies = [p]
        a.config.addProfile(name: "Travel")
        a.config.profiles[0].policies = [1]
        try a.sync(&cloud)
        if shared != .saved { a.shares = [a.config.policies[0].uid!: shared] }
        try a.sync(&cloud)
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(cloud?.byExits == false && b.policy("One").tunnels == (shared == .own ? [] : ["Work-here", "Home-here"]))
        if shared == .own {
            b.config.policies[0].tunnels = ["Home-here"]
            b.config.policies[0].missing = nil
            try b.sync(&cloud)
            try a.sync(&cloud)
        }
        // The helpers make exits.
        func make(_ d: inout Device, _ name: String) {
            d.config.useExits = true
            let tunnels = d.config.policies[0].tunnels
            d.exit(name) { ($0.tunnels, $0.leak) = (tunnels, nil) }
            d.config.policies[0].exit = "e1"
        }
        make(&a, "Way of A")
        make(&b, "Way of B")
        b.exit("By Hand", "Home")
        b.config.setExit(b.id("By Hand"), policy: 1, in: b.config.profiles[0].id)
        b.exit("Never Used", "Home")
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(cloud?.byExits == false && a.exit("Way of A") != nil)
        #expect(try !a.round(cloud).uploads)
        try a.sync(&cloud, byExits: true)
        #expect(cloud?.byExits == true && cloud?.policies.first?["tunnels"] == nil && cloud?.global == [:])
        #expect(a.goes("One") == "Way of A" && a.exit("Way of A")?.tunnels == ["Work-here", "Home-here"])
        let notices = try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(notices.isEmpty)
        for d in [a, b] {
            #expect(d.config.exits.map(\.name) == ["Way of A", "By Hand", "Never Used"] && d.config.policies.map(\.name) == ["One"])
            #expect(d.goes("One") == "Way of A" && d.goes("One", "Travel") == "By Hand")
        }
        #expect(b.exit("Way of A")?.tunnels == (shared == .own ? ["Home-here"] : ["Work-here", "Home-here"]) && b.exit("Way of A")?.missing == nil)
        #expect(cloud?.shares == (shared == .saved ? [:] : [a.exit("Way of A")!.uid!: shared]))
        #expect(try !a.round(cloud).uploads && !b.round(cloud).uploads)
    }

    /// What changed here since the last round is still a change after another
    /// device wrote iCloud's copy anew.
    @Test func changedBeforeTheUpgrade() throws {
        var a = Device("Home", "Work"), b = Device("Home", "Work"), cloud: SyncDoc?
        a.share()
        b.share()
        var both = [a, b]
        for i in both.indices {
            both[i].exit("Out", "Home")
            both[i].add("One", "Out") { ($0.tunnels, $0.killSwitch) = (["Home-here"], true) }
            both[i].config.policies[0].uid = "one"
        }
        (a, b) = (both[0], both[1])
        try a.sync(&cloud, byExits: false)
        try b.sync(&cloud, byExits: false)
        b.edit("Out") { $0.country = "JP" }
        b.config.policies[0].domains = ["new.example"]
        try a.sync(&cloud, byExits: true)
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.exit("Out")?.country == "JP" && a.policy("One").domains == ["new.example"] && a.config.exits.count == 1 && b.config.exits.count == 1)
    }

    @Test func aHelperFromBeforeExits() throws {
        let (_, b, cloud) = try pair()
        var old = b
        old.config.useExits = nil
        #expect(throws: SyncError.noExits) { try old.round(cloud) }
        var new = b
        new.config.policies[0].exit = nil
        #expect(throws: SyncError.exitsPending) { try new.round(cloud) }
    }

    /// An exit called after a tunnel that is not in iCloud keeps the name here.
    @Test func tunnelName() throws {
        var a = Device("Home"), cloud: SyncDoc?
        a.share()
        a.config.tunnels.append(Tunnel(id: "p", name: "Secret Clinic", type: TunnelType.wireGuard, conf: ""))
        a.add("One", Exit.only(tunnel: "p"))
        a.config.settleExits()
        try a.sync(&cloud)
        let s = String(decoding: try #require(cloud).data(), as: UTF8.self)
        #expect(!s.contains("Secret Clinic"))
    }

    /// The first device with exits lacks a router, and cannot say what a policy does there.
    @Test(arguments: [true, false]) func upgradeByOneWithoutRouter(stateHadExits: Bool) throws {
        var mac = Device("Home", routers: ["r1"]), phone = Device("Home"), cloud: SyncDoc?
        mac.share(); phone.share()
        (mac.config.useExits, phone.config.useExits) = (nil, nil)
        var p = Policy(id: 1, name: "Bank")
        p.domains = ["bank.example"]
        p.awayAction = .direct
        p.atRouters = ["r1": Place(action: .block)]
        mac.config.policies = [p]
        mac.config.addProfile(name: "At R1")
        mac.config.profiles[0].routers = ["r1"]
        mac.config.profiles[0].policies = [1]
        try mac.sync(&cloud); try phone.sync(&cloud); try mac.sync(&cloud)
        // helpers
        mac.config.useExits = true
        mac.config.policies[0].exit = Exit.directID
        mac.config.profiles[0].exits = ["1": Exit.blockID]
        phone.config.useExits = true
        phone.config.policies[0].exit = Exit.directID
        if stateHadExits { try mac.sync(&cloud, byExits: false) }
        try phone.sync(&cloud, byExits: false)
        try phone.sync(&cloud, byExits: true)
        let n = try mac.sync(&cloud)
        #expect(mac.goes("Bank", "At R1") == Exit.blockID)
    }

    /// A policy's own exit changed elsewhere is no word about a profile that device knows nothing of.
    @Test(arguments: [true, false]) func ownExitChanged(newProfile: Bool) throws {
        var a = Device("Home"), b = Device("Home"), cloud: SyncDoc?
        a.share(); b.share()
        a.exit("Out", "Home")
        a.add("One", "Out")
        if !newProfile { a.config.addProfile(name: "Travel"); a.config.profiles[0].policies = [] }
        try a.sync(&cloud); try b.sync(&cloud); try a.sync(&cloud)
        if newProfile { a.config.addProfile(name: "Travel") }
        a.config.profiles[0].policies = [1]
        var way = PolicyExits(b.config.policies[0], in: b.config), p = b.config.policies[0]
        way.set(Exit.directID, &p, in: nil)
        b.config.save(p, way)
        try b.sync(&cloud)
        let n = try a.sync(&cloud)
        #expect(a.goes("One", "Travel") == "Out")
    }

    /// Only a router's profile uses an exit that has no tunnels any more.
    @Test func routersProfile() throws {
        var a = Device("Home"), b = Device("Home", routers: ["r1"]), cloud: SyncDoc?
        a.share(); b.share()
        a.exit("Out", "Home"); a.exit("Spare", "Home")
        a.add("One", "Out")
        try a.sync(&cloud); try b.sync(&cloud)
        b.config.addProfile(name: "Theirs")
        b.config.profiles[0].from = Origin(router: "r1", id: 1)
        b.config.profiles[0].exits = ["1": b.id("Spare")]
        try b.sync(&cloud); try a.sync(&cloud)
        a.edit("Spare") { $0.tunnels = [] }
        try a.sync(&cloud); try b.sync(&cloud)
        #expect(b.exit("Spare")?.missing?.isEmpty == false)
    }

    /// A change that did not reach iCloud before another device wrote it anew.
    @Test func refusedWriteThenUpgrade() throws {
        var a = Device("Home"), b = Device("Home"), cloud: SyncDoc?
        a.share(); b.share()
        var both = [a, b]
        for i in both.indices {
            both[i].exit(["Out", "Way"][i], "Home")
            both[i].add("One", ["Out", "Way"][i]) { ($0.tunnels, $0.killSwitch) = (["Home-here"], true) }
            both[i].config.policies[0].uid = "one"
        }
        (a, b) = (both[0], both[1])
        try a.sync(&cloud, byExits: false); try b.sync(&cloud, byExits: false); try a.sync(&cloud, byExits: false)
        b.config.policies[0].domains = ["new.example"]
        let r = try b.round(cloud, byExits: false)
        (b.config, b.state) = (r.config, r.pulled)
        try a.sync(&cloud, byExits: true)
        let n = try b.sync(&cloud)
        #expect(b.config.policies.count == 1 && b.config.exits.count == 1 && n.isEmpty)
    }

    /// What to share, chosen before another device wrote iCloud anew.
    @Test func pendingShare() throws {
        var a = Device("Home", "Work"), b = Device("Home", "Work"), cloud: SyncDoc?
        var both = [a, b]
        for i in both.indices {
            both[i].exit("Out", "Home")
            both[i].add("One", "Out") { ($0.tunnels, $0.killSwitch) = (["Home-here"], true) }
            both[i].config.policies[0].uid = "one"
        }
        (a, b) = (both[0], both[1])
        a.shares = ["one": .all]
        try a.sync(&cloud, byExits: false); try b.sync(&cloud, byExits: false); try a.sync(&cloud, byExits: false)
        b.shares = ["one": .own]
        try a.sync(&cloud, byExits: true)
        try b.sync(&cloud)
        #expect(Array(cloud!.shares.values) == [.own] && cloud!.tunnels.isEmpty)
    }

    /// A kill switch switched on offline, before the update to exits.
    @Test func offlineKill() throws {
        var a = Device("Home"), b = Device("Home"), cloud: SyncDoc?
        a.share(); b.share()
        (a.config.useExits, b.config.useExits) = (nil, nil)
        var p = Policy(id: 1, name: "One"); p.tunnels = ["Home-here"]; p.killSwitch = false; p.domains = ["x.example"]
        a.config.policies = [p]
        try a.sync(&cloud); try b.sync(&cloud); try a.sync(&cloud)
        b.config.policies[0].killSwitch = true
        func make(_ d: inout Device, _ k: Bool) {
            d.config.useExits = true
            d.exit("Home", "Home") { $0.killSwitch = k; $0.leak = nil }
            d.config.policies[0].exit = "e1"
        }
        make(&a, false); make(&b, true)
        try a.sync(&cloud, byExits: false); try a.sync(&cloud, byExits: true)
        let n = try b.sync(&cloud)
        #expect(b.exit("Home")?.killSwitch == true)
    }

    /// A folder's tunnels are the exit's, also written by a device that lacks them.
    @Test func inherited() throws {
        var mac = Device("Work"), phone = Device("Home"), cloud: SyncDoc?
        mac.share()
        (mac.config.useExits, phone.config.useExits) = (nil, nil)
        var f = Folder(name: "F"); f.tunnels = ["Work-here"]; f.killSwitch = false
        mac.config.folders = [f]
        var p = Policy(id: 1, name: "One"); p.folder = "F"; p.domains = ["x.example"]
        mac.config.policies = [p]
        try mac.sync(&cloud); try phone.sync(&cloud); try mac.sync(&cloud)
        phone.config.useExits = true
        let lacks = phone.config.folders[0].missing
        phone.exit("Work") { $0.killSwitch = false; $0.leak = nil; $0.missing = lacks }
        phone.config.policies[0].exit = "e1"
        try phone.sync(&cloud, byExits: false); try phone.sync(&cloud, byExits: true)
        mac.config.useExits = true
        mac.exit("Work", "Work") { $0.killSwitch = false; $0.leak = nil }
        mac.config.policies[0].exit = "e1"
        try mac.sync(&cloud)
        try phone.sync(&cloud)
        #expect(mac.exit("Work")?.tunnels == ["Work-here"])
        #expect(phone.exit("Work")?.missing?.first?.name == "Work")
    }

    /// The same with a tunnel and a kill switch.
    @Test func upgradeLosesTunnelExit() throws {
        var mac = Device("Home", routers: ["r1"]), phone = Device("Home"), cloud: SyncDoc?
        mac.share(); phone.share()
        (mac.config.useExits, phone.config.useExits) = (nil, nil)
        var p = Policy(id: 1, name: "Bank")
        p.domains = ["bank.example"]; p.awayAction = .direct; p.tunnels = ["Home-here"]; p.killSwitch = true
        p.atRouters = ["r1": Place(action: .tunnel)]
        mac.config.policies = [p]
        mac.config.addProfile(name: "At R1")
        mac.config.profiles[0].routers = ["r1"]; mac.config.profiles[0].policies = [1]
        try mac.sync(&cloud); try phone.sync(&cloud); try mac.sync(&cloud)
        mac.config.useExits = true
        mac.exit("Home", "Home")
        mac.config.policies[0].exit = Exit.directID
        mac.config.profiles[0].exits = ["1": mac.id("Home")]
        phone.config.useExits = true
        phone.config.policies[0].exit = Exit.directID
        try mac.sync(&cloud, byExits: false)
        try phone.sync(&cloud, byExits: false); try phone.sync(&cloud, byExits: true)
        let n = try mac.sync(&cloud)
        #expect(mac.goes("Bank", "At R1") == "Home")
    }

    /// Switched off in a profile here and given another exit there: no clash,
    /// and nothing is written down that nobody chose.
    @Test func offInAProfileIsNoWordAboutItsExit() throws {
        var (a, b, cloud) = try pair()
        a.config.setExit(a.id("Out"), policy: 1, in: 1)
        for _ in 0..<2 { try a.sync(&cloud); try b.sync(&cloud) }
        #expect(cloud?.policies[0]["exits"] == nil)
        a.config.profiles[0].policies = []
        b.config.setExit(b.id("Office"), policy: 1, in: b.config.profiles[0].id)
        try a.sync(&cloud)
        #expect(try b.sync(&cloud).isEmpty)
        try a.sync(&cloud)
        #expect(a.goes("One", "Travel") == "Office" && a.config.profiles[0].policies.isEmpty && a.config.policies.count == 1)
        b.config.setExit(b.id("Out"), policy: 1, in: b.config.profiles[0].id)
        b.config.policies[0].exit = Exit.blockID
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(cloud?.policies[0]["exits"] == nil && a.goes("One", "Travel") == Exit.blockID)
        #expect(try !a.round(cloud).uploads && !b.round(cloud).uploads)
    }

    /// An exit without a name in iCloud has one on each device, and gets one
    /// there once its tunnel is named or the person chooses a name.
    @Test func anExitWithoutAName() throws {
        var a = Device("Home", "Secret"), b = Device("Home", "Private"), cloud: SyncDoc?
        a.share()
        a.state.saved = ["Home-here"]
        a.exit("Secret", "Secret")
        a.exit("Home, Secret 2", "Home", "Secret")
        a.add("One", "Secret")
        a.add("Two", "Home, Secret 2")
        try a.sync(&cloud)
        #expect(try !String(decoding: #require(cloud).data(), as: UTF8.self).contains("Secret"))
        try b.sync(&cloud)
        #expect(b.config.exits.map(\.name) == ["Exit", "Exit 2"] && b.exit("Exit")?.missing == [.elsewhere])
        #expect(try !a.round(cloud).uploads && !b.round(cloud).uploads)
        #expect(a.exit("Secret") != nil)
        b.edit("Exit") { $0.name = "Clinic" }
        // The first write is refused.
        let refused = try b.round(cloud)
        (b.config, b.state) = (refused.config, refused.pulled)
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.goes("One") == "Clinic" && a.exit("Home, Secret 2") != nil)
        // The whole list: then the tunnel is named, and so is the exit.
        a.shares = [try #require(a.exit("Home, Secret 2")?.uid): .all]
        for _ in 0..<2 { try a.sync(&cloud); try b.sync(&cloud) }
        #expect(b.exit("Home, Secret 2") != nil)
        #expect(try !a.round(cloud).uploads && !b.round(cloud).uploads)
    }

    /// Two devices with the same settings and tunnels that are not in iCloud.
    @Test func theSameOnBothWithoutNames() throws {
        var a = Device("Home", "Work"), b = Device("Work", "Home"), cloud: SyncDoc?
        a.share()
        a.state.saved = []
        b.share()
        b.state.saved = []
        for t in ["Home", "Work"] { a.exit(t, t); a.add("For \(t)", t) }
        for t in ["Work", "Home"] { b.exit(t, t) }
        for t in ["Home", "Work"] { b.add("For \(t)", t) }
        try a.sync(&cloud)
        #expect(try b.sync(&cloud).isEmpty)
        try a.sync(&cloud)
        for d in [a, b] { #expect(d.config.policies.count == 2 && d.config.exits.count == 2 && d.goes("For Home") == "Home" && d.exit("Home")?.tunnels == ["Home-here"]) }
    }

    /// Another exit for one profile here, and the policy sent out directly there.
    @Test(arguments: [true, false]) func anotherExitInAProfileStays(new: Bool) throws {
        var (a, b, cloud) = try pair()
        a.config.profiles[0].policies = []
        a.config.setExit(a.id("Out"), policy: 1, in: 1)
        try a.sync(&cloud)
        try b.sync(&cloud)
        if new { b.config.addProfile(name: "New") }
        let i = b.config.profiles.count - 1, name = b.config.profiles[i].name
        b.config.profiles[i].policies = [1]
        b.config.setExit(b.id("Office"), policy: 1, in: b.config.profiles[i].id)
        a.config.policies[0].exit = Exit.directID
        try a.sync(&cloud)
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.goes("One", name) == "Office" && b.goes("One", name) == "Office")
    }

    /// A tunnel's name goes out of iCloud with it, also from its exit.
    @Test func aNameThatIsNotSharedAnyMore() throws {
        var a = Device("Home", "Clinic, Bern"), b = Device("Home"), cloud: SyncDoc?
        a.share()
        a.exit("Clinic, Bern", "Clinic, Bern")
        a.exit("Clinic, Bern, Home", "Clinic, Bern", "Home")
        a.add("One", "Clinic, Bern")
        a.add("Two", "Clinic, Bern, Home")
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.exit("Clinic, Bern") != nil)
        a.state.saved = ["Home-here"]
        try a.sync(&cloud)
        func names() throws -> Bool { try String(decoding: #require(cloud).data(), as: UTF8.self).contains("Bern") }
        #expect(try !names())
        a.config.tunnels[1].name = "Doctor"
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(try !names() && a.exit("Clinic, Bern, Home") != nil && !a.round(cloud).uploads)
    }

    /// Both write iCloud's copy anew at once: the second finds the first's.
    @Test func bothUpgradeAtOnce() throws {
        var both = [Device("Home", "Work"), Device("Home", "Work")], cloud: SyncDoc?
        for i in both.indices {
            both[i].share()
            both[i].state.saved = []
            both[i].exit(["Out", "Way"][i], ["Home", "Work"][i])
            let tunnels = both[i].config.exits[0].tunnels
            both[i].add("One", ["Out", "Way"][i]) { ($0.tunnels, $0.killSwitch) = (tunnels, true) }
            both[i].config.policies[0].uid = "one"
        }
        for i in [0, 1, 0, 1] { try both[i].sync(&cloud, byExits: false) }
        let r = try both[1].round(cloud, byExits: true)
        try both[0].sync(&cloud, byExits: true)
        (both[1].config, both[1].state) = (r.config, r.pulled)
        both[1].edit("Way") { $0.country = "JP" }
        #expect(try both[1].sync(&cloud).isEmpty)
        try both[0].sync(&cloud)
        for d in both { #expect(d.config.exits.map(\.country) == ["JP"] && d.config.policies.count == 1) }
        #expect(both[0].config.exits[0].tunnels == ["Home-here"] && both[1].config.exits[0].tunnels == ["Work-here"])
    }

    /// On in a profile only here, on a device that does not sync that.
    @Test func onOnlyHere() throws {
        var (a, b, cloud) = try pair()
        a.config.profiles[0].policies = []
        a.config.setExit(a.id("Out"), policy: 1, in: 1)
        try a.sync(&cloud)
        func apart() throws {
            let r = try SyncRound(b.config, state: b.state, cloud: cloud, switches: false, safe: MemorySafe())
            (b.config, b.state) = (r.config, r.done)
            if r.uploads { cloud = r.doc }
        }
        try apart()
        b.config.profiles[0].policies = [1]
        try apart()
        a.config.policies[0].exit = Exit.directID
        try a.sync(&cloud)
        try apart()
        #expect(b.goes("One", "Travel") == "Out" && b.goes("One") == Exit.directID)
        // The other way round it follows.
        a.config.policies[0].exit = a.id("Out")
        try a.sync(&cloud)
        b.config.policies[0].exit = b.id("Out")
        try apart()
        a.config.policies[0].exit = a.id("Office")
        try a.sync(&cloud)
        try apart()
        #expect(b.goes("One", "Travel") == "Office" && cloud?.policies[0]["exits"] == nil)
    }

    /// A new profile sends it out directly here, and it gets a site there.
    @Test func aSiteAddedThereDoesNotGoDirect() throws {
        var (a, b, cloud) = try pair()
        b.config.addProfile(name: "New")
        b.config.profiles[1].policies = [1]
        b.config.setExit(Exit.directID, policy: 1, in: b.config.profiles[1].id)
        a.config.policies[0].domains.append("secret.example")
        try a.sync(&cloud)
        let notices = try b.sync(&cloud)
        try a.sync(&cloud)
        for d in [a, b] { #expect(!(d.goes("One", "New") == Exit.directID && d.policy("One").domains.contains("secret.example"))) }
        #expect(notices.count == 1)
    }

    /// A new device starts with the default profile in iCloud, and from then
    /// on each keeps its own.
    @Test func eachDeviceHasItsDefaultProfile() throws {
        var a = Device("Home"), b = Device("Home"), c = Device("Home"), cloud: SyncDoc?
        a.share()
        a.exit("Out", "Home")
        a.add("One", "Out")
        for n in ["Travel", "Work"] { a.config.addProfile(name: n) }
        a.config.defaultProfile = 1
        func home(_ d: Device) -> String? { d.config.profiles.first { $0.id == d.config.defaultProfile }?.name }
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(home(b) == "Travel")
        b.config.defaultProfile = b.config.profiles[1].id
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(home(a) == "Travel" && home(b) == "Work")
        #expect(try !a.round(cloud).uploads && !b.round(cloud).uploads)
        // One with a profile of its own is not new.
        c.config.addProfile(name: "Mine")
        try c.sync(&cloud)
        #expect(home(c) == nil && c.config.profiles.count == 3)
        a.config.defaultProfile = nil
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(home(a) == nil && home(b) == "Work")
        // Deleted there: it is nobody's any more.
        a.config.profiles.removeAll { $0.name == "Work" }
        try a.sync(&cloud)
        #expect(try b.sync(&cloud) == [.defaultProfileDeleted(name: "Work")])
        #expect(b.config.defaultProfile == nil && b.config.profiles.count == 2)
        #expect(try b.sync(&cloud).isEmpty)
    }

    /// Switched on before there was anything in iCloud, it is still new.
    @Test func anEmptyDeviceThatWasFirstGetsTheDefaultProfile() throws {
        var a = Device("Home"), b = Device("Home"), cloud: SyncDoc?
        try b.sync(&cloud)
        a.config.addProfile(name: "Travel")
        a.config.defaultProfile = 1
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.config.defaultProfile == b.config.profiles.first?.id && b.config.profiles.count == 1)
    }

    /// Another device was faster to write, so this one says its choice again.
    @Test func aDefaultProfileIsSaidAgainAfterARefusedWrite() throws {
        var (a, b, cloud) = try pair()
        a.config.defaultProfile = 1
        let r = try a.round(cloud)
        (a.config, a.state) = (r.config, r.pulled)
        b.config.policies[0].domains.append("more.example")
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(cloud?.defaultProfile != nil && cloud?.defaultProfile == a.config.profiles[0].uid)
        #expect(try !a.round(cloud).uploads)
    }

    @Test func theEncryptedDNSSettings() throws {
        var (a, b, cloud) = try pair()
        #expect(cloud?.dns == nil)
        a.config.otherDNS = "Home-here"
        (a.config.blockDoT, a.config.sniffSNI) = ("always", true)
        a.config.dnsLists = DNSLists()
        a.config.dnsLists?.dohDomains = []
        b.config.dnsLists = DNSLists()
        b.config.dnsLists?.canaryDomains = ["canary.example", "# off.example"]
        b.config.dohCanary = false
        try a.sync(&cloud)
        #expect(try b.sync(&cloud).isEmpty)
        try a.sync(&cloud)
        for d in [a, b] {
            #expect(d.config.blockDoT == "always" && d.config.blockDoH == nil && d.config.sniffSNI == true && d.config.dohCanary == false)
            #expect(d.config.dnsLists?.dohDomains == [] && d.config.dnsLists?.dohAddresses == nil && d.config.dnsLists?.canaryDomains?.count == 2)
        }
        #expect(b.config.otherDNS == nil && a.config.otherDNS == "Home-here")
        #expect(try !a.round(cloud).uploads && !b.round(cloud).uploads)
        // Changed on both: iCloud's, with a word. Taken back: on both.
        (a.config.blockDoT, b.config.blockDoT) = ("never", "policy")
        a.config.dnsLists = nil
        try a.sync(&cloud)
        #expect(try b.sync(&cloud) == [.defaults])
        #expect(b.config.blockDoT == "never" && b.config.dnsLists == nil)
        for i in 0..<2 { if i == 0 { (a.config.blockDoT, a.config.sniffSNI, a.config.dohCanary) = (nil, nil, nil) }; try a.sync(&cloud); try b.sync(&cloud) }
        #expect(cloud?.dns == nil && b.config.blockDoT == nil && b.config.sniffSNI == nil)
        // One that turns the sync on for the first time.
        var c = Device("Home")
        (c.config.blockDoT, c.config.blockDoH) = ("always", "always")
        a.config.blockDoT = "never"
        try a.sync(&cloud)
        // The one that protects more holds.
        #expect(try !c.sync(&cloud).contains(.defaults))
        #expect(c.config.blockDoT == "always" && cloud?.dns?.text("block_dot") == "always" && c.config.blockDoH == "always" && cloud?.dns?.text("block_doh") == "always")
        // What a newer app says there is not guessed at.
        cloud?.dns?["sniff_sni"] = .string("maybe")
        #expect(throws: SyncError.unreadable) { try a.round(cloud) }
    }
}
