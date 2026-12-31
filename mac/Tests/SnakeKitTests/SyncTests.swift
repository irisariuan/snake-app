import Foundation
import Testing
@testable import SnakeKit

/// Policies through iCloud: devices with their own tunnels and routers.
@Suite struct SyncTests {
    /// A device and its last round.
    struct Device {
        var config = ClientConfig()
        var state = SyncState()
        /// What policies share, chosen since the last round.
        var shares: [String: PolicyTunnels] = [:]
        private static let safe = MemorySafe()

        /// Saves its tunnels in iCloud; other devices leave those there.
        mutating func share() {
            state.vault = state.vault ?? VaultState()
            state.saved = Set(config.tunnels.map(\.id))
        }

        func round(_ cloud: SyncDoc?) throws -> SyncRound { try SyncRound(config, state: state, cloud: cloud, shares: shares, safe: Self.safe) }

        init(tunnels: [String], routers: [String] = [], mode: String = Mode.isolated) {
            for t in tunnels { config.tunnels.append(Tunnel(id: "\(t)-here", name: t, type: TunnelType.wireGuard, conf: "secret \(t)")) }
            for r in routers { config.routers.append(RouterLink(key: r, name: "R\(r)")) }
            config.mode = mode
            config.profileSwitches = true
        }

        /// Reads and writes `cloud` as the app does.
        @discardableResult
        mutating func sync(_ cloud: inout SyncDoc?) throws -> [SyncNotice] {
            let r = try round(cloud)
            (config, state, shares) = (r.config, r.done, [:])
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
        mac.share()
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
        // The phone's tunnel is its own: said, and not sent directly either.
        #expect(mac["Mine"].tunnels.isEmpty && mac["Mine"].missing == [.elsewhere])
        #expect(mac.config.effective(mac["Mine"]).killSwitch == true)
    }

