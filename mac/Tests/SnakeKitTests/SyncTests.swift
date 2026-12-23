import Foundation
import Testing
@testable import SnakeKit

/// Policies through iCloud: devices with their own tunnels and routers.
@Suite struct SyncTests {
    /// A device and its last round.
    struct Device {
        var config = ClientConfig()
        var state = SyncState()

        init(tunnels: [String], routers: [String] = [], mode: String = Mode.isolated) {
            for t in tunnels { config.tunnels.append(Tunnel(id: "\(t)-here", name: t, type: TunnelType.wireGuard, conf: "secret")) }
            for r in routers { config.routers.append(RouterLink(key: r, name: "R\(r)")) }
            config.mode = mode
            config.profileSwitches = true
        }

        /// Reads and writes `cloud` as the app does.
        @discardableResult
        mutating func sync(_ cloud: inout SyncDoc?) throws -> [SyncNotice] {
            let r = try SyncRound(config, state: state, cloud: cloud)
            (config, state) = (r.config, r.done)
            if r.uploads { cloud = try SyncDoc.read(r.doc.data()) }
            return r.notices
        }

        mutating func add(_ name: String, tunnels: [String] = [], _ edit: (inout Policy) -> Void = { _ in }) {
            var p = Policy(id: config.nextPolicyID, name: name)
            p.tunnels = tunnels
            edit(&p)
            config.policies.append(p)
        }

        subscript(_ name: String) -> Policy {
            get { config.policies.first { $0.name == name } ?? Policy(id: -1, name: "none") }
            set { if let i = config.policies.firstIndex(where: { $0.name == name }) { config.policies[i] = newValue } }
        }

        var names: [String] { config.policies.map(\.name) }
    }

    @Test func aNewDeviceGetsThePolicies() throws {
        var cloud: SyncDoc?
        var mac = Device(tunnels: ["Home", "Work"]), phone = Device(tunnels: ["home"])
        mac.add("Bank", tunnels: ["Work-here", "Home-here"]) { $0.domains = ["bank.example"] }
        mac.add("Video", tunnels: ["Work-here"]) { $0.folder = "Fun" }
        mac.config.folders = [Folder(name: "Fun")]
        mac.config.addProfile(name: "Away")
        mac.config.setOn(true, policy: 2, in: 1)
        mac.config.defaultProfile = 1
        try mac.sync(&cloud)
        #expect(!String(decoding: try #require(cloud).data(), as: UTF8.self).contains("secret"))
        phone.add("Mine", tunnels: ["home-here"])
        try phone.sync(&cloud)
        try mac.sync(&cloud)
        #expect(phone.names == ["Bank", "Video", "Mine"])
        #expect(mac.names == phone.names)
        // "Work" is not on the phone: said, and never sent out directly.
        #expect(phone["Bank"].tunnels == ["home-here"])
        #expect(phone["Bank"].missing?.map(\.name) == ["Work"])
        #expect(phone["Video"].tunnels.isEmpty)
        #expect(phone.config.effective(phone["Video"]).killSwitch == true)
        #expect(phone.config.profiles.map(\.name) == ["Away"])
        #expect(Set(phone.config.profiles[0].policies) == [phone["Video"].id, phone["Mine"].id])
        #expect(phone.config.defaultProfile == phone.config.profiles[0].id)
        #expect(mac["Mine"].tunnels == ["Home-here"])
    }

    /// Two devices with "Home" and "Work", in step.
    func pair(_ edit: (inout Device) -> Void = { _ in }) throws -> (Device, Device, SyncDoc?) {
        var cloud: SyncDoc?
        var a = Device(tunnels: ["Home", "Work"], routers: ["r1"]), b = Device(tunnels: ["Home"])
        a.add("One", tunnels: ["Work-here", "Home-here"]) { $0.domains = ["one.example"] }
        a.add("Two", tunnels: ["Home-here"])
        edit(&a)
        try a.sync(&cloud)
        try b.sync(&cloud)
        try a.sync(&cloud)
        return (a, b, cloud)
    }

