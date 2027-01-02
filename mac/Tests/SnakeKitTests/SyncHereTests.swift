import Foundation
import Testing
@testable import SnakeKit

/// What is kept on one device while the rest goes through iCloud.
@Suite struct SyncHereTests {
    struct Device {
        var config = ClientConfig()
        var state = SyncState()
        var dns = true, switches = true
        private static let safe = MemorySafe()

        init(_ tunnels: String..., routers: [String] = []) {
            for t in tunnels { config.tunnels.append(Tunnel(id: "\(t)-here", name: t, type: TunnelType.wireGuard, conf: "secret \(t)")) }
            for r in routers { config.routers.append(RouterLink(key: r, name: "R\(r)")) }
            (config.profileSwitches, config.useExits) = (true, true)
            state.vault = VaultState()
            state.saved = Set(config.tunnels.map(\.id))
        }

        func round(_ cloud: SyncDoc?, removing: Set<SyncedItem> = [], taking: Set<SyncedItem> = []) throws -> SyncRound {
            try SyncRound(config, state: state, cloud: cloud, switches: switches, dns: dns, removing: removing, taking: taking, safe: Self.safe)
        }

        @discardableResult
        mutating func sync(_ cloud: inout SyncDoc?, removing: Set<SyncedItem> = [], taking: Set<SyncedItem> = []) throws -> [SyncNotice] {
            let r = try round(cloud, removing: removing, taking: taking)
            // As it is read again from its file.
            (config, state) = (r.config, try JSONDecoder().decode(SyncState.self, from: JSONEncoder().encode(r.done)))
            if r.uploads { cloud = try SyncDoc.read(r.doc.data()) }
            return r.notices
        }

        mutating func add(_ name: String, exit: String = Exit.directID, _ edit: (inout Policy) -> Void = { _ in }) {
            var p = Policy(id: config.nextPolicyID, name: name)
            p.domains = ["\(name.lowercased()).example"]
            p.exit = config.exits.first { $0.name == exit }?.id ?? exit
            edit(&p)
            config.policies.append(p)
        }

        mutating func addExit(_ name: String, _ tunnels: String...) {
            var e = config.newExit(named: name)
            e.tunnels = tunnels.map { $0 + "-here" }
            config.exits.append(e)
        }

        subscript(_ name: String) -> Policy {
            get { config.policies.first { $0.name == name } ?? Policy(id: -1, name: "none") }
            set { if let i = config.policies.firstIndex(where: { $0.name == name }) { config.policies[i] = newValue } }
        }

        func item(_ name: String) -> SyncedItem { .policy(self[name].uid ?? "") }
        mutating func keep(_ name: String, _ on: Bool = true) { config.setOnlyHere(item(name), on) }
        var names: [String] { config.policies.map(\.name) }
    }