    /// The rules of the MITM tab come along, but open nothing on another
    /// device before its person agrees, also when it is switched on later.
    @Test func interceptionRulesWait() throws {
        var (a, b, cloud) = try pair()
        a["One"].mitm = ["one.example"]
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b["One"].mitm == ["one.example"] && b["One"].mitmHeld == true && b["Two"].mitmHeld == nil)
        #expect(!String(decoding: try #require(cloud).data(), as: UTF8.self).contains("mitm_held"))
        // Another change leaves them waiting, and a yes stays one.
        a["One"].domains = ["other.example"]
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b["One"].domains == ["other.example"] && b["One"].mitmHeld == true)
        b["One"].mitmHeld = nil
        let uploads = try b.round(cloud).uploads
        #expect(!uploads)
        a["One"].name = "Uno"
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b["Uno"].mitm == ["one.example"] && b["Uno"].mitmHeld == nil && a["Uno"].mitmHeld == nil)
        // Its own changes wait nowhere here.
        b["Uno"].setSites("two.example")
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(b["Uno"].mitmHeld == nil && a["Uno"].mitm == ["two.example"] && a["Uno"].mitmHeld == true)
        // Every site of a policy means others once the policy takes others.
        a["Uno"].mitmHeld = nil
        a["Uno"].mitm = ["** # all"]
        try a.sync(&cloud)
        try b.sync(&cloud)
        b["Uno"].mitmHeld = nil
        a["Uno"].domains = ["bank.example"]
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b["Uno"].mitm == ["** # all"] && b["Uno"].mitmHeld == true)
    }

    /// While new rules wait, those agreed to before go on.
    @Test func agreedRulesGoOn() throws {
        var (a, b, cloud) = try pair {
            $0.config.mitmLists = [MITMList(name: "L", lines: ["list.example"])]
            $0["One"].mitm = ["**", "one.example"]
            $0["One"].mitmLists = ["L"]
        }
        func step() throws { try a.sync(&cloud); try b.sync(&cloud) }
        // It never used any.
        #expect(b["One"].mitmHeld == true && b["One"].mitmAgreed == nil)
        a["One"].mitm.append("two.example")
        try step()
        #expect(b["One"].mitmHeld == true && b["One"].mitmAgreed == nil)
        b["One"].useMITM()
        let lines = ["**", "one.example", "two.example", "list.example"]
        a["One"].mitm = ["evil.example"]
        a["One"].content = [ContentRule(pattern: "x")]
        try step()
        #expect(b["One"].mitm == ["evil.example"] && b["One"].mitmHeld == true && b["One"].mitmAgreed?.lines == lines && b["One"].mitmAgreed?.content == [])
        #expect(!String(decoding: try #require(cloud).data(), as: UTF8.self).contains("mitm_agreed"))
        // Not what came in between.
        a["One"].mitm = ["worse.example"]
        a.config.mitmLists[0].lines = ["*.example"]
        try step()
        #expect(b["One"].mitmAgreed?.lines == lines && b["One"].mitmHeld == true)
        let uploads = try b.round(cloud).uploads
        #expect(!uploads && a["One"].mitmHeld == nil && a["One"].mitmAgreed == nil)
        // Taken back there: nothing waits here.
        (a["One"].mitm, a["One"].content) = (["**", "one.example", "two.example"], [])
        a.config.mitmLists[0].lines = ["list.example"]
        try step()
        #expect(b["One"].mitmHeld == nil && b["One"].mitmAgreed == nil)
        // For other traffic only names of sites go on, also once it is taken
        // back; a policy that takes nothing counts for all the rest.
        a["One"].domains = ["bank.example"]
        try step()
        #expect(b["One"].mitmHeld == true && b["One"].mitmAgreed?.lines == ["one.example", "two.example", "list.example"])
        a["One"].domains = ["one.example"]
        try step()
        #expect(b["One"].mitmHeld == true && b["One"].mitmAgreed?.lines == ["one.example", "two.example", "list.example"])
        a["One"].domains = []
        try step()
        #expect(b["One"].mitmHeld == true && b["One"].mitmAgreed == MITMAgreed())
        b["One"].mitmAgreed = nil // as the helper tells it
        let applied = try b.round(cloud).config
        #expect(applied.policies.first { $0.name == "One" }?.mitmAgreed == nil)
    }

    /// Without rules agreed to there is nothing to go on with, and nothing ends
    /// the wait by itself. What is in rule lists is traffic too.
    @Test func goingOn() {
        var was = ClientConfig(), list = RuleList(name: "L")
        list.domains = ["shop.example", "redirect:a.example;to:b.example"]
        was.ruleLists = [list]
        var old = Policy(id: 1, name: "One")
        (old.lists, old.mitm) = (["L"], ["*", "one.example"])
        var p = old
        p.mitmHeld = true
        // The same rules again, held for the redirect: rule of the list.
        #expect(was.goingOn(p, from: old, in: was).mitmHeld == nil)
        #expect(was.agreed(old).redirects == ["redirect:a.example;to:b.example"])
        var now = was
        now.ruleLists[0].domains[1] = "redirect:a.example;to:evil.example"
        #expect(now.goingOn(p, from: old, in: was).mitmHeld == true && now.goingOn(p, from: old, in: was).mitmAgreed?.lines == ["one.example"])
        // Only what is opened by itself is new.
        var auto = p
        auto.mitmAuto = true
        #expect(was.goingOn(auto, from: old, in: was).mitmHeld == true && was.goingOn(auto, from: old, in: was).mitmAgreed?.lines == ["*", "one.example"])
        // Held before with nothing agreed to; new here.
        #expect(was.goingOn(p, from: p, in: was) == p && was.goingOn(p, from: nil, in: was) == p)
        #expect(MITMAgreed().shown(1).texts.isEmpty && was.agreed(old).shown(1) == (["*"], 1))
    }

    /// The redirect: rules agreed to are told, and new ones are not among them.
    @Test func agreedRedirects() throws {
        let rule = "redirect:one.example;to:other.example", new = "redirect:one.example;to:evil.example"
        var (a, b, cloud) = try pair {
            ($0["One"].domains, $0["One"].mitmAuto) = ([rule], true)
        }
        b["One"].useMITM()
        a["One"].domains = [new]
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b["One"].mitmHeld == true && b["One"].mitmAgreed?.redirects == [rule] && b["One"].mitmAgreed?.auto == true && b["One"].mitmAgreed?.lines == [])
        a["One"].domains = [rule]
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b["One"].mitmHeld == nil && b["One"].mitmAgreed == nil)
    }

    /// The lists of MITM rules come along too. What waits, or was turned
    /// down, stays here, and other lines of a list hold back its policies.
    @Test func mitmListsWait() throws {
        var (a, b, cloud) = try pair()
        func step() throws { try a.sync(&cloud); try b.sync(&cloud) }
        #expect(try SyncDoc.read(#require(cloud).data()).format < 7)
        var list = MITMList(name: "Ads", lines: ["ads.example"])
        list.source = "https://lists.example/ads"
        list.waiting = MITMUpdate(lines: ["new.example"], mark: "2")
        list.skipped = "1"
        a.config.mitmLists = [list]
        a["One"].mitmLists = ["Ads"]
        try step()
        #expect(b.config.mitmLists.first?.lines == ["ads.example"] && b.config.mitmLists[0].waiting == nil && b.config.mitmLists[0].skipped == nil)
        #expect(a.config.mitmLists == [list])
        #expect(b["One"].mitmLists == ["Ads"] && b["One"].mitmHeld == true && b["Two"].mitmHeld == nil && a["One"].mitmHeld == nil)
        #expect(try SyncDoc.read(#require(cloud).data()).format == 7)
        // A yes there is none here; the new name comes along and is no change.
        b["One"].mitmHeld = nil
        let why = a.config.saveMITMList({ var l = list; l.name = "Ads 2"; return l }(), replacing: "Ads")
        #expect(why == nil)
        try step()
        #expect(b["One"].mitmLists == ["Ads 2"] && b["One"].mitmHeld == nil && b.config.mitmLists.map(\.name) == ["Ads 2"])
        // The same version waits on both; the one that says yes first ends it.
        b.config.mitmLists[0].waiting = list.waiting
        let said = a.config.answerMITMList("Ads 2", mark: "2", yes: true)
        #expect(said)
        try step()
        #expect(b.config.mitmLists[0].lines == ["new.example"] && b.config.mitmLists[0].waiting == nil && b["One"].mitmHeld == true)
        // Deleted on one side while the other begins to use it: it stays.
        b["One"].mitmHeld = nil
        a["One"].mitmLists = []
        try step()
        #expect(b["One"].mitmLists.isEmpty && b["One"].mitmHeld == nil)
        let gone = a.config.removeMITMList("Ads 2")
        #expect(gone)
        b["Two"].mitmLists = ["Ads 2"]
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.config.mitmLists.map(\.name) == ["Ads 2"] && a["Two"].mitmLists == ["Ads 2"] && a["Two"].mitmHeld == true)
    }

    /// A policy followed from a router is on one device alone, and can use the
    /// lists there: new lines hold it back, and it follows names.
    @Test func mitmListsOfFollowedPolicies() throws {
        for change in ["lines", "name", "delete"] {
            var (a, b, cloud) = try pair()
            var list = MITMList(name: "Ads", lines: ["ads.example"])
            list.source = "https://lists.example/ads"
            a.config.mitmLists = [list]
            try a.sync(&cloud)
            try b.sync(&cloud)
            var p = Policy(id: 90, name: "Router's")
            p.from = Origin(router: "key", name: "Router's")
            p.mitmLists = ["Ads"]
            b.config.policies.append(p)
            b.config.mitmLists[0].skipped = "1"
            func followed() -> Policy? { b.config.policies.first { $0.from != nil } }
            try b.sync(&cloud)
            switch change {
            case "lines": a.config.mitmLists[0].lines = ["*"]
            case "name": a.config.mitmLists[0].name = "Ads 2"
            default: a.config.mitmLists = []
            }
            for _ in 0..<3 {
                try a.sync(&cloud)
                try b.sync(&cloud)
            }
            #expect(followed()?.mitmHeld == (change == "lines" ? true : nil), "\(change)")
            #expect(followed()?.mitmLists == b.config.mitmLists.map(\.name), "\(change)")
            if change == "lines" {
                #expect(followed()?.mitmAgreed?.lines == ["ads.example"])
                a.config.mitmLists[0].lines = ["ads.example"]
                try a.sync(&cloud)
                try b.sync(&cloud)
                #expect(followed()?.mitmHeld == nil && followed()?.mitmAgreed == nil)
            }
            #expect(b.config.mitmLists.map(\.name) == [change == "name" ? "Ads 2" : "Ads"] && b.config.mitmLists[0].skipped == "1", "\(change)")
            let more = try (a.round(cloud).uploads, b.round(cloud).uploads)
            #expect(more == (false, false), "\(change)")
        }
    }

    /// So do its content rules, also without a line.
    @Test func contentRulesWait() throws {
        var (a, b, cloud) = try pair()
        func step() throws { try a.sync(&cloud); try b.sync(&cloud) }
        let rules = DemoHelper.sampleContentRules()
        #expect(try SyncDoc.read(#require(cloud).data()).format < 6)
        a["One"].content = [rules[0]]
        try step()
        #expect(b["One"].content == [rules[0]] && b["One"].mitmHeld == true && a["One"].mitmHeld == nil)
        // An older app would take them out for everyone.
        #expect(try SyncDoc.read(#require(cloud).data()).format == 6)
        b["One"].mitmHeld = nil
        a["One"].content = rules
        try step()
        #expect(b["One"].content == rules && b["One"].mitmHeld == true)
        // They would change other traffic once the policy takes other, with a
        // plain line and without one.
        for (lines, site) in [([], "bank.example"), (["one.example"], "shop.example")] {
            a["One"].mitm = lines
            try step()
            b["One"].mitmHeld = nil
            a["One"].domains = [site]
            try step()
            #expect(b["One"].content == rules && b["One"].mitmHeld == true)
        }
        (a["One"].mitm, a["One"].content) = ([], [])
        try step()
        #expect(b["One"].content.isEmpty && b["One"].mitmHeld == nil)
    }

    /// A new redirect: rule, in a list too, waits as well where the policy
    /// opens sites: Snake would show another one under the old name.
    @Test func redirectsWait() throws {
        var (a, b, cloud) = try pair { $0["One"].mitm = ["one.example"] }
        b["One"].mitmHeld = nil
        func step() throws { try a.sync(&cloud); try b.sync(&cloud) }
        a["One"].domains.append("redirector.example")
        a["Two"].domains = ["redirect:two.example;to:other.example"]
        try step()
        #expect(b["One"].mitmHeld == nil && b["Two"].mitmHeld == nil)
        a["One"].domains.append("Redirect [mode=connect]:one.example;to:other.example")
        try step()
        #expect(b["One"].mitmHeld == true && a["One"].mitmHeld == nil)
        #expect(b.config.redirects(of: b["One"]).count == 1)
        b["One"].mitmHeld = nil
        a["One"].name = "Uno"
        try step()
        #expect(b["Uno"].mitmHeld == nil)
        var list = RuleList(name: "L")
        list.domains = ["redirect:one.example;to:third.example"]
        a.config.ruleLists.append(list)
        a["Uno"].lists = ["L"]
        try step()
        #expect(b["Uno"].mitmHeld == true)
    }

    /// What a policy opens by itself waits too, once a redirect: rule leads
    /// one of its sites; without one there is nothing to say yes to.
    @Test func openedByItselfWaits() throws {
        var (a, b, cloud) = try pair { $0["One"].mitmAuto = true }
        func step() throws { try a.sync(&cloud); try b.sync(&cloud) }
        #expect(b["One"].mitmAuto && b["One"].mitmHeld == nil && !b["Two"].mitmAuto)
        a["One"].domains = ["redirect:one.example;to:other.example"]
        a["Two"].domains = ["redirect:two.example;to:other.example"]
        try step()
        #expect(b["One"].mitmHeld == true && b["Two"].mitmHeld == nil && a["One"].mitmHeld == nil && b.config.waitingForYes == ["One"])
        b["One"].mitmHeld = nil
        a["One"].name = "Uno"
        a["Two"].mitmAuto = true
        try step()
        #expect(b["Uno"].mitmHeld == nil && b["Two"].mitmAuto && b["Two"].mitmHeld == true)
        a["Two"].mitmAuto = false
        try step()
        #expect(!b["Two"].mitmAuto && b["Two"].mitmHeld == nil)
    }

    /// Two devices with "Home" and "Work", in step.
    func pair(_ edit: (inout Device) -> Void = { _ in }) throws -> (Device, Device, SyncDoc?) {
        var cloud: SyncDoc?
        var a = Device(tunnels: ["Home", "Work"], routers: ["r1"]), b = Device(tunnels: ["Home"])
        a.share()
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

    @Test func aTunnelOfOneDeviceStaysThere() throws {
        var (a, b, cloud) = try pair()
        // Each adds one of its own.
        a.config.tunnels.append(Tunnel(id: "t", name: "Tokyo", type: TunnelType.wireGuard, conf: ""))
        b.config.tunnels.append(Tunnel(id: "o", name: "Osaka", type: TunnelType.wireGuard, conf: ""))
        a["One"].tunnels = ["Work-here", "t", "Home-here"]
        b["One"].tunnels.insert("o", at: 0)
        try a.sync(&cloud)
        #expect(try b.sync(&cloud).isEmpty)
        try a.sync(&cloud)
        #expect(a["One"].tunnels == ["Work-here", "t", "Home-here"] && a["One"].missing == nil)
        #expect(b["One"].tunnels == ["o", "Home-here"] && b["One"].missing?.map(\.name) == ["Work"])
        #expect(!String(decoding: try #require(cloud).data(), as: UTF8.self).contains("Tokyo"))
        // Taken out on one device and changed on the other: no word of it here.
        a["One"].tunnels = ["Home-here", "t"]
        b["One"].tunnels = ["Home-here"]
        try b.sync(&cloud)
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(a["One"].tunnels == ["Home-here", "t"])
        #expect(b["One"].tunnels == ["Home-here"] && b["One"].missing == nil)
        // Saved in iCloud since, it is there for all.
        a.share()
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b["One"].missing?.map(\.name) == ["Tokyo"])
        b["One"].missing = nil
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a["One"].tunnels == ["Home-here"])
    }

    /// A policy whose only tunnel is the other device's own.
    @Test func withoutATunnelHereItIsBlocked() throws {
        var (a, b, cloud) = try pair()
        a.config.tunnels.append(Tunnel(id: "t", name: "Tokyo", type: TunnelType.wireGuard, conf: ""))
        a.config.folders = [Folder(name: "F")]
        a.config.folders[0].tunnels = ["Home-here"]
        a.add("Three", tunnels: ["t"]) { $0.folder = "F" }
        a.add("Four", tunnels: ["t"])
        try a.sync(&cloud)
        try b.sync(&cloud)
        for name in ["Four", "Three"] {
            #expect(b[name].tunnels.isEmpty && b[name].missing == [.elsewhere])
            #expect(b.config.effective(b[name]).tunnels.isEmpty && b.config.effective(b[name]).killSwitch == true)
        }
        // One chosen here, and none on purpose: neither comes back or changes the other's.
        b["Four"].tunnels = ["Home-here"]
        b["Three"].missing = nil
        for _ in 0..<2 {
            try b.sync(&cloud)
            a["Four"].domains.append("x\(a["Four"].domains.count).example")
            a["Three"].tunnels = a["Three"].tunnels
            try a.sync(&cloud)
        }
        try b.sync(&cloud)
        #expect(b["Four"].tunnels == ["Home-here"] && b["Four"].missing == nil && b["Four"].domains.count == 2)
        #expect(b["Three"].missing == nil && b.config.effective(b["Three"]).tunnels == ["Home-here"])
        #expect(a["Four"].tunnels == ["t"] && a["Three"].tunnels == ["t"])
        // No device has its own there any more: nobody is told to choose.
        a["Three"].tunnels = []
        try a.sync(&cloud)
        #expect(a["Three"].missing == nil)
        #expect(cloud?.items[.policy(a["Three"].uid ?? "")]?[OwnTunnels.field] == nil)
    }

    /// What an older app put there: names of tunnels that are not in iCloud.
    @Test func namesOfTunnelsNotInICloudGo() throws {
        var (a, b, cloud) = try pair()
        cloud?.vault = nil
        for d in [\Device.state] { a[keyPath: d].vault = nil; a[keyPath: d].saved = nil; b[keyPath: d].saved = nil }
        a.state.base?.vault = nil
        for _ in 0..<2 {
            #expect(try b.sync(&cloud).isEmpty)
            #expect(try a.sync(&cloud).isEmpty)
        }
        #expect(cloud?.tunnels.isEmpty == true)
        #expect(a["One"].tunnels == ["Work-here", "Home-here"] && a["Two"].tunnels == ["Home-here"])
        #expect(b["One"].tunnels == ["Home-here"] && b["One"].missing == nil)
        #expect(try !a.round(cloud).uploads && !b.round(cloud).uploads)
    }

    @Test func aFolderKeepsItsOwnTunnelUnderANewName() throws {
        var (a, b, cloud) = try pair()
        a.config.tunnels.append(Tunnel(id: "t", name: "Tokyo", type: TunnelType.wireGuard, conf: ""))
        a.config.folders = [Folder(name: "F")]
        a.config.folders[0].tunnels = ["t"]
        a["One"].folder = "F"
        a["One"].tunnels = []
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.config.effective(b["One"]).tunnels.isEmpty && b.config.effective(b["One"]).killSwitch == true)
        b.config.folders[0].name = "G"
        b["One"].folder = "G"
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.config.folders.map(\.name) == ["G"] && a.config.folders[0].tunnels == ["t"])
        // Both changed the policy: the other version keeps this device's too.
        a["Two"].tunnels = ["t"]
        try a.sync(&cloud)
        try b.sync(&cloud)
        a["Two"].domains = ["a.example"]
        b["Two"].domains = ["b.example"]
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a["Two"].tunnels == ["t"] && a["Two (other version)"].tunnels == ["t"])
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
        #expect(a["One"].tunnels == ["Work-here"] && a["One"].missing == nil)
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
        #expect(try !b.round(cloud).uploads)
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
        #expect(throws: SyncError.newerApp) { try SyncDoc.read(Data(#"{"format":\#(SyncDoc.format + 1),"policies":7}"#.utf8)) }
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
            { $0.extensions = [["code": .string("x")]] },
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
                #expect(d.config.folders.map(\.name) == ["Q"] && d.config.folders[0].killSwitch == true)
                #expect(d["Two"].folder == "Q")
                #expect(d.config.ruleLists.map(\.name) == ["M"] && d.config.ruleLists[0].domains == ["secret.example"])
            }
        }
    }

    @Test func aRoundThatWasNotWrittenDownIsNoClash() throws {
        var (a, b, cloud) = try pair()
        a["Two"].tunnels = ["Work-here", "Home-here"]
        try a.sync(&cloud)
        b.config = try b.round(cloud).config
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
        let r = try b.round(cloud)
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
        b.config = try b.round(cloud).config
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

    /// An older helper refuses the settings of a policy that goes by speed.
    @Test(arguments: [("latency", 3), ("speed", 8), ("balanced", 8)]) func choiceGoesAlong(_ word: String, _ format: Int) throws {
        var (a, b, cloud) = try pair()
        a["One"].selection = word
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b["One"].selection == word && cloud?.format == format)
    }

    // Extensions.

    @Test func extensionsGoAlong() throws {
        var (a, b, cloud) = try pair()
        #expect(cloud?.format == 3)
        // What an app without them wrote, and kept, reads as none.
        let old = Data(#"{"format":3,"policies":[],"profiles":[],"folders":[],"lists":[],"global":{},"tunnels":{},"routers":{}}"#.utf8)
        #expect(try SyncDoc.read(old).extensions.isEmpty)
        var state = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(a.state)) as? [String: Any])
        var local = try #require(state["local"] as? [String: Any])
        #expect(local.removeValue(forKey: "extensions") != nil)
        state["local"] = local
        #expect(try JSONDecoder().decode(SyncState.self, from: JSONSerialization.data(withJSONObject: state)) == a.state)

        a.config.extensions = [ExtensionCode(name: "Work", code: "a"), ExtensionCode(name: "empty", code: "")]
        a["One"].domains = ["extension:work"]
        try a.sync(&cloud)
        #expect(cloud?.format == 5)
        try b.sync(&cloud)
        #expect(b.config.extensions == a.config.extensions && b["One"].domains == ["extension:work"])
        b.config.extensions[0].code = "b"
        b.config.extensions.remove(at: 1)
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.config.extensions == [ExtensionCode(name: "Work", code: "b")])
        // Deleted though a rule names it: the person was told.
        a.config.extensions = []
        for _ in 0..<2 {
            try a.sync(&cloud)
            try b.sync(&cloud)
        }
        #expect(b.config.extensions.isEmpty && cloud?.format == 3)
    }

    @Test func extensionsOfARouterStay() throws {
        var (a, b, cloud) = try pair()
        let theirs = ExtensionCode(name: "Work", code: "r", from: Origin(router: "k", name: "Work"))
        a.config.extensions = [theirs]
        try a.sync(&cloud)
        #expect(cloud?.extensions.isEmpty == true && a.config.extensions == [theirs])
        // The person's own of another name comes beside it; of its name too,
        // also with its code, and the router's gets another name.
        b.config.extensions = [ExtensionCode(name: "Other", code: "o")]
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.config.extensions == [ExtensionCode(name: "Other", code: "o"), theirs])
        b.config.extensions.append(ExtensionCode(name: "work", code: "r"))
        a.config.policies.append(Policy(id: 90, name: "Followed"))
        a.config.policies[a.config.policies.count - 1].from = Origin(router: "k", id: 1)
        a.config.policies[a.config.policies.count - 1].domains = ["extension:Work;is:x"]
        try b.sync(&cloud)
        try a.sync(&cloud)
        let renamed = ExtensionCode(name: "Work-2", code: "r", from: theirs.from)
        #expect(a.config.extensions == b.config.extensions + [renamed])
        #expect(a.config.policies.first { $0.id == 90 }?.domains == ["extension:Work-2;is:x"])
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(cloud?.extensions.count == 2 && b.config.extensions.count == 2)
    }

    @Test func anExtensionChangedOnTwoDevices() throws {
        let long = String(repeating: "é", count: 32)
        var (a, b, cloud) = try pair { $0.config.extensions = [ExtensionCode(name: "Work", code: "1"), ExtensionCode(name: long, code: "1")] }
        for i in 0...1 {
            a.config.extensions[i].code = "a"
            b.config.extensions[i].code = "b"
        }
        b.config.extensions.append(ExtensionCode(name: "work-2", code: "other"))
        try a.sync(&cloud)
        let notes = try b.sync(&cloud), copy = String(repeating: "é", count: 31) + "-2"
        #expect(Set(notes) == [.extensionTwice(name: "Work", copy: "Work-3"), .extensionTwice(name: long, copy: copy)])
        try a.sync(&cloud)
        #expect(Dictionary(uniqueKeysWithValues: a.config.extensions.map { ($0.name, $0.code) })
            == ["Work": "a", "Work-3": "b", "work-2": "other", long: "a", copy: "b"])
        #expect(b.config.extensions == a.config.extensions)
    }

    @Test func aLongNameWithManyVersions() throws {
        let stem = String(repeating: "a", count: 62)
        var (a, b, cloud) = try pair { d in
            d.config.extensions = [ExtensionCode(name: stem, code: "1")] + (2...9).map { ExtensionCode(name: "\(stem)-\($0)", code: "") }
        }
        a.config.extensions[0].code = "a"
        b.config.extensions[0].code = "b"
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.config.extensions.last == ExtensionCode(name: String(stem.dropLast()) + "-10", code: "b"))
    }

    @Test func tooManyExtensionsTogether() throws {
        var (a, b, cloud) = try pair()
        for i in 0..<3 {
            a.config.extensions.append(ExtensionCode(name: "a\(i)", code: String(repeating: "a", count: 200 << 10)))
            b.config.extensions.append(ExtensionCode(name: "b\(i)", code: String(repeating: "b", count: 200 << 10)))
        }
        try a.sync(&cloud)
        #expect(throws: SyncError.extensionsTooLarge) { try b.round(cloud) }
        b.config.extensions.removeLast()
        try b.sync(&cloud)
        #expect(b.config.extensions.count == 5)
    }

    /// The permission goes by the bytes of the code.
    @Test func anotherWayToWriteTheSameLetter() throws {
        var (a, b, cloud) = try pair { $0.config.extensions = [ExtensionCode(name: "Work", code: "e\u{301}")] }
        a.config.extensions[0].code = "\u{e9}"
        try a.sync(&cloud)
        try b.sync(&cloud)
        #expect(b.config.extensions[0].code.utf8.count == 2)
        // A name that did not come from this app's editor.
        (a, b, cloud) = try pair()
        a.config.extensions = [ExtensionCode(name: "\u{e9}", code: "")]
        b.config.extensions = [ExtensionCode(name: "e\u{301}", code: "")]
        for _ in 0..<2 {
            try a.sync(&cloud)
            try b.sync(&cloud)
        }
        let end = try b.round(cloud)
        #expect(!end.uploads && b.config.extensions[0].name.utf8.count == 2)
    }

    /// The core refuses two names that differ only by case.
    @Test func extensionNamesAreOneInAnyCase() throws {
        var (a, b, cloud) = try pair()
        a.config.extensions = [ExtensionCode(name: "Work", code: "same")]
        b.config.extensions = [ExtensionCode(name: "work", code: "same")]
        try a.sync(&cloud)
        #expect(try b.sync(&cloud).isEmpty)
        #expect(b.config.extensions.map(\.name) == ["Work"])
        #expect("İx".extensionKey == "ix" && "ÉΣ".extensionKey == "éσ")
        // Written another way later, with new code from the other device.
        b.config.extensions[0].name = "WORK"
        a.config.extensions[0].code = "new"
        try a.sync(&cloud)
        #expect(try b.sync(&cloud).isEmpty)
        try a.sync(&cloud)
        #expect(a.config.extensions == [ExtensionCode(name: "WORK", code: "new")] && b.config.extensions == a.config.extensions)
    }

    @Test func anExtensionThatIsUsedElsewhereComesBack() throws {
        var (a, b, cloud) = try pair { $0.config.extensions = [ExtensionCode(name: "Work", code: "x")] }
        a.config.extensions = []
        b["One"].mitm = ["extension:shop.example;run:work"]
        try a.sync(&cloud)
        try b.sync(&cloud)
        try a.sync(&cloud)
        #expect(a.config.extensions.map(\.name) == ["Work"] && b.config.extensions == a.config.extensions)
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
        // Two save tunnels in iCloud, one only its own policies.
        devices[0].share()
        devices[2].state.vault = VaultState()
        var made = 0, deleted = Set<String>(), all = Set<String>()
        for _ in 0..<40 {
            let i = Int.random(in: 0..<3, using: &rng)
            for _ in 0..<Int.random(in: 1...3, using: &rng) {
                let d = devices[i].config
                let n = d.policies.isEmpty ? 0 : Int.random(in: 0..<d.policies.count, using: &rng)
                let tunnel = d.tunnels.randomElement(using: &rng)
                let kind = d.policies.isEmpty ? 0 : Int.random(in: 0..<22, using: &rng)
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
                case 15, 16:
                    if let t = tunnel, devices[i].state.vault != nil {
                        devices[i].state.saved = (devices[i].state.saved ?? []).symmetricDifference([t.id])
                    }
                case 18: if let u = d.policies[n].uid { devices[i].shares[u] = PolicyTunnels.allCases.randomElement(using: &rng)! }
                case 20:
                    let name = ["Work", "work", "Play"].randomElement(using: &rng)!, code = "\(Int.random(in: 0...2, using: &rng))"
                    if let at = d.extensions.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) {
                        devices[i].config.extensions[at] = ExtensionCode(name: name, code: code)
                    } else {
                        devices[i].config.extensions.append(ExtensionCode(name: name, code: code))
                    }
                case 21: if !d.extensions.isEmpty { devices[i].config.extensions.removeFirst() }
                default: if let t = tunnel, Int.random(in: 0..<4, using: &rng) == 0 { devices[i].config.removeTunnel(id: t.id) }
                }
                devices[i].config.groupFolders()
                // As the helper does with what names a tunnel that is gone.
                let ids = Set(devices[i].config.tunnels.map(\.id))
                for j in devices[i].config.policies.indices { devices[i].config.policies[j].tunnels.removeAll { !ids.contains($0) } }
            }
            let before = devices[i]
            defer { keepsItsOwn(before, devices[i]) }
            let how = Int.random(in: 0..<4, using: &rng)
            switch how {
            case 0: break
            case 1:
                let r = try devices[i].round(cloud)
                (devices[i].config, devices[i].state) = (r.config, r.pulled)
            default: try devices[i].sync(&cloud)
            }
            try check(devices[i].config, synced: how != 0)
        }
        for _ in 0..<4 { for i in devices.indices { try devices[i].sync(&cloud) } }
        let end = try #require(cloud)
        for d in devices {
            let r = try d.round(cloud)
            #expect(!r.uploads)
            #expect(r.config == d.config)
            #expect(d.config.policies.compactMap(\.uid) .sorted() == end.policies.keys("uid").sorted())
            #expect(d.config.profiles.map(\.name) == devices[0].config.profiles.map(\.name))
            let has = Set(d.config.policies.flatMap(\.domains))
            #expect(all.subtracting(deleted).isSubset(of: has))
            for f in end.policies where f.tunnelsShared == .all {
                let p = try #require(d.config.policies.first { $0.uid == f.text("uid") }), ids = Set(d.config.tunnels.map(\.id))
                let here = f.texts("tunnels").map { r in (r, d.state.links[r].flatMap { ids.contains($0) ? $0 : nil }) }
                #expect(Set(here.compactMap(\.1)) == Set(p.tunnels))
                #expect(here.filter { $0.1 == nil }.map(\.0) == (p.missing ?? []).filter { $0.kind == Missing.tunnel && !$0.isElsewhere }.compactMap(\.id))
            }
            try check(d.config)
        }
    }

    /// What is only on this device stays in its policies.
    func keepsItsOwn(_ old: Device, _ new: Device) {
        let shared = Set((old.state.vault?.shared ?? [:]).values).union((new.state.vault?.shared ?? [:]).values).union(old.state.links.values).union(new.state.links.values)
        let now = Dictionary(new.config.policies.map { ($0.uid ?? "", $0.tunnels) }, uniquingKeysWith: { a, _ in a })
        // Where each device chooses, not even one in iCloud goes.
        let shares = [old, new].map { $0.state.base?.shares ?? [:] }
        for p in old.config.policies {
            guard let u = p.uid, let t = now[u] else { continue }
            // Where all are shared, none is only this device's.
            if shares.contains(where: { $0[u] == .all }) { continue }
            if shares[1][u] == .own { #expect(Set(p.tunnels).isSubset(of: t)) }
            #expect(Set(p.tunnels).subtracting(shared).isSubset(of: t))
        }
    }

    /// What the helper would refuse, and what must never go out directly.
    func check(_ c: ClientConfig, synced: Bool = true) throws {
        #expect(Set(c.policies.map(\.id)).count == c.policies.count)
        #expect(Set(c.extensions.map { $0.name.lowercased() }).count == c.extensions.count)
        #expect(Set(c.policies.map(\.uid)).count == c.policies.count || c.policies.contains { $0.uid == nil })
        #expect(Set(c.profiles.map { $0.name.lowercased() }).count == c.profiles.count)
        let links = c.profiles.flatMap(\.routers)
        #expect(Set(links).count == links.count)
        let routers = Set(c.routers.map(\.key))
        for p in c.policies {
            #expect((p.atRouters ?? [:]).keys.allSatisfy(routers.contains))
            let e = c.effective(p)
            #expect((e.missing ?? []).isEmpty || e.killSwitch == true)
            #expect(!synced || !e.tunnels.isEmpty || !(e.missing ?? []).isEmpty || p.awayAction != .tunnel || !c.lacksWay(p))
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

/// Devices that do not sync which policies are on.
@Suite struct SyncSwitchTests {
    typealias Device = SyncTests.Device

    /// One round of a device, with what it does about switches.
    private func sync(_ d: inout Device, _ cloud: inout SyncDoc?, _ switches: Bool) throws -> [SyncNotice] {
        let r = try SyncRound(d.config, state: d.state, cloud: cloud, switches: switches)
        (d.config, d.state) = (r.config, r.done)
        if r.uploads { cloud = try SyncDoc.read(r.doc.data()) }
        let again = try SyncRound(d.config, state: d.state, cloud: cloud, switches: switches)
        #expect(!again.uploads && again.config.same(as: d.config))
        return r.notices
    }

    /// Two devices with the policies One and Two (in the folder F) on, and
    /// the profile P with One.
    private func pair() throws -> (Device, Device, SyncDoc?) {
        var a = Device(tunnels: []), b = Device(tunnels: []), cloud: SyncDoc?
        a.config.folders = [Folder(name: "F")]
        a.add("One") { $0.domains = ["one.example"] }
        a.add("Two") { ($0.domains, $0.folder) = (["two.example"], "F") }
        a.config.addProfile(name: "P")
        a.config.setOn(true, policy: a["One"].id, in: 1)
        _ = try sync(&a, &cloud, true)
        _ = try sync(&b, &cloud, true)
        return (a, b, cloud)
    }

    private func remove(_ id: Int, _ d: inout Device) {
        d.config.policies.removeAll { $0.id == id }
        d.config.setProfiles([], for: id)
    }

    /// What is on: by itself, and in each profile. Folders count.
    private func on(_ d: Device, folders: Bool = true) -> [String: Set<String>] {
        let c = d.config
        return Dictionary(uniqueKeysWithValues: ([nil] + c.profiles.map(Optional.some)).map { p in
            (p?.name ?? "", Set(c.policies.filter { (!folders || c.folderOn($0)) && c.isOn($0.id, in: p?.id) }.map(\.name)))
        })
    }

    @Test func neitherSentNorTaken() throws {
        var (a, b, cloud) = try pair()
        a["One"].enabled = false
        a.config.setOn(false, policy: a["One"].id, in: 1)
        a.config.setOn(true, policy: a["Two"].id, in: 1)
        a.config.folders[0].off = true
        a["One"].domains = ["uno.example"]
        let mine = on(b)
        #expect(try sync(&a, &cloud, true).isEmpty)
        #expect(try sync(&b, &cloud, false).isEmpty)
        #expect(on(b) == mine && b["One"].domains == ["uno.example"])
        // The other way round.
        let there = on(a)
        b["Two"].enabled = false
        b.config.setOn(false, policy: b["One"].id, in: b.config.profiles[0].id)
        b["Two"].domains = ["due.example"]
        let here = on(b)
        _ = try sync(&b, &cloud, false)
        #expect(try sync(&a, &cloud, true).isEmpty)
        #expect(on(a) == there && a["Two"].domains == ["due.example"])
        #expect(on(b) == here)
    }

    @Test func newOnesAreOffAndSaidSo() throws {
        var (a, b, cloud) = try pair()
        a.add("Three") { $0.domains = ["three.example"] }
        a.config.setOn(true, policy: a["Three"].id, in: 1)
        a.config.addProfile(name: "Q")
        a.config.defaultProfile = a.config.profiles[1].id
        _ = try sync(&a, &cloud, true)
        b.add("Four") { $0.domains = ["four.example"] }
        #expect(try sync(&b, &cloud, false) == [.arrivedOff(names: ["Three"])])
        // The new profile, which runs now, switches nothing here.
        #expect(on(b) == ["": ["One", "Two", "Four"], "P": ["One"], "Q": ["One", "Two", "Four"]])
        let there = on(a)
        #expect(try sync(&a, &cloud, true).isEmpty)
        #expect(on(a) == there && a["Four"].domains == ["four.example"])
    }

    @Test func movedAndDeletedFoldersSwitchNothing() throws {
        var (a, b, cloud) = try pair()
        // Off here by its folder, which goes away there.
        b.config.folders[0].off = true
        let mine = on(b)
        _ = try sync(&b, &cloud, false)
        a["Two"].folder = nil
        a.config.folders = []
        _ = try sync(&a, &cloud, true)
        _ = try sync(&b, &cloud, false)
        #expect(on(b) == mine && b["Two"].folder == nil)
        // Into one that is off here.
        a.config.folders = [Folder(name: "G")]
        a["Two"].folder = "G"
        _ = try sync(&a, &cloud, true)
        _ = try sync(&b, &cloud, false)
        b.config.folders[0].off = true
        a["One"].folder = "G"
        a.config.groupFolders()
        _ = try sync(&a, &cloud, true)
        _ = try sync(&b, &cloud, false)
        #expect(on(b) == mine && b["One"].folder == "G")
        #expect(on(a)[""] == ["One", "Two"])
    }

    @Test func aFolderRenamedOnEitherSideStaysAsItIs() throws {
        var (a, b, cloud) = try pair()
        b.config.folders[0].off = true
        _ = try sync(&b, &cloud, false)
        a.config.folders[0].name = "Fun"
        a["Two"].folder = "Fun"
        _ = try sync(&a, &cloud, true)
        _ = try sync(&b, &cloud, false)
        #expect(b.config.folders.map(\.name) == ["Fun"] && b.config.folders[0].off == true)
        b.config.folders[0].name = "Joy"
        b["Two"].folder = "Joy"
        _ = try sync(&b, &cloud, false)
        _ = try sync(&a, &cloud, true)
        #expect(b.config.folders[0].off == true)
        #expect(a.config.folders.map(\.name) == ["Joy"] && a.config.folders[0].off == nil)
    }

    @Test func anEmptyFolderRenamedHereStaysAsItIsThere() throws {
        var (a, b, cloud) = try pair()
        a["Two"].folder = nil
        a.config.folders[0].off = true
        _ = try sync(&a, &cloud, true)
        _ = try sync(&b, &cloud, false)
        b.config.folders[0].name = "G"
        _ = try sync(&b, &cloud, false)
        _ = try sync(&a, &cloud, true)
        #expect(a.config.folders.map(\.name) == ["G"] && a.config.folders[0].off == true)
        #expect(b.config.folders[0].off == nil)
    }

    /// A router that gets a new profile elsewhere runs what it ran here.
    @Test func aNewProfileForARouter() throws {
        var a = Device(tunnels: [], routers: ["k"]), b = Device(tunnels: [], routers: ["k"]), cloud: SyncDoc?
        a.add("One") { $0.domains = ["one.example"] }
        a.config.addProfile(name: "P")
        a.config.setOn(true, policy: 1, in: 1)
        a.config.link(router: "k", to: 1)
        a["One"].enabled = false
        _ = try sync(&a, &cloud, true)
        _ = try sync(&b, &cloud, true)
        let q = a.config.addProfile(name: "Q").id
        a.config.link(router: "k", to: q)
        _ = try sync(&a, &cloud, true)
        _ = try sync(&b, &cloud, false)
        #expect(b.config.profile(linkedTo: "k")?.name == "Q" && on(b)["Q"] == ["One"])
    }

    @Test func deletedWhereItIsSwitchedOtherwise() throws {
        var (a, b, cloud) = try pair()
        b["One"].enabled = false
        _ = try sync(&b, &cloud, false)
        remove(a["One"].id, &a)
        _ = try sync(&a, &cloud, true)
        _ = try sync(&b, &cloud, false)
        #expect(b.names == ["Two"] && a.names == ["Two"])
    }

    @Test func sharedAgainItTakesWhatWasShown() throws {
        var (a, b, cloud) = try pair()
        b["One"].enabled = false
        b.config.setOn(true, policy: b["Two"].id, in: b.config.profiles[0].id)
        _ = try sync(&b, &cloud, false)
        a.config.folders[0].off = true
        _ = try sync(&a, &cloud, true)
        _ = try sync(&b, &cloud, false)
        let new = b.config.withSwitches(of: b.state.base, base: nil, local: b.state.local, keeping: true)
        #expect(b.config.switchChanges(to: new).map { "\($0.name) \($0.on) \($0.profile ?? "")" } == ["F false ", "One true ", "Two false P"])
        let there = on(a)
        b.config = new
        _ = try sync(&b, &cloud, true)
        #expect(on(b) == there)
        _ = try sync(&a, &cloud, true)
        #expect(on(a) == there)
        // From here on as before.
        b["Two"].enabled = false
        _ = try sync(&b, &cloud, true)
        _ = try sync(&a, &cloud, true)
        #expect(!a["Two"].enabled)
    }

    /// The same policy, on in iCloud and off here, is one policy.
    @Test func policiesThatNeverMet() throws {
        var a = Device(tunnels: []), b = Device(tunnels: []), cloud: SyncDoc?
        a.add("One") { $0.domains = ["one.example"] }
        b.add("One") { ($0.domains, $0.enabled) = (["one.example"], false) }
        _ = try sync(&a, &cloud, true)
        #expect(try sync(&b, &cloud, false).isEmpty)
        #expect(b.names == ["One"] && !b["One"].enabled)
        #expect(try sync(&a, &cloud, true).isEmpty && a["One"].enabled && a.names == ["One"])
    }

    /// Whatever the devices do, the one that keeps its switches runs what it
    /// ran, and the other hears nothing of them.
    @Test(arguments: 0..<40) func nothingSwitchesByItself(seed: UInt64) throws {
        var r = SyncTests.Seeded(state: seed &* 7919 + 1), n = 0
        var (a, b, cloud) = try pair()
        func edit(_ d: inout Device) {
            n += 1
            let i = d.config.policies.indices.randomElement(using: &r)
            switch Int.random(in: 0..<9, using: &r) {
            case 0: d.add("N\(n)") { $0.domains = ["n\(n).example"] }
            case 1: if let i, d.config.policies.count > 1 { remove(d.config.policies[i].id, &d) }
            case 2: if let i { d.config.policies[i].enabled.toggle() }
            case 3: if let i { d.config.policies[i].folder = d.config.folders.randomElement(using: &r)?.name }
            case 4: d.config.folders.append(Folder(name: "F\(n)"))
            case 5: if let f = d.config.folders.indices.randomElement(using: &r) { d.config.folders[f].off = d.config.folders[f].off == true ? nil : true }
            case 6: if let i, let p = d.config.profiles.randomElement(using: &r) { d.config.setOn(Bool.random(using: &r), policy: d.config.policies[i].id, in: p.id) }
            case 7: d.config.addProfile(name: "P\(n)")
            default: if let i { d.config.policies[i].domains = ["x\(n).example"] }
            }
            d.config.groupFolders()
        }
        for _ in 0..<12 {
            for _ in 0..<Int.random(in: 0..<3, using: &r) { edit(&a) }
            for _ in 0..<Int.random(in: 0..<3, using: &r) { edit(&b) }
            for _ in 0..<2 {
                _ = try sync(&a, &cloud, true)
                let was = on(b), had = Set(b.names)
                _ = try sync(&b, &cloud, false)
                let now = on(b), left = Set(b.names)
                for (p, names) in was { if let new = now[p] { #expect(new == names.intersection(left), "\(p)") } }
                #expect(now.values.allSatisfy { $0.isSubset(of: had) })
                let doc = try #require(cloud), before = on(a, folders: false), old = Set(a.names)
                _ = try sync(&a, &cloud, true)
                #expect(cloud == doc)
                for (p, names) in before { if let new = on(a, folders: false)[p] { #expect(new.intersection(old).isSubset(of: names), "\(p)") } }
            }
        }
    }
}