    @Test func differentPartsJoin() throws {
        var (a, b, cloud) = try pair()
        a["One"].domains.append("more.example")
        a["One"].leak = { var l = Leak(); l.blockQUIC = true; return l }()
        b["One"].enabled = false
        b["One"].leak = { var l = Leak(); l.webRTC = true; return l }()
        #expect(try a.sync(&cloud).isEmpty)
        #expect(try b.sync(&cloud).isEmpty)
        try a.sync(&cloud)
        for d in [a, b] {
            #expect(d["One"].domains == ["one.example", "more.example"])
            #expect(!d["One"].enabled)
            #expect(d["One"].leak?.blockQUIC == true && d["One"].leak?.webRTC == true)
        }
        #expect(a["One"].tunnels == ["Work-here", "Home-here"])
    }

    @Test func aClashKeepsBoth() throws {
        var (a, b, cloud) = try pair()
        a["One"].domains = ["a.example"]
        b["One"].domains = ["b.example"]
        try a.sync(&cloud)
        let said = try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(said == [.policyTwice(name: "One", copy: "One (other version)")])
        for d in [a, b] {
            #expect(d.names == ["One", "One (other version)", "Two"])
            #expect(d["One"].domains == ["a.example"])
            #expect(d["One (other version)"].domains == ["b.example"])
            #expect(!d["One (other version)"].enabled)
        }
    }

    @Test func theKillSwitchStaysOn() throws {
        var (a, b, cloud) = try pair()
        a["Two"].killSwitch = true
        b["Two"].killSwitch = false
        try a.sync(&cloud)
        #expect(try b.sync(&cloud).isEmpty)
        #expect(b["Two"].killSwitch == true)
    }