    private func text(_ cloud: SyncDoc?) throws -> String { String(decoding: try #require(cloud).data(), as: UTF8.self) }

    /// Two devices with the policies One, Two and Three.
    private func pair(_ edit: (inout Device) -> Void = { _ in }) throws -> (Device, Device, SyncDoc?) {
        var a = Device("Home", "Work"), b = Device("Home", "Work"), cloud: SyncDoc?
        a.addExit("Out", "Home")
        for n in ["One", "Two", "Three"] { a.add(n, exit: "Out") }
        edit(&a)
        try a.sync(&cloud)
        try b.sync(&cloud)
        try a.sync(&cloud)
        return (a, b, cloud)
    }

    @Test func aNewOneNeverGoes() throws {
        var (a, b, cloud) = try pair()
        a.addExit("Secret Exit", "Work")
        a.config.exits[1].onlyHere = true
        a.config.exits[1].uid = "x"
        a.config.ruleLists = [{ var l = RuleList(name: "Secret List"); l.domains = ["secret.example"]; l.onlyHere = true; return l }()]
        a.config.extensions = [{ var x = ExtensionCode(name: "secret-code", code: "secret"); x.onlyHere = true; return x }()]
        a.config.addProfile(name: "Secret Profile")
        a.config.profiles[0].onlyHere = true
        a.config.folders = [{ var f = Folder(name: "Secret Folder"); f.onlyHere = true; return f }()]
        a.add("Secret", exit: "Secret Exit") { $0.folder = "Secret Folder"; $0.lists = ["Secret List"]; $0.domains = ["extension:secret-code"] }
        a.config.movePolicies(["Secret"], before: "Two")
        let before = a.config
        try a.sync(&cloud)
        #expect(try !(text(cloud)).lowercased().contains("secret"))
        #expect(a.names == ["One", "Secret", "Two", "Three"])
        #expect(a["Secret"].onlyHere == true) // with its folder
        var same = before
        same.fillUIDs()
        #expect(a.config.exits == before.exits && a.config.profiles.map(\.name) == ["Secret Profile"] && a.config.extensions == before.extensions && a.config.ruleLists == before.ruleLists)
        // The others' changes come, and it stays behind the one it was behind.
        b.config.movePolicies(["One"], before: nil)
        b.add("Four")
        try b.sync(&cloud)
        #expect(b.names == ["Two", "Three", "One", "Four"])
        try a.sync(&cloud)
        #expect(a.names == ["Two", "Three", "One", "Secret", "Four"])
        #expect(Set(a.config.policies.map(\.id)).count == 5)
        #expect(try !(a.round(cloud).uploads))
    }

    /// Its own version here, while the others go on sharing theirs.
    @Test func keptThereToo() throws {
        var (a, b, cloud) = try pair()
        let id = a["Two"].id
        a.keep("Two")
        a["Two"].domains = ["mine.example"]
        a["Two"].enabled = false
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b["Two"].domains == ["two.example"] && b["Two"].enabled)
        #expect(a["Two"].domains == ["mine.example"] && a["Two"].id == id && !a["Two"].enabled)
        b["Two"].domains = ["theirs.example"]
        try b.sync(&cloud)
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(a["Two"].domains == ["mine.example"] && b["Two"].domains == ["theirs.example"])
        #expect(a.names == ["One", "Two", "Three"] && b.names == a.names)
        #expect(try !(text(cloud)).contains("mine.example"))
        // On all devices again: this one's version.
        var c = a, there = cloud, other = b
        c.keep("Two", false)
        try c.sync(&there)
        try other.sync(&there)
        #expect(other["Two"].domains == ["mine.example"] && c["Two"].id == id)
        // Or theirs.
        let two = a.item("Two")
        try a.sync(&cloud, taking: [two])
        #expect(a["Two"].domains == ["theirs.example"] && a["Two"].onlyHere == nil && a["Two"].id == id && a["Two"].enabled)
        #expect(try !(a.round(cloud).uploads))
    }

    @Test func removedThere() throws {
        var (a, b, cloud) = try pair()
        a.keep("Two")
        try a.sync(&cloud, removing: [a.item("Two")])
        try b.sync(&cloud)
        #expect(b.names == ["One", "Three"] && a.names == ["One", "Two", "Three"])
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.names == ["One", "Three"] && a["Two"].onlyHere == true)
        // Deleted there by itself later: nothing here changes either.
        b.config.policies.removeAll { $0.name == "Three" }
        a.keep("Three")
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(try a.names == ["One", "Two", "Three"] && !text(cloud).contains("Three"))
    }

    /// Another device deletes what a policy that is only here uses.
    @Test func whatItUsesStays() throws {
        var (a, b, cloud) = try pair { d in
            d.config.ruleLists = [{ var l = RuleList(name: "L"); l.domains = ["l.example"]; return l }()]
            d.config.mitmLists = [MITMList(name: "M", lines: ["m.example"])]
            d.addExit("Other", "Work")
        }
        a.add("Mine", exit: "Other") { $0.lists = ["L"]; $0.mitmLists = ["M"]; $0.onlyHere = true }
        try a.sync(&cloud)
        (b.config.ruleLists, b.config.mitmLists) = ([], [])
        b.config.exits.removeAll { $0.name == "Other" }
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.config.ruleLists.map(\.onlyHere) == [true] && a.config.mitmLists.map(\.onlyHere) == [true])
        #expect(a.config.exits.first { $0.id == a["Mine"].exit }?.onlyHere == true)
        #expect(try !(text(cloud)).contains("l.example"))
        // They get other names: it follows.
        var (c, d, sky) = try pair { $0.config.ruleLists = [{ var l = RuleList(name: "L"); l.domains = ["l.example"]; return l }()]; $0.config.folders = [Folder(name: "F")]; $0["One"].folder = "F" }
        c.add("Mine") { $0.lists = ["L"]; $0.onlyHere = true; $0.folder = "F" }
        c.config.groupFolders()
        try c.sync(&sky)
        d.config.ruleLists[0].name = "New"
        d.config.folders[0].name = "G"
        d["One"].folder = "G"
        try d.sync(&sky)
        try c.sync(&sky)
        #expect(c["Mine"].folder == "G" && c.config.folders.map(\.name) == ["G"])
        #expect(c["Mine"].lists.allSatisfy { n in c.config.ruleLists.contains { $0.name == n && $0.domains == ["l.example"] } })
    }

    /// A policy on all devices that uses something the others do not have.
    @Test func heldBack() throws {
        var (a, b, cloud) = try pair()
        a.config.ruleLists = [{ var l = RuleList(name: "Mine"); l.domains = ["mine.example"]; l.onlyHere = true; return l }()]
        a["One"].lists = ["Mine"]
        a["One"].domains = ["new.example"]
        a.add("New") { $0.lists = ["Mine"] }
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(a["One"].lists == ["Mine"] && b["One"].lists.isEmpty && b["One"].domains == ["one.example"] && b.names == ["One", "Two", "Three"])
        #expect(try !(text(cloud)).contains("ine.example\""))
        #expect(a.config.syncProblems(a["One"]) { _ in false } == [.uses(.list("Mine"), name: "Mine")])
        a.config.ruleLists[0].onlyHere = nil
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b["One"].lists == ["Mine"] && b["One"].domains == ["new.example"] && b.names == a.names)
        // Two versions of one list: each device uses its own.
        a.config.ruleLists[0].onlyHere = true
        a.config.ruleLists[0].domains = ["only.example"]
        a["One"].domains = ["newer.example"]
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b["One"].domains == ["newer.example"] && b.config.ruleLists[0].domains == ["mine.example"] && a.config.ruleLists[0].domains == ["only.example"])
    }

    @Test func rulesHere() throws {
        var (a, b, cloud) = try pair { $0["One"].mitm = ["one.example"] }
        a["One"].domains.append("mine.example")
        a["One"].mitm.insert("mine.example", at: 0)
        var h = RulesHere()
        (h.domains, h.mitm) = (["mine.example"], ["mine.example"])
        a["One"].rulesHere = h
        try a.sync(&cloud)
        #expect(try !text(cloud).contains("mine.example") && a["One"].rulesHere == h)
        try b.sync(&cloud)
        b["One"].domains.append("b.example")
        b["One"].mitm.append("b.example")
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a["One"].domains == ["one.example", "b.example", "mine.example"] && a["One"].mitm == ["mine.example", "one.example", "b.example"])
        // Theirs wait for a yes, this device's do not.
        #expect(a["One"].mitmHeld == true && a["One"].mitmAgreed?.lines == ["mine.example", "one.example"])
        #expect(try !(a.round(cloud).uploads))
        b.config.policies.removeAll { $0.name == "One" }
        try b.sync(&cloud)
        let said = try a.sync(&cloud)
        let left = try #require(a.config.policies.first { $0.domains == ["mine.example"] })
        #expect(!left.enabled && left.onlyHere == true && left.rulesHere == nil && left.mitm == ["mine.example"] && a.names.count == 3)
        #expect(said.contains { if case .rulesKept(name: "One", _) = $0 { true } else { false } })
        #expect(try !(text(cloud)).contains("mine.example"))
    }

    /// One that takes everything does not get above it by a change elsewhere.
    @Test func staysAboveACatchAll() throws {
        var (a, b, cloud) = try pair()
        a.add("Mine") { $0.onlyHere = true }
        try a.sync(&cloud)
        b.add("All") { $0.domains = []; $0.allTraffic = true }
        b.config.movePolicies(["All"], before: "One")
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.names == ["Mine", "All", "One", "Two", "Three"])
    }

    @Test func profilesAndDNS() throws {
        var (a, b, cloud) = try pair { d in
            d.config.addProfile(name: "Home")
            d.config.defaultProfile = d.config.profiles[0].id
            d.config.profiles[0].policies = d.config.policies.map(\.id)
        }
        a.dns = false
        a.config.blockDoT = "always"
        a.config.profiles[0].onlyHere = true
        a.config.setOn(false, policy: a["Two"].id, in: a.config.profiles[0].id)
        a.add("Mine") { $0.onlyHere = true }
        a.config.setOn(true, policy: a["Mine"].id, in: a.config.profiles[0].id)
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.config.profiles[0].policies.count == 3 && b.config.blockDoT != "always")
        #expect(a.config.profiles[0].policies.count == 3 && a.config.defaultProfile == a.config.profiles[0].id && a.config.blockDoT == "always")
        b.config.profiles.removeAll()
        b.config.defaultProfile = nil
        b.config.addProfile(name: "Home")
        b.config.dohCanary = true
        try b.sync(&cloud)
        let said = try a.sync(&cloud)
        #expect(a.config.profiles.count == 2 && a.config.defaultProfile == a.config.profiles.first { $0.onlyHere == true }?.id && a.config.dohCanary != true)
        #expect(Set(a.config.profiles.map { $0.name.lowercased() }).count == 2)
        #expect(!said.contains { if case .defaultProfileDeleted = $0 { true } else { false } })
        #expect(try !(a.round(cloud).uploads))
    }

    /// The others go on with a folder that this device has for itself.
    @Test func folderOfItsOwn() throws {
        var (a, b, cloud) = try pair { $0.config.folders = [Folder(name: "F")]; $0["One"].folder = "F" }
        a.config.setOnlyHere(.folder("F"), true)
        #expect(a["One"].onlyHere == true)
        try a.sync(&cloud)
        b.add("New") { $0.folder = "F" }
        b.config.folders.append({ var f = Folder(name: "Sub"); f.parent = "F"; return f }())
        b.config.groupFolders()
        for _ in 0..<2 { try b.sync(&cloud); try a.sync(&cloud) }
        #expect(a.names == ["One", "Two", "Three"] && a.config.folders.map(\.name) == ["F"])
        #expect(Set(b.names) == ["One", "Two", "Three", "New"] && b.config.folders.count == 2)
        a.config.setOnlyHere(.folder("F"), false)
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(a["New"].folder == "F" && a.config.folders.count == 2 && b.names == a.names && b.names.count == 4)
    }

    /// A policy that is only here stood in a folder that another device deletes.
    /// What was off with that folder does not come on.
    @Test(arguments: [true, false]) func offWithItsFolder(off: Bool) throws {
        var (a, b, cloud) = try pair { $0.config.folders = [Folder(name: "F")]; $0.config.addProfile(name: "Home") }
        a.add("Mine") { ($0.folder, $0.onlyHere) = ("F", true) }
        a.config.setOn(true, policy: a["Mine"].id, in: a.config.profiles[0].id)
        if off { a.config.folders[0].off = true }
        for _ in 0..<2 { try a.sync(&cloud); try b.sync(&cloud) }
        b.config.folders.removeAll()
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.config.folders.isEmpty && a["Mine"].id > 0 && a["Mine"].folder == nil)
        #expect(a["Mine"].enabled == !off && a.config.profiles[0].policies.contains(a["Mine"].id) == !off)
    }

    /// Three devices do many things in turn. Nothing that is kept on one gets into
    /// iCloud, none of it changes there, and the rest ends the same.
    @Test(arguments: 0..<24) func nothingGetsOut(seed: Int) throws {
        var rng = SyncTests.Seeded(state: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 | 1)
        var cloud: SyncDoc?
        var devices = [Device("A", "B", routers: ["r1"]), Device("A"), Device("B", "C")]
        devices[2].dns = false
        if seed % 3 == 0 { devices[1].switches = false }
        var made = 0
        // Its own things begin with the device's word.
        let words = ["zero", "uno", "eins"]
        func pick(_ n: Int) -> Int { n == 0 ? 0 : Int.random(in: 0..<n, using: &rng) }
        for step in 0..<50 {
            let i = pick(3), mine = words[i]
            for _ in 0...pick(3) {
                made += 1
                var c = devices[i].config
                let n = pick(c.policies.count)
                let own = Bool.random(using: &rng)
                switch c.policies.isEmpty ? 0 : pick(24) {
                case 0, 1, 2:
                    var p = Policy(id: c.nextPolicyID, name: own ? "\(mine)\(made)" : "p\(made)")
                    p.domains = [p.name + ".example"]
                    p.exit = c.exits.filter { ($0.onlyHere == true) == own }.randomElement(using: &rng)?.id ?? [Exit.directID, Exit.blockID].randomElement(using: &rng)
                    p.onlyHere = own ? true : nil
                    p.lists = c.ruleLists.filter { own || $0.onlyHere != true }.prefix(1).map(\.name)
                    c.policies.insert(p, at: pick(c.policies.count + 1))
                case 3, 4:
                    let p = c.policies.remove(at: n)
                    for k in c.profiles.indices { c.profiles[k].policies.removeAll { $0 == p.id } }
                case 5: c.policies[n].enabled.toggle()
                case 6: c.policies.shuffle(using: &rng)
                case 7, 8:
                    // One that all have gets another version here.
                    guard c.policies[n].onlyHere != true, c.policies[n].uid != nil else { break }
                    c.policies[n].onlyHere = true
                    c.policies[n].domains = ["\(mine)\(made).example"]
                    c.policies[n].rulesHere = nil
                case 9: c.policies[n].domains = [c.policies[n].onlyHere == true ? "\(mine)\(made).example" : "q\(made).example"]; c.policies[n].rulesHere = nil
                case 10, 11:
                    guard c.policies[n].onlyHere != true else { break }
                    c.policies[n].domains.append("\(mine)\(made).example")
                    c.policies[n].rulesHere = c.policies[n].rulesHere ?? RulesHere()
                    c.policies[n].rulesHere?.domains.append("\(mine)\(made).example")
                case 12, 13:
                    var e = c.newExit(named: own ? "\(mine) exit \(made)" : "Exit \(made)")
                    (e.tunnels, e.onlyHere) = ([c.tunnels[0].id], own ? true : nil)
                    c.exits.append(e)
                case 14: if let e = c.exits.randomElement(using: &rng), e.onlyHere != true || c.policies[n].onlyHere == true { c.policies[n].exit = e.id }
                case 15:
                    var l = RuleList(name: own ? "\(mine) list \(made)" : "List \(made)")
                    (l.domains, l.onlyHere) = ([own ? "\(mine)-l\(made).example" : "l\(made).example"], own ? true : nil)
                    c.ruleLists.append(l)
                case 16:
                    if let l = c.ruleLists.randomElement(using: &rng), l.onlyHere != true { c.ruleLists.removeAll { $0.name == l.name }; for k in c.policies.indices { c.policies[k].lists.removeAll { $0 == l.name } } }
                case 17, 18:
                    guard c.profiles.count < 4 else { break }
                    c.addProfile(name: own ? "\(mine) profile \(made)" : "Profile \(made)")
                    c.profiles[c.profiles.count - 1].onlyHere = own ? true : nil
                case 19: if let p = c.profiles.randomElement(using: &rng) { c.setOn(own, policy: c.policies[n].id, in: p.id) }
                case 20: if let p = c.profiles.randomElement(using: &rng) { c.defaultProfile = p.id }
                case 21:
                    c.policies[n].folder = [nil, "F", "G", "\(mine) folder"].randomElement(using: &rng)!
                    if let f = c.policies[n].folder, !c.folders.contains(where: { $0.name == f }) {
                        var new = Folder(name: f)
                        new.onlyHere = f.hasPrefix(mine) ? true : nil
                        c.folders.append(new)
                    }
                    if c.policies[n].folder?.hasPrefix(mine) == true { c.policies[n].domains = ["\(mine)\(made).example"]; c.policies[n].rulesHere = nil }
                case 22: if let p = c.profiles.randomElement(using: &rng), let e = c.exits.first(where: { $0.onlyHere != true }) { c.setExit(e.id, policy: c.policies[n].id, in: p.id) }
                default: c.blockDoT = [nil, "always", "auto"].randomElement(using: &rng)!
                }
                c.groupFolders()
                devices[i].config = c
            }
            let before = devices[i]
            if pick(4) > 0 { try devices[i].sync(&cloud) } else {
                let r = try before.round(cloud)
                (devices[i].config, devices[i].state) = (r.config, r.pulled)
            }
            try kept(before.config, devices[i].config, "seed \(seed) step \(step)")
            let said = try cloud.map { try text($0) } ?? ""
            for w in words { #expect(!said.contains(w), "seed \(seed) step \(step): \(w)") }
        }
        for _ in 0..<4 { for i in devices.indices { try devices[i].sync(&cloud) } }
        let end = try #require(cloud)
        for d in devices {
            let r = try d.round(cloud)
            #expect(!r.uploads, "seed \(seed)")
            #expect(r.config == d.config, "seed \(seed)")
            let there = d.config.policies.filter { !d.config.isOnlyHere($0) }
            #expect(there.compactMap(\.uid) == end.policies.keys("uid").filter { u in there.contains { $0.uid == u } }, "seed \(seed)")
            #expect(Set(end.policies.keys("uid")).isSubset(of: d.config.policies.compactMap(\.uid)), "seed \(seed)")
        }
    }

    /// Everything of this device is as it was, and the settings fit together.
    private func kept(_ old: ClientConfig, _ new: ClientConfig, _ at: String) throws {
        let now = Dictionary(new.policies.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        #expect(now.count == new.policies.count, "\(at)")
        for p in old.policies where old.isOnlyHere(p) {
            let q = try #require(now[p.id], "\(at): \(p.name)")
            #expect(q.domains == p.domains && q.enabled == p.enabled && q.name == p.name && q.lists == p.lists && q.exit == p.exit && new.isOnlyHere(q), "\(at): \(p.name)")
            for f in old.profiles { #expect(new.profiles.first { $0.id == f.id }.map { $0.policies.contains(p.id) } ?? true == f.policies.contains(p.id) || !new.profiles.contains { $0.id == f.id }, "\(at)") }
        }
        let order = old.policies.filter(old.isOnlyHere).map(\.id)
        #expect(Set(new.policies.map(\.id).filter(order.contains)) == Set(order), "\(at)")
        for e in old.exits where e.onlyHere == true { #expect(new.exits.contains { $0.id == e.id && $0.tunnels == e.tunnels && $0.name.hasPrefix(e.name) }, "\(at)") }
        for l in old.ruleLists where l.onlyHere == true { #expect(new.ruleLists.contains(l), "\(at)") }
        for p in old.policies where !p.here.isEmpty && !old.isOnlyHere(p) {
            let all = Set(new.policies.flatMap(\.domains))
            #expect(p.here.domains.allSatisfy(all.contains), "\(at)")
        }
        #expect(new.defaultProfile == old.defaultProfile || !old.isOnlyHere(.profile(old.profiles.first { $0.id == old.defaultProfile }?.uid ?? "")), "\(at)")
        // What the helper would refuse.
        let exits = Set(new.exits.map(\.id) + [Exit.directID, Exit.blockID]), lists = Set(new.ruleLists.map(\.name)), folders = Set(new.folders.map(\.name)), ids = Set(now.keys)
        #expect(Set(new.exits.map { $0.name.lowercased() }).count == new.exits.count && Set(new.exits.map(\.id)).count == new.exits.count && Set(new.exits.map(\.uid)).count == new.exits.count, "\(at)")
        #expect(Set(new.profiles.map { $0.name.lowercased() }).count == new.profiles.count && Set(new.profiles.map(\.id)).count == new.profiles.count, "\(at)")
        #expect(folders.count == new.folders.count && lists.count == new.ruleLists.count, "\(at)")
        for p in new.policies {
            #expect(p.exit.map(exits.contains) ?? true && p.lists.allSatisfy(lists.contains) && p.folder.map(folders.contains) ?? true, "\(at): \(p)")
        }
        for p in new.profiles { #expect((p.exits ?? [:]).allSatisfy { exits.contains($0.value) && ids.contains(Int($0.key) ?? 0) } && p.policies.allSatisfy(ids.contains), "\(at)") }
        #expect(new.defaultProfile.map { d in new.profiles.contains { $0.id == d } } ?? true, "\(at)")
        var c = new
        c.groupFolders()
        #expect(c == new, "\(at)")
    }

    private func listOf(_ name: String, _ sites: [String]) -> RuleList {
        var l = RuleList(name: name)
        l.domains = sites
        return l
    }

    /// What a router brought is only on this device, and gives way to things of
    /// its name that come from the others: the helper refuses two profiles with
    /// one name, and their policies would use the router's list.
    @Test func whatARouterBroughtGivesWay() throws {
        var a = Device(routers: ["r"]), b = Device(), cloud: SyncDoc?
        let from = Origin(router: "r", name: "Ads")
        a.config.ruleLists = [listOf("Ads", ["router.example"])]
        a.config.ruleLists[0].from = from
        var home = Profile(id: 1, name: "Home")
        home.from = Origin(router: "r")
        a.config.profiles = [home]
        a.add("Theirs") { p in
            p.lists = ["Ads"]
            p.from = Origin(router: "r", id: 1)
        }
        b.config.ruleLists = [listOf("Ads", ["own.example"])]
        b.config.profiles = [Profile(id: 1, name: "home")]
        b.add("Own") { $0.lists = ["Ads"] }
        try b.sync(&cloud)
        try a.sync(&cloud)
        func rules(_ name: String) -> [String] { a[name].lists.flatMap { a.config.rules(inList: $0) ?? [] } }
        #expect(rules("Own") == ["own.example"] && rules("Theirs") == ["router.example"])
        #expect(a.config.profiles.map(\.name).sorted() == ["Home 2", "home"])
    }

    /// A MITM list that a router's policy uses stays when another device deletes
    /// it, and does not go back to the others.
    @Test func aDeletedMITMListStaysAway() throws {
        var a = Device(routers: ["r"]), b = Device(), cloud: SyncDoc?
        a.config.mitmLists = [MITMList(name: "M", lines: ["a.example"])]
        a.add("Theirs") { p in
            p.mitmLists = ["M"]
            p.from = Origin(router: "r", id: 1)
        }
        try a.sync(&cloud)
        try b.sync(&cloud)
        b.config.mitmLists = []
        try b.sync(&cloud)
        for _ in 0..<3 {
            try a.sync(&cloud)
            #expect(cloud?.mitmLists.isEmpty == true && a.config.mitmLists.first?.onlyHere == true)
        }
    }

    /// A site that another device puts in a rule list is new traffic for the MITM
    /// rules of the policies that use the list.
    @Test func aChangedListWaits() throws {
        var a = Device(), b = Device(), cloud: SyncDoc?
        a.config.ruleLists = [listOf("L", ["a.example"])]
        a.add("All") { ($0.lists, $0.mitm) = (["L"], ["*"]) }
        a.add("Names") { ($0.lists, $0.mitm) = (["L"], ["a.example"]) }
        try a.sync(&cloud)
        try b.sync(&cloud)
        b.config.ruleLists[0].domains.append("bank.example")
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a["All"].mitmHeld == true && a["All"].mitmAgreed?.lines.contains("*") != true)
        #expect(a["Names"].mitmHeld == nil)
    }

    /// An exit that waits for a tunnel of this device says so, also where no
    /// exit has one: without that another device would let its traffic out.
    @Test func anExitThatWaitsSaysSo() throws {
        var a = Device(), cloud: SyncDoc?
        a.addExit("Way")
        a.config.exits[0].missing = [.elsewhere]
        a.add("One", exit: "Way")
        try a.sync(&cloud)
        #expect(cloud?.exits.first?[OwnTunnels.field] != nil)
    }

    /// An older app kept the empty parts of content rules: they are no change of
    /// this device, or what the others deleted meanwhile would come back.
    @Test func whatAnOlderAppKept() throws {
        var (a, b, cloud) = try pair { d in
            var rule = ContentRule()
            (rule.name, rule.pattern) = ("x", "y")
            d["Two"].content = [rule]
        }
        func empty(_ f: SyncFields) -> SyncFields {
            var f = f
            if case .array(let rules)? = f["content"] {
                f["content"] = .array(rules.map { .object(($0.fields ?? [:]).merging(["sites": .array([]), "apps": .array([])]) { old, _ in old }) })
            }
            return f
        }
        let kept = a.state
        #expect(kept.base?.policies.contains { $0["content"] != nil } == true)
        a.state.base?.policies = kept.base?.policies.map(empty) ?? []
        a.state.local.policies = kept.local.policies.map(empty)
        a.state = try JSONDecoder().decode(SyncState.self, from: JSONEncoder().encode(a.state))
        b.config.policies.removeAll { $0.name == "Two" }
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.names == ["One", "Three"] && cloud?.policies.count == 2)
    }

    /// The helper refuses settings with a used exit that has no way at all.
    @Test func aUsedExitWithoutAWayWaits() throws {
        var a = Device("Work"), cloud: SyncDoc?
        a.addExit("Way", "Work")
        a.add("One", exit: "Way")
        a.add("Mine")
        a.keep("Mine")
        try a.sync(&cloud)
        a.config.exits[0].tunnels = []
        try a.sync(&cloud)
        #expect(a.config.exits[0].missing?.isEmpty == false)
    }

    @Test func whatNoAppWritesIsRefused() throws {
        var d = SyncDoc()
        d.exits = [["uid": .string(Exit.blockID), "kind": .string("direct")]]
        #expect(throws: SyncError.unreadable) { try SyncDoc.read(d.data()) }
        d.exits = []
        for n in [-1, Int.max] {
            d.count = n
            #expect(throws: SyncError.unreadable) { try SyncDoc.read(d.data()) }
        }
        d.count = 7
        // What is empty says nothing.
        d.policies = [["uid": .string("u"), "content": .array([.object(["name": .string("x"), "sites": .array([])])])]]
        #expect(try SyncDoc.read(d.data()).policies[0]["content"] == .array([.object(["name": .string("x")])]))
    }

    /// The marks survive the loss of the sync's own file.
    @Test func withoutItsState() throws {
        var (a, b, cloud) = try pair()
        a.keep("Two")
        a["Two"].domains = ["mine.example"]
        a.add("Mine") { $0.onlyHere = true }
        try a.sync(&cloud)
        let saved = a.state.saved
        a.state = SyncState()
        (a.state.vault, a.state.saved) = (VaultState(), saved)
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(try !(text(cloud)).contains("ine.example\""))
        #expect(a["Two"].domains == ["mine.example"] && Set(a.names) == ["One", "Two", "Three", "Mine"] && a.names.count == 4 && b.names == ["One", "Two", "Three"])
    }
}

extension ClientConfig {
    /// Moves these in front of the other one; nil: to the end.
    fileprivate mutating func movePolicies(_ names: [String], before: String?) {
        let moved = policies.filter { names.contains($0.name) }
        policies.removeAll { names.contains($0.name) }
        policies.insert(contentsOf: moved, at: before.flatMap { n in policies.firstIndex { $0.name == n } } ?? policies.count)
    }
}