    @Test func aChangeBeatsADelete() throws {
        var (a, b, cloud) = try pair { d in
            d.config.addProfile(name: "P")
            d.config.setOn(true, policy: 1, in: 1)
            d.config.setOn(true, policy: 2, in: 1)
        }
        a.config.policies.removeAll()
        a.config.profiles[0].policies = []
        b["Two"].domains = ["two.example"]
        try a.sync(&cloud)
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.names == ["Two"] && b.names == ["Two"])
        // It is still on where it was on.
        #expect(a.config.profiles[0].policies == [a["Two"].id])
        #expect(b.config.profiles[0].policies == [b["Two"].id])
    }

    @Test func tunnelsKeepTheirPlace() throws {
        var (a, b, cloud) = try pair()
        // The phone lacks "Work" and adds another tunnel.
        b.config.tunnels.append(Tunnel(id: "t", name: "Tokyo", type: TunnelType.wireGuard, conf: ""))
        b["One"].tunnels.append("t")
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a["One"].tunnels == ["Work-here", "Home-here"])
        #expect(a["One"].missing?.map(\.name) == ["Tokyo"])
        // Taken out on the phone though it is not there.
        b["One"].missing = nil
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a["One"].tunnels == ["Home-here"])
        // Imported now: it is the one by its name.
        a.config.tunnels.append(Tunnel(id: "x", name: "tokyo", type: TunnelType.wireGuard, conf: ""))
        try a.sync(&cloud)
        #expect(a["One"].tunnels == ["Home-here", "x"] && a["One"].missing == nil)
        // One picked by hand.
        try b.sync(&cloud)
        #expect(b["One"].tunnels == ["Home-here", "t"])
    }

    @Test func deletingATunnelIsForThisDevice() throws {
        var (a, b, cloud) = try pair()
        a["Two"].tunnels = []
        a["Two"].kind = .direct
        a["One"].tunnels = ["Work-here"]
        a.config.removeTunnel(id: "Home-here")
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b["One"].tunnels == ["Home-here"])
        #expect(a["One"].tunnels == ["Work-here"] && a["One"].missing?.map(\.name) == ["Home"])
    }

    @Test func forgettingARouterIsForThisDevice() throws {
        var (a, b, cloud) = try pair { d in
            d["One"].action = "via"
            d["One"].via = "r1"
            d["Two"].atRouters = ["r1": Place(action: .direct)]
            d.config.addProfile(name: "Home")
            d.config.link(router: "r1", to: 1)
        }
        #expect(b["One"].missing?.contains { $0.kind == Missing.router && $0.name == "Rr1" } == true)
        #expect(b["Two"].atRouters == nil && b.config.profiles[0].routers.isEmpty)
        b.config.routers.append(RouterLink(key: "r1"))
        try b.sync(&cloud)
        #expect(b["Two"].atRouters?["r1"]?.kind == .direct && b["One"].missing?.contains { $0.kind == Missing.router } != true)
        #expect(b.config.profiles[0].routers == ["r1"])
        a.config.forgetRouter(key: "r1")
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b["One"].via == "r1" && b["Two"].atRouters?["r1"]?.kind == .direct)
        #expect(b.config.profiles[0].routers == ["r1"])
        #expect(a["One"].missing?.contains { $0.kind == Missing.router } == true)
    }

    @Test func aPolicyWithNoWayHereIsBlocked() throws {
        var cloud: SyncDoc?
        var a = Device(tunnels: [], routers: ["r1"], mode: Mode.connected), b = Device(tunnels: [])
        a.add("Only there") { $0.otherRouters = Place(action: .routerPolicy, routerPolicy: "VPN") }
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(a["Only there"].missing == nil)
        #expect(b["Only there"].missing == [Missing(kind: Missing.choice)])
        #expect(try !SyncRound(b.config, state: b.state, cloud: cloud).uploads)
    }

    @Test func whatANewerAppAddsStays() throws {
        var (a, b, cloud) = try pair()
        cloud?.policies[0]["future"] = .string("x")
        cloud?.policies[0]["leak"] = .object(["later": .bool(true)])
        b["One"].leak = { var l = Leak(); l.blockQUIC = true; return l }()
        try b.sync(&cloud)
        a["One"].domains = []
        try a.sync(&cloud)
        #expect(cloud?.policies[0]["future"] == .string("x"))
        #expect(cloud?.policies[0]["leak"] == .object(["later": .bool(true), "block_quic": .bool(true)]))
        #expect(throws: SyncError.newerApp) { try SyncDoc.read(Data(#"{"format":2,"policies":7}"#.utf8)) }
    }

    @Test func whatItCannotReadStopsTheRound() throws {
        let (a, _, cloud) = try pair()
        for edit: (inout SyncDoc) -> Void in [
            { $0.policies[1]["domains"] = .int(3) },
            { $0.folders = [["name": .string("F"), "leak": .int(1)]] },
            { $0.lists = [["name": .string("L"), "domains": .bool(true)]] },
            { $0.global = ["kill_switch": .string("odd")] },
        ] {
            var odd = try #require(cloud)
            edit(&odd)
            #expect(throws: SyncError.unreadable) { try SyncRound(a.config, state: a.state, cloud: odd) }
        }
        for edit: (inout SyncDoc) -> Void in [
            { $0.policies[1]["uid"] = nil },
            { $0.profiles = [["uid": .string("x")]] },
            { $0.folders = [["name": .string("  ")]] },
        ] {
            var odd = try #require(cloud)
            edit(&odd)
            #expect(throws: SyncError.unreadable) { try SyncDoc.read(odd.data()) }
        }
    }

    // What a review found.

    @Test func policiesStayOnWhenTheFirstProfileArrives() throws {
        var cloud: SyncDoc?
        var mac = Device(tunnels: ["Home"]), phone = Device(tunnels: ["Home"])
        mac.add("Video", tunnels: ["Home-here"])
        mac.config.addProfile(name: "Away")
        mac.config.setOn(true, policy: 1, in: 1)
        mac.config.defaultProfile = 1
        try mac.sync(&cloud)
        phone.add("Bank", tunnels: ["Home-here"]) { $0.domains = ["bank.example"] }
        phone.add("Off", tunnels: ["Home-here"]) { $0.enabled = false }
        try phone.sync(&cloud)
        try mac.sync(&cloud)
        for d in [mac, phone] {
            #expect(d.config.isOn(d["Bank"].id, in: d.config.defaultProfile))
            #expect(!d.config.isOn(d["Off"].id, in: d.config.defaultProfile))
        }
    }

    @Test func whatRanGoesOnInTheOtherProfile() throws {
        var cloud: SyncDoc?
        var a = Device(tunnels: ["Home"]), b = Device(tunnels: ["Home"])
        a.add("Video", tunnels: ["Home-here"])
        a.config.addProfile(name: "Away")
        a.config.setOn(true, policy: 1, in: 1)
        a.config.defaultProfile = 1
        b.add("Straight") { $0.kind = .direct }
        b.add("Bank", tunnels: ["Home-here"]) { $0.enabled = false }
        b.config.addProfile(name: "Travel")
        b.config.setOn(true, policy: 2, in: 1)
        b.config.defaultProfile = 1
        try a.sync(&cloud)
        try b.sync(&cloud)
        try a.sync(&cloud)
        for d in [a, b] {
            #expect(d.config.profiles.count == 2)
            #expect(d.config.isOn(d["Bank"].id, in: d.config.defaultProfile))
            #expect(!d.config.isOn(d["Straight"].id, in: d.config.defaultProfile))
        }
    }

    @Test func aFolderDoesNotPullAPolicyForAllUp() throws {
        for later in [false, true] {
            var cloud: SyncDoc?
            var a = Device(tunnels: ["Home"]), b = Device(tunnels: ["Home"])
            a.config.folders = [Folder(name: "General")]
            func rest(_ d: inout Device) { d.add("Rest") { $0.kind = .direct; $0.allTraffic = true; $0.folder = "General" } }
            a.add("Video", tunnels: ["Home-here"]) { $0.folder = "General"; $0.domains = ["v.example"] }
            if later {
                try a.sync(&cloud)
                try b.sync(&cloud)
            }
            rest(&a)
            b.add("Bank", tunnels: ["Home-here"]) { $0.domains = ["bank.example"] }
            b.add("Ads") { $0.kind = .block; $0.domains = ["ads.example"] }
            try a.sync(&cloud)
            try b.sync(&cloud)
            try a.sync(&cloud)
            #expect(a.names == ["Bank", "Ads", "Video", "Rest"] && b.names == a.names)
            // Put below it by hand: that is what the person wants.
            a.config.policies = [a["Video"], a["Rest"], a["Bank"], a["Ads"]]
            try a.sync(&cloud)
            try b.sync(&cloud)
            #expect(b.names == ["Video", "Rest", "Bank", "Ads"])
        }
    }

    @Test func whatWasBelowAPolicyForAllStaysThere() throws {
        // Both changed the one for all, which is in a folder.
        var (a, b, cloud) = try pair { d in
            d.config.folders = [Folder(name: "F")]
            d.config.policies = []
            d.add("All", tunnels: ["Home-here"]) { $0.allTraffic = true; $0.folder = "F" }
            d.add("Dir") { $0.kind = .direct; $0.domains = ["dir.example"] }
        }
        a["All"].selection = "latency"
        b["All"].selection = "other"
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.names == ["All", "All (other version)", "Dir"])
        a.add("New") { $0.kind = .direct; $0.domains = ["new.example"] }
        try a.sync(&cloud)
        #expect(a.names == ["All", "All (other version)", "Dir", "New"])
        // A second one for all in that folder.
        b.add("More", tunnels: ["Home-here"]) { $0.allTraffic = true; $0.folder = "F" }
        a.add("Late") { $0.kind = .direct; $0.domains = ["late.example"] }
        b.config.groupFolders()
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.names.first == "All" && a.names.last == "Late")
        // One that is off hides nothing.
        (a, b, cloud) = try pair { d in
            d.config.folders = [Folder(name: "F")]
            d.config.policies = []
            d.add("Old", tunnels: ["Home-here"]) { $0.allTraffic = true; $0.folder = "F"; $0.enabled = false }
        }
        a.add("New", tunnels: ["Home-here"]) { $0.domains = ["new.example"] }
        b.add("AllB") { $0.kind = .direct; $0.allTraffic = true; $0.folder = "F" }
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.names == ["New", "Old", "AllB"])
        // One came to take all on one device, while the other moved it up.
        (a, b, cloud) = try pair { $0.add("Dir") { $0.kind = .direct; $0.domains = ["dir.example"] } }
        a.config.policies = [a["Dir"], a["One"], a["Two"]]
        b["Dir"].allTraffic = true
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.names == ["One", "Dir", "Two"])
        // A new one in a folder that one device put below.
        (a, b, cloud) = try pair { d in
            d.config.folders = [Folder(name: "G")]
            d.config.policies = []
            d.add("Dir") { $0.kind = .direct; $0.domains = ["dir.example"]; $0.folder = "G" }
        }
        a.add("All", tunnels: ["Home-here"]) { $0.allTraffic = true }
        a.config.policies.reverse()
        b.add("New", tunnels: ["Home-here"]) { $0.domains = ["new.example"]; $0.folder = "G" }
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.names.first == "All")
    }

    @Test func aDirectPolicyTakesNoMoreThanItDid() throws {
        var (a, b, cloud) = try pair()
        a["One"].kind = .direct
        b["One"].allTraffic = true
        try a.sync(&cloud)
        #expect(try b.sync(&cloud).count == 1)
        #expect(b["One"].kind == .direct && b["One"].allTraffic != true)
        #expect(b["One (other version)"].allTraffic == true && b["One (other version)"].kind == .tunnel)
    }

    @Test func aTagAndItsRuleStayTogether() throws {
        var (a, b, cloud) = try pair { $0["One"].apps = ["[tag=s]:/Applications/Safari.app"] }
        a["One"].apps = []
        b["One"].domains.append("app[tag=s]:x.example")
        try a.sync(&cloud)
        #expect(try b.sync(&cloud).count == 1)
        #expect(b["One"].apps.isEmpty && b["One"].domains == ["one.example"])
    }

    @Test func forgettingARouterKeepsOtherChanges() throws {
        var (a, b, cloud) = try pair { d in
            d["Two"].kind = .direct
            d["Two"].atRouters = ["r1": Place(action: .tunnel)]
        }
        a.config.forgetRouter(key: "r1")
        a["Two"].kind = .block
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(a["Two"].kind == .block && b["Two"].kind == .block)
        b.config.routers.append(RouterLink(key: "r1"))
        try b.sync(&cloud)
        #expect(b["Two"].atRouters?["r1"]?.kind == .tunnel)
    }

    /// A policy blocked because its router's tunnel was deleted stays so
    /// through rounds and saves, until it has a way again.
    @Test func aDeletedTunnelToARouterStaysBlocked() throws {
        var (a, _, cloud) = try pair { d in
            d.config.mode = Mode.connected
            d.config.routers[0].tunnel = "Home-here"
            d.config.routers.append(RouterLink(key: "r2", name: "R2"))
            d.config.tunnels.append(Tunnel(id: "off", name: "Off", type: TunnelType.wireGuard, enabled: false, conf: "secret"))
            d.add("Spare off", tunnels: ["off"]) { p in
                p.awayAction = .via
                p.via = "r1"
            }
            d.add("Router's") { p in
                p.atRouters = ["r2": Place(action: .routerPolicy)]
                p.otherRouters = Place(action: .via, via: "r1")
            }
        }
        let names = ["Spare off", "Router's"], choice = [Missing(kind: Missing.choice)]
        #expect(names.allSatisfy { a[$0].missing == nil })
        a.config.removeTunnel(id: "Home-here", leaving: Missing(kind: Missing.tunnel, id: "Home-here", name: "Home", type: TunnelType.wireGuard))
        #expect(names.allSatisfy { a[$0].missing == choice })
        try a.sync(&cloud)
        #expect(names.allSatisfy { a[$0].missing == choice })
        var old = a.config
        a["Spare off"].domains = ["one.example"]
        a.config.tidyMissing(since: old)
        #expect(names.allSatisfy { a[$0].missing == choice })
        // A way again: its own tunnel on, or one to the router.
        old = a.config
        a.config.tunnels[a.config.tunnels.firstIndex { $0.id == "off" }!].enabled = true
        a.config.tidyMissing(since: old)
        #expect(a["Spare off"].missing == nil && a["Router's"].missing == choice)
        a.config.routers[0].tunnel = "off"
        try a.sync(&cloud)
        #expect(names.allSatisfy { a[$0].missing == nil })
    }

    @Test func aRouterWithNoTunnelHereIsNotDirect() throws {
        var (a, b, cloud) = try pair { d in
            d.config.routers[0].tunnel = "Work-here"
            d.add("Via") { p in
                p.awayAction = .via
                p.via = "r1"
            }
        }
        #expect(a["Via"].missing == nil)
        b.config.routers.append(RouterLink(key: "r1"))
        try b.sync(&cloud)
        #expect(b["Via"].missing == [Missing(kind: Missing.choice)])
        try b.sync(&cloud)
        #expect(b["Via"].missing == [Missing(kind: Missing.choice)])
        b.config.routers[0].tunnel = "Home-here"
        try b.sync(&cloud)
        #expect(b["Via"].missing == nil)
        // Made here that way: the person's own choice.
        a.config.routers.append(RouterLink(key: "r2"))
        a.add("Own") { p in
            p.awayAction = .via
            p.via = "r2"
        }
        try a.sync(&cloud)
        #expect(a["Own"].missing == nil)
    }

    @Test func nothingFallsBelowAPolicyThatTakesAll() throws {
        var cloud: SyncDoc?
        var a = Device(tunnels: ["Home"]), b = Device(tunnels: ["Home"])
        a.add("Rest", tunnels: ["Home-here"]) { $0.allTraffic = true }
        b.add("Ads") { $0.kind = .block; $0.domains = ["ads.example"] }
        b.add("Bank", tunnels: ["Home-here"]) { $0.domains = ["bank.example"] }
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.names == ["Ads", "Bank", "Rest"])
        try a.sync(&cloud)
        a.config.policies.removeAll { $0.name == "Rest" }
        try a.sync(&cloud)
        try b.sync(&cloud)
        a.add("New") { $0.kind = .block; $0.domains = ["new.example"] }
        b.add("All", tunnels: ["Home-here"]) { $0.allTraffic = true }
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.names == ["Ads", "Bank", "New", "All"])
    }

    @Test func foldersKeepTheirKillSwitch() throws {
        func start() throws -> (Device, Device, SyncDoc?) {
            try pair { d in
                d.config.folders = [Folder(name: "P")]
                d.config.folders[0].killSwitch = true
                d.config.ruleLists = [RuleList(name: "L")]
                d["One"].folder = "P"
                d["One"].lists = ["L"]
            }
        }
        // Deleted here, and a folder made in it there.
        var (a, b, cloud) = try start()
        a["One"].folder = nil
        a.config.folders = []
        var sub = Folder(name: "Sub")
        sub.parent = "P"
        b.config.folders.append(sub)
        b["Two"].folder = "Sub"
        b.config.groupFolders()
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.config.effective(b["Two"]).killSwitch == true)
        // Renamed here, and changed there; both ways round.
        for first in 0..<2 {
            (a, b, cloud) = try start()
            a.config.folders[0].name = "Q"
            a["One"].folder = "Q"
            a.config.ruleLists[0].name = "M"
            a["One"].lists = ["M"]
            b.config.folders[0].tunnels = ["Home-here"]
            b.config.ruleLists[0].domains = ["secret.example"]
            b["Two"].folder = "P"
            b.config.groupFolders()
            if first == 0 { try a.sync(&cloud) } else { try b.sync(&cloud) }
            if first == 0 { try b.sync(&cloud) } else { try a.sync(&cloud) }
            try a.sync(&cloud)
            try b.sync(&cloud)
            for d in [a, b] {
                #expect(d.config.folders.map(\.name) == ["Q"] && d.config.folders[0].tunnels?.count == 1 && d.config.folders[0].killSwitch == true)
                #expect(d["Two"].folder == "Q")
                #expect(d.config.ruleLists.map(\.name) == ["M"] && d.config.ruleLists[0].domains == ["secret.example"])
            }
        }
    }

    @Test func aRoundThatWasNotWrittenDownIsNoClash() throws {
        var (a, b, cloud) = try pair()
        a["Two"].tunnels = ["Work-here", "Home-here"]
        try a.sync(&cloud)
        b.config = try SyncRound(b.config, state: b.state, cloud: cloud).config
        #expect(try b.sync(&cloud).isEmpty)
        #expect(b.names == ["One", "Two"])
        try a.sync(&cloud)
        #expect(a["Two"].tunnels == ["Work-here", "Home-here"])
    }

    @Test func aLongListIsNoWork() throws {
        var (a, b, cloud) = try pair()
        var l = RuleList(name: "Long")
        l.domains = (0..<20_000).map { "site\($0).example" }
        a.config.ruleLists = [l]
        let start = Date()
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.config.ruleLists.first?.domains.count == 20_000)
        #expect(Date().timeIntervalSince(start) < 20)
    }

    @Test func theSameOnBothIsOne() throws {
        var cloud: SyncDoc?
        var a = Device(tunnels: ["Home"]), b = Device(tunnels: ["Home"])
        for i in 0..<2 {
            var d = i == 0 ? a : b
            d.add("Same", tunnels: ["Home-here"]) { $0.domains = ["x.example"] }
            d.add("Own \(i)", tunnels: ["Home-here"])
            d.config.addProfile(name: i == 0 ? "Trip" : "trip ")
            d.config.setOn(true, policy: 1 + i, in: 1)
            if i == 0 { a = d } else { b = d }
        }
        let id = b["Same"].id
        try a.sync(&cloud)
        #expect(try b.sync(&cloud).isEmpty)
        try a.sync(&cloud)
        #expect(a.names == ["Same", "Own 1", "Own 0"] && b.names == a.names)
        #expect(b["Same"].id == id)
        #expect(b.config.profiles.count == 1 && b.config.profiles[0].policies.count == 2)
    }

    @Test func anEmptiedCloudDeletesNothing() throws {
        var (a, b, cloud) = try pair()
        cloud = nil
        a["One"].domains = ["new.example"]
        try a.sync(&cloud)
        #expect(cloud?.policies.count == 2)
        try b.sync(&cloud)
        #expect(b.names == ["One", "Two"] && b["One"].domains == ["new.example"])
    }

    @Test func aFailedUploadIsMadeLater() throws {
        var (a, b, cloud) = try pair()
        a["One"].domains = ["a.example"]
        b["One"].enabled = false
        try a.sync(&cloud)
        // Saved here, and the upload failed.
        let r = try SyncRound(b.config, state: b.state, cloud: cloud)
        (b.config, b.state) = (r.config, r.pulled)
        #expect(r.uploads && b["One"].domains == ["a.example"])
        a["One"].domains = ["again.example"]
        try a.sync(&cloud)
        #expect(try b.sync(&cloud).isEmpty)
        try a.sync(&cloud)
        #expect(!a["One"].enabled && !b["One"].enabled && b["One"].domains == ["again.example"])
        // Saved here, and nothing kept of the round: the same is no clash.
        a["Two"].domains = ["two.example"]
        try a.sync(&cloud)
        b.config = try SyncRound(b.config, state: b.state, cloud: cloud).config
        #expect(try b.sync(&cloud).isEmpty)
        #expect(b.names == ["One", "Two"])
    }

    @Test func listsAndFoldersInUseStay() throws {
        var (a, b, cloud) = try pair { d in
            var l = RuleList(name: "News")
            l.domains = ["news.example"]
            d.config.ruleLists = [l]
            d.config.folders = [Folder(name: "F"), Folder(name: "G")]
        }
        a.config.ruleLists = []
        a.config.folders = []
        b["One"].lists = ["News"]
        b["One"].folder = "F"
        b.config.folders[0].parent = nil
        try a.sync(&cloud)
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.config.ruleLists.first?.domains == ["news.example"])
        #expect(a["One"].folder == "F" && a.config.folders.map(\.name) == ["F"])
    }

    /// Several devices change things at random and hear of each other late:
    /// they end the same, and nothing is lost that nobody deleted.
    /// One seed after another: it is all computing, and side by side they
    /// took every thread for seconds, which made tests that measure time fail.
    @Test(.serialized, arguments: 0..<6) func devicesEndTheSame(seed: Int) throws {
        var rng = Seeded(state: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 | 1)
        var cloud: SyncDoc?
        var devices = [
            Device(tunnels: ["A", "B", "C"], routers: ["r1", "r2"], mode: Mode.connected),
            Device(tunnels: ["A"], routers: ["r1"]),
            Device(tunnels: ["B", "D"]),
        ]
        var made = 0, deleted = Set<String>(), all = Set<String>()
        for _ in 0..<40 {
            let i = Int.random(in: 0..<3, using: &rng)
            for _ in 0..<Int.random(in: 1...3, using: &rng) {
                let d = devices[i].config
                let n = d.policies.isEmpty ? 0 : Int.random(in: 0..<d.policies.count, using: &rng)
                let tunnel = d.tunnels.randomElement(using: &rng)
                let kind = d.policies.isEmpty ? 0 : Int.random(in: 0..<16, using: &rng)
                switch kind {
                case 0, 1:
                    made += 1
                    devices[i].add("p\(made)", tunnels: [tunnel?.id ?? ""].filter { !$0.isEmpty }) { $0.domains = ["p\(made).example"] }
                    if tunnel == nil { devices[i].config.policies[devices[i].config.policies.count - 1].kind = .block }
                    all.insert("p\(made).example")
                case 2:
                    let p = devices[i].config.policies.remove(at: n)
                    deleted.formUnion(p.domains)
                case 3: devices[i].config.policies[n].enabled.toggle()
                case 4: devices[i].config.policies[n].killSwitch = [nil, true, false].randomElement(using: &rng)!
                case 5: devices[i].config.policies[n].cidrs = ["10.\(Int.random(in: 0...3, using: &rng)).0.0/16"]
                case 6: devices[i].config.policies.shuffle(using: &rng)
                case 7: if let tunnel { devices[i].config.policies[n].tunnels = [tunnel.id] }
                case 8:
                    devices[i].config.policies[n].folder = [nil, "F", "G"].randomElement(using: &rng)!
                    devices[i].config.movePolicy(d.policies[n].id, folder: devices[i].config.policies[n].folder)
                case 9: devices[i].config.global = { var s = PolicySettings(); s.killSwitch = Bool.random(using: &rng); s.tunnels = tunnel.map { [$0.id] }; return s }()
                case 10: if d.profiles.count < 3 { devices[i].config.addProfile(name: "P\(Int.random(in: 0...5, using: &rng))\(d.profiles.count)") }
                case 11: if let p = d.profiles.randomElement(using: &rng) { devices[i].config.setOn(Bool.random(using: &rng), policy: d.policies[n].id, in: p.id) }
                case 12: if let p = d.profiles.randomElement(using: &rng), let r = d.routers.randomElement(using: &rng) { devices[i].config.link(router: r.key, to: p.id) }
                case 13: if let r = d.routers.randomElement(using: &rng) { devices[i].config.policies[n].atRouters = [r.key: Place(action: .block)] }
                case 14: if let r = d.routers.first { devices[i].config.policies[n].awayAction = .via; devices[i].config.policies[n].via = r.key }
                default: if let t = tunnel, Int.random(in: 0..<4, using: &rng) == 0 { devices[i].config.removeTunnel(id: t.id) }
                }
                devices[i].config.groupFolders()
                // As the helper does with what names a tunnel that is gone.
                let ids = Set(devices[i].config.tunnels.map(\.id))
                for j in devices[i].config.policies.indices { devices[i].config.policies[j].tunnels.removeAll { !ids.contains($0) } }
            }
            switch Int.random(in: 0..<4, using: &rng) {
            case 0: break
            case 1:
                let r = try SyncRound(devices[i].config, state: devices[i].state, cloud: cloud)
                (devices[i].config, devices[i].state) = (r.config, r.pulled)
            default: try devices[i].sync(&cloud)
            }
            try check(devices[i].config)
        }
        for _ in 0..<2 { for i in devices.indices { try devices[i].sync(&cloud) } }
        let end = try #require(cloud)
        for d in devices {
            let r = try SyncRound(d.config, state: d.state, cloud: cloud)
            #expect(!r.uploads)
            #expect(r.config == d.config)
            #expect(d.config.policies.compactMap(\.uid) .sorted() == end.policies.keys("uid").sorted())
            #expect(d.config.profiles.map(\.name) == devices[0].config.profiles.map(\.name))
            let has = Set(d.config.policies.flatMap(\.domains))
            #expect(all.subtracting(deleted).isSubset(of: has))
            try check(d.config)
        }
    }

    /// What the helper would refuse, and what must never go out directly.
    func check(_ c: ClientConfig) throws {
        #expect(Set(c.policies.map(\.id)).count == c.policies.count)
        #expect(Set(c.policies.map(\.uid)).count == c.policies.count || c.policies.contains { $0.uid == nil })
        #expect(Set(c.profiles.map { $0.name.lowercased() }).count == c.profiles.count)
        let links = c.profiles.flatMap(\.routers)
        #expect(Set(links).count == links.count)
        let routers = Set(c.routers.map(\.key))
        for p in c.policies {
            #expect((p.atRouters ?? [:]).keys.allSatisfy(routers.contains))
            let e = c.effective(p)
            #expect((e.missing ?? []).isEmpty || e.killSwitch == true)
            if let v = p.via, !routers.contains(v) { #expect(p.missing?.contains { $0.id == v } == true) }
        }
    }

    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
    }
}
