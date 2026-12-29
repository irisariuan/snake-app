import Foundation
import Testing
@testable import SnakeKit

/// What the screens ask of the sync to keep something on one device.
@MainActor @Suite struct KeepHereAppTests {
    @MainActor final class Device {
        var saved = ClientConfig(), saves = 0, sync: PolicySync!
        /// Runs while the settings are read, once.
        var meanwhile: (() -> Void)?

        init(_ cloud: MemoryCloud, _ safe: MemorySafe, file: URL? = nil) {
            (saved.profileSwitches, saved.useExits) = (true, true)
            let settings = PolicySync.Settings(ready: { .yes }, read: { [unowned self] in
                let c = saved
                meanwhile?()
                meanwhile = nil
                return c
            }, change: { [unowned self] edit in
                var c = saved
                try edit(&c)
                (saved, saves) = (c, saves + 1)
                return nil
            }, changes: { [unowned self] in saves })
            sync = PolicySync(cloud: cloud, safe: safe, settings: settings, file: file, wait: .seconds(60))
        }

        func add(_ name: String, _ edit: (inout Policy) -> Void = { _ in }) {
            var p = Policy(id: saved.nextPolicyID, name: name)
            (p.exit, p.domains) = (Exit.directID, ["\(name.lowercased()).example"])
            edit(&p)
            saved.policies.append(p)
        }
        func item(_ name: String) -> SyncedItem { .policy(saved.policies.first { $0.name == name }?.uid ?? "") }
        /// As the editors and menus do it.
        func keep(_ item: SyncedItem, removing: Bool = false) {
            saved.setOnlyHere(item, true)
            sync.kept(item, in: saved, removing: removing)
        }
        func sites(_ name: String) -> [String]? { saved.policies.first { $0.name == name }?.domains }
        func edit(_ name: String, _ sites: String...) {
            if let i = saved.policies.firstIndex(where: { $0.name == name }) { saved.policies[i].domains = sites }
        }
        var names: [String] { saved.policies.map(\.name).sorted() }
    }

    private func pair(_ setUp: (Device) -> Void = { _ in }) async -> (Device, Device, MemoryCloud) {
        let cloud = MemoryCloud(), safe = MemorySafe(), a = Device(cloud, safe), b = Device(cloud, safe)
        a.add("One")
        a.add("Two")
        setUp(a)
        _ = await a.sync.turnOn()
        _ = await b.sync.turnOn()
        return (a, b, cloud)
    }

    private func meet(_ devices: Device...) async {
        for _ in 0..<2 { for d in devices { await d.sync.sync() } }
    }

    @Test func staysThereOrGoes() async {
        let (a, b, _) = await pair()
        #expect(a.sync.isThere(a.item("One")) && !a.sync.isOnlyHere(a.item("One"), in: a.saved))
        a.keep(a.item("One"))
        a.keep(a.item("Two"), removing: true)
        #expect(!a.sync.isThere(a.item("Two")))
        a.edit("One", "mine.example")
        await meet(a, b)
        #expect(a.names == ["One", "Two"] && b.names == ["One"])
        #expect(b.sites("One") == ["one.example"] && a.sites("One") == ["mine.example"])
        #expect(a.sync.isOnlyHere(a.item("One"), in: a.saved) && a.sync.isThere(a.item("One")) && a.sync.keepsSomething)
        #expect(!b.sync.keepsSomething)
    }

    @Test func comesBackAsTheOthersHaveIt() async {
        let (a, b, _) = await pair()
        let one = a.item("One")
        a.keep(one)
        #expect(!a.sync.differs(one, in: a.saved))
        a.edit("One", "mine.example")
        b.edit("One", "theirs.example")
        await meet(a, b)
        #expect(a.sync.differs(one, in: a.saved))
        a.sync.take(one, in: a.saved)
        #expect(a.sync.isTaking(one) && !a.sync.isOnlyHere(one, in: a.saved))
        await meet(a, b)
        #expect(!a.sync.isTaking(one) && !a.saved.isOnlyHere(one) && !a.sync.keepsSomething)
        #expect(a.sites("One") == ["theirs.example"] && b.sites("One") == ["theirs.example"])
    }

    @Test func goesOutAsItIsHere() async {
        let (a, b, _) = await pair()
        let one = a.item("One")
        a.keep(one)
        a.edit("One", "mine.example")
        b.edit("One", "theirs.example")
        await meet(a, b)
        a.saved.setOnlyHere(one, false)
        a.sync.shared(one, in: a.saved)
        await meet(a, b)
        #expect(a.sites("One") == ["mine.example"] && b.sites("One") == ["mine.example"])
    }

    @Test func becomesTwo() async {
        let (a, b, _) = await pair()
        a.keep(a.item("One"))
        a.edit("One", "mine.example")
        await meet(a, b)
        a.saved.policies[a.saved.policies.firstIndex { $0.name == "One" }!].uid = "other"
        a.saved.policies[a.saved.policies.firstIndex { $0.name == "One" }!].onlyHere = nil
        a.saved.policies[a.saved.policies.firstIndex { $0.name == "One" }!].name = "Mine"
        await meet(a, b)
        #expect(a.names == ["Mine", "One", "Two"] && b.names == a.names)
        #expect(a.sites("One") == ["one.example"] && b.sites("Mine") == ["mine.example"])
    }

    @Test func aNewNameWithTheMark() async {
        for (removing, there) in [(false, ["L"]), (true, [])] {
            let (a, b, _) = await pair { d in d.saved.ruleLists = [{ var l = RuleList(name: "L"); l.domains = ["l.example"]; return l }()] }
            (a.saved.ruleLists[0].name, a.saved.ruleLists[0].onlyHere) = ("Mine", true)
            a.sync.kept(.list("Mine"), was: .list("L"), in: a.saved, removing: removing)
            await meet(a, b)
            #expect(b.saved.ruleLists.map(\.name) == there)
            #expect(a.saved.ruleLists.map(\.name).sorted() == (there + ["Mine"]).sorted())
            // And back, under one more name.
            let i = a.saved.ruleLists.firstIndex { $0.name == "Mine" }!
            (a.saved.ruleLists[i].name, a.saved.ruleLists[i].onlyHere) = ("Ours", nil)
            a.sync.shared(.list("Ours"), was: .list("Mine"), in: a.saved)
            await meet(a, b)
            #expect(b.saved.ruleLists.map(\.name).sorted() == (there + ["Ours"]).sorted())
        }
    }

    /// The choice comes while a round runs that has read the settings already.
    @Test func chosenDuringARound() async {
        let (a, b, _) = await pair()
        a.edit("Two", "new.example")
        a.meanwhile = {
            a.keep(a.item("One"), removing: true)
            a.edit("One", "secret.example")
        }
        await meet(a, b)
        #expect(b.names == ["Two"] && b.sites("Two") == ["new.example"] && a.sites("One") == ["secret.example"])
    }

    @Test func aUsedOneIsNotRemoved() async {
        let (a, b, _) = await pair { d in
            d.saved.ruleLists = [{ var l = RuleList(name: "L"); l.domains = ["l.example"]; return l }()]
            d.saved.policies[0].lists = ["L"]
        }
        #expect(a.sync.usedThere(.list("L")) == ["One"] && a.sync.usedThere(.list("M")).isEmpty)
        // One of its own that others do not have: the policy asks.
        a.saved.ruleLists.append({ var l = RuleList(name: "New"); (l.domains, l.onlyHere) = (["new.example"], true); return l }())
        let i = a.saved.policies.firstIndex { $0.name == "One" }!
        a.saved.policies[i].lists = ["L", "New"]
        #expect(a.sync.problems(of: a.saved.policies[i], in: a.saved) == [.uses(.list("New"), name: "New")])
        await meet(a, b)
        #expect(b.saved.policies.first { $0.name == "One" }?.lists == ["L"] && b.saved.ruleLists.map(\.name) == ["L"])
        a.saved.setOnlyHere(.list("New"), false)
        await meet(a, b)
        #expect(b.saved.policies.first { $0.name == "One" }?.lists == ["L", "New"])
    }

    @Test func aFolderWithAllInIt() async {
        let (a, b, _) = await pair { d in
            d.saved.folders = [Folder(name: "F")]
            d.saved.policies[0].folder = "F"
        }
        a.keep(.folder("F"), removing: true)
        await meet(a, b)
        #expect(b.names == ["Two"] && b.saved.folders.isEmpty && a.names == ["One", "Two"])
        a.saved.setOnlyHere(.folder("F"), false)
        a.sync.shared(.folder("F"), in: a.saved)
        await meet(a, b)
        #expect(b.names == ["One", "Two"] && b.saved.folders.map(\.name) == ["F"])
    }

    @Test func refreshingAListKeepsItsMark() {
        var c = ClientConfig(), l = RuleList(name: "L")
        (l.domains, l.source, l.onlyHere) = (["a.example"], "https://l.example/", true)
        c.ruleLists = [l]
        var new = RuleList(name: "x")
        new.domains = ["b.example"]
        #expect(c.refreshList(l, with: RuleListImport(list: new)) == .changed)
        #expect(c.ruleLists[0].onlyHere == true && c.ruleLists[0].domains == ["b.example"])
    }

    /// The choices are not lost when the app closes before the next round.
    @Test func choicesAreKept() async throws {
        let cloud = MemoryCloud(), safe = MemorySafe(), file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let a = Device(cloud, safe, file: file), b = Device(cloud, safe)
        a.add("One")
        _ = await a.sync.turnOn()
        _ = await b.sync.turnOn()
        a.keep(a.item("One"), removing: true)
        a.sync.setSyncsDNS(false)
        await a.sync.onDisk()
        let again = Device(cloud, safe, file: file)
        again.saved = a.saved
        #expect(!again.sync.withDNS && !again.sync.isThere(again.item("One")))
        await again.sync.sync()
        await b.sync.sync()
        #expect(b.names.isEmpty && again.names == ["One"])
    }

    // MARK: Found in the review

    @Test func aFolderGivesNothingAway() async {
        let (a, b, _) = await pair { d in
            d.saved.folders = [Folder(name: "F")]
            d.saved.policies[0].folder = "F"
        }
        a.add("Secret") { ($0.folder, $0.onlyHere, $0.uid) = ("F", true, "secret") }
        a.keep(.folder("F"))
        await meet(a, b)
        a.saved.share(folder: "F") { a.sync.isThere($0) }
        a.sync.shared(.folder("F"), in: a.saved)
        await meet(a, b)
        #expect(b.names == ["One", "Two"] && a.saved.isOnlyHere(.policy("secret")) && !a.saved.isOnlyHere(a.item("One")) && !a.saved.isOnlyHere(.folder("F")))
    }

    @Test func deletedBeforeTheNextRound() async {
        let (a, b, _) = await pair()
        a.keep(a.item("One"))
        a.saved.policies.removeAll { $0.name == "One" }
        await meet(a, b)
        #expect(b.names == ["One", "Two"] && a.names == b.names)
    }

    @Test func theirRulesWaitForAYes() async {
        for deletes in [false, true] {
            let (a, b, _) = await pair()
            a.keep(a.item("One"))
            await meet(a, b)
            let i = b.saved.policies.firstIndex { $0.name == "One" }!
            b.saved.policies[i].mitm = ["bank.example"]
            await meet(b, a)
            #expect(a.saved.policies.first { $0.name == "One" }?.mitm == [])
            if deletes { a.saved.policies.removeAll { $0.name == "One" } } else { a.sync.take(a.item("One"), in: a.saved) }
            await meet(a, b)
            let one = a.saved.policies.first { $0.name == "One" }
            #expect(one?.mitm == ["bank.example"] && one?.mitmHeld == true && one?.onlyHere == nil)
        }
    }

    @Test func aListThatAKeptPolicyUsesWaitsToo() async {
        let (a, b, _) = await pair { d in
            d.saved.mitmLists = [{ var l = MITMList(name: "M"); l.lines = ["a.example"]; return l }()]
            d.saved.policies[0].mitmLists = ["M"]
        }
        for d in [a, b] { for i in d.saved.policies.indices { d.saved.policies[i].useMITM() } }
        a.keep(a.item("One"))
        await meet(a, b)
        #expect(a.saved.policies.first { $0.name == "One" }?.mitmHeld != true)
        b.saved.mitmLists[0].lines = ["a.example", "bank.example"]
        await meet(b, a)
        #expect(a.saved.mitmLists[0].lines.contains("bank.example") && a.saved.policies.first { $0.name == "One" }?.mitmHeld == true)
    }

    @Test func whatIsGoneThereCannotBeTaken() async {
        let (a, b, _) = await pair()
        a.keep(a.item("One"))
        await meet(a, b)
        b.saved.policies.removeAll { $0.name == "One" }
        await b.sync.sync()
        a.edit("One", "mine.example")
        a.sync.take(a.item("One"), in: a.saved)
        await meet(a, b)
        #expect(a.sites("One") == ["mine.example"] && a.sync.isOnlyHere(a.item("One"), in: a.saved) && b.names == ["Two"])
    }

    @Test func whatWaitedMeetsTheOthersChanges() async {
        for sameField in [false, true] {
            let (a, b, _) = await pair { d in
                d.saved.ruleLists = [{ var l = RuleList(name: "L"); l.domains = ["l.example"]; return l }()]
            }
            a.saved.ruleLists.append({ var l = RuleList(name: "New"); (l.domains, l.onlyHere) = (["new.example"], true); return l }())
            a.saved.policies[a.saved.policies.firstIndex { $0.name == "One" }!].lists = ["New"]
            if sameField { a.edit("One", "one.example", "mine.example") }
            await meet(a, b)
            b.edit("One", "one.example", "theirs.example")
            await meet(b, a)
            a.saved.setOnlyHere(.list("New"), false)
            await meet(a, b)
            // Both are there, or there are two of it, as after any clash.
            let all = a.saved.policies.filter { $0.name.hasPrefix("One") }
            #expect(all.flatMap(\.domains).contains("theirs.example") && all.contains { $0.lists == ["New"] })
            #expect(!sameField || all.flatMap(\.domains).contains("mine.example"))
            #expect(a.names == b.names)
        }
    }

    @Test func routersOfAProfileKeptHere() async {
        let (a, b, _) = await pair { d in
            d.saved.addProfile(name: "Home")
            d.saved.routers = [RouterLink(key: "r", name: "R"), RouterLink(key: "s", name: "S")]
            d.saved.profiles[0].routers = ["r"]
        }
        b.saved.routers = a.saved.routers
        await meet(b, a)
        let mine = a.saved.addProfile(name: "Mine").id
        a.saved.profiles[a.saved.profiles.firstIndex { $0.id == mine }!].onlyHere = true
        a.saved.link(router: "r", to: mine)
        await meet(a, b)
        #expect(b.saved.profiles.map(\.name) == ["Home"] && b.saved.profiles[0].routers == ["r"])
        #expect(a.saved.profile(linkedTo: "r")?.name == "Mine")
        // Another router that they link goes on as before, but not one it has.
        a.saved.link(router: "s", to: mine)
        await meet(a, b)
        b.saved.link(router: "s", to: b.saved.profiles[0].id)
        await meet(b, a)
        #expect(b.saved.profiles[0].routers.sorted() == ["r", "s"])
        #expect(a.saved.profile(linkedTo: "s")?.name == "Mine" && a.saved.profile(linkedTo: "r")?.name == "Mine")
        // Once it gives them up, they are here as they are there.
        a.saved.profiles[a.saved.profiles.firstIndex { $0.id == mine }!].routers = ["s"]
        await meet(a, b)
        #expect(b.saved.profiles[0].routers.sorted() == ["r", "s"] && a.saved.profile(linkedTo: "r")?.name == "Home")
        a.saved.removeProfile(id: mine)
        await meet(a, b)
        #expect(b.saved.profiles[0].routers.sorted() == ["r", "s"] && a.saved.profiles.map(\.routers.count) == [2])
        // Taken away on purpose, it goes.
        a.saved.profiles[0].routers = ["r"]
        await meet(a, b)
        #expect(b.saved.profiles[0].routers == ["r"])
    }

    @Test func itsOwnSwitchesStay() async {
        let (a, b, _) = await pair()
        await a.sync.keepSwitches()
        let one = a.item("One")
        a.saved.policies[a.saved.policies.firstIndex { $0.name == "One" }!].enabled = false
        a.keep(one)
        await meet(a, b)
        a.sync.take(one, in: a.saved)
        await meet(a, b)
        #expect(a.saved.policies.first { $0.name == "One" }?.enabled == false && b.saved.policies.first { $0.name == "One" }?.enabled == true)
    }

    @Test func whatProfilesDoWithATakenOne() async {
        let (a, b, _) = await pair { d in
            d.saved.addProfile(name: "Home")
            d.saved.profiles[0].policies = [2]
        }
        let one = a.item("One")
        a.keep(one)
        await meet(a, b)
        a.saved.profiles[0].policies = [1, 2]
        a.saved.profiles[0].setExit(Exit.blockID, policy: 1)
        await meet(a, b)
        #expect(a.saved.profiles[0].policies == [1, 2])
        a.sync.take(one, in: a.saved)
        await meet(a, b)
        for d in [a, b] { #expect(d.saved.profiles[0].policies == [2] && (d.saved.profiles[0].exits ?? [:]).isEmpty) }
    }

    @Test func sharedAgainAndDeleted() async {
        let (a, b, _) = await pair()
        let one = a.item("One")
        a.keep(one)
        a.saved.setOnlyHere(one, false)
        a.sync.shared(one, in: a.saved)
        a.saved.policies.removeAll { $0.name == "One" }
        await meet(a, b)
        #expect(a.names == ["Two"] && b.names == ["Two"])
    }

    @Test func keptAfterItWaited() async {
        let (a, b, _) = await pair()
        a.saved.ruleLists.append({ var l = RuleList(name: "New"); (l.domains, l.onlyHere) = (["new.example"], true); return l }())
        a.saved.policies[a.saved.policies.firstIndex { $0.name == "One" }!].lists = ["New"]
        await meet(a, b)
        b.edit("One", "first.example")
        await meet(b, a)
        a.keep(a.item("One"))
        b.edit("One", "second.example")
        await meet(b, a)
        #expect(b.names == ["One", "Two"] && a.names == b.names && b.sites("One") == ["second.example"])
    }

    @Test func aRouterTakenFromItsOwnVersion() async {
        let (a, b, _) = await pair { d in
            d.saved.addProfile(name: "Home")
            d.saved.routers = [RouterLink(key: "r", name: "R")]
            d.saved.profiles[0].routers = ["r"]
        }
        b.saved.routers = a.saved.routers
        await meet(b, a)
        let home = SyncedItem.profile(a.saved.profiles[0].uid ?? "")
        a.keep(home)
        await meet(a, b)
        a.saved.profiles[0].routers = []
        a.saved.setOnlyHere(home, false)
        a.sync.shared(home, in: a.saved)
        await meet(a, b)
        #expect(a.saved.profiles[0].routers.isEmpty && b.saved.profiles[0].routers.isEmpty)
    }

    /// Accepting all that comes in is no yes to a version of a list that was
    /// turned down here, also for a policy that is only here.
    @Test func turnedDownListStaysSo() async {
        for keeps in [false, true] {
            let (a, b, _) = await pair { d in
                d.saved.mitmLists = ["M", "N"].map { MITMList(name: $0, lines: ["a.example"]) }
                d.saved.policies[0].mitmLists = ["M"]
                d.saved.policies[1].mitmLists = ["N"]
            }
            if keeps { for n in ["One", "Two"] { a.keep(a.item(n)) } }
            a.saved.mitmLists[0].offer(MITMUpdate(lines: ["*"], mark: MITMUpdate.mark(of: ["*"])))
            a.saved.mitmLists[0].answer(false)
            a.saved.intercepts.acceptsIncoming = true
            await meet(a, b)
            for i in 0..<2 { b.saved.mitmLists[i].lines = ["*"] }
            await meet(b, a)
            #expect(a.saved.mitmLists.map(\.lines) == [["*"], ["*"]])
            func held(_ n: String) -> Bool? { a.saved.policies.first { $0.name == n }?.mitmHeld }
            #expect(held("One") == true && held("Two") == nil, "keeps: \(keeps)")
        }
    }

    /// Rules typed in the box of this device never leave it.
    @Test func rulesOfThisDevice() async {
        let (a, b, _) = await pair()
        let i = a.saved.policies.firstIndex { $0.name == "One" }!, was = a.saved.policies[i]
        var box = RulesHereText(was, together: false)
        (box.rules, box.sites) = ("mine.example\ncidr:192.0.2.0/24", "mine.example")
        a.saved.policies[i] = box.added(to: was, was: was)
        await meet(a, b)
        #expect(b.sites("One") == ["one.example"] && b.saved.policies.allSatisfy { $0.cidrs.isEmpty && $0.mitm.isEmpty && $0.rulesHere == nil })
        b.edit("One", "one.example", "more.example")
        await meet(b, a)
        #expect(a.sites("One") == ["one.example", "more.example", "mine.example"] && a.saved.policies[i].here.count == 3)
        #expect(a.saved.policies[i].mitmHeld == nil)
        b.saved.policies.removeAll { $0.name == "One" }
        await meet(b, a)
        #expect(b.names == ["Two"] && a.saved.policies.contains { $0.domains == ["mine.example"] && !$0.enabled && $0.onlyHere == true })
    }

    /// A redirect: rule of another device for a site that only this device opens
    /// waits for a yes, unless all that comes in is accepted.
    @Test func redirectToASiteOpenedHere() async {
        for accepts in [false, true] {
            let (a, b, _) = await pair()
            let i = a.saved.policies.firstIndex { $0.name == "One" }!, was = a.saved.policies[i]
            var box = RulesHereText(was, together: false)
            box.sites = "bank.example"
            a.saved.policies[i] = box.added(to: was, was: was)
            a.saved.intercepts.acceptsIncoming = accepts
            await meet(a, b)
            b.edit("One", "one.example", "two.example")
            await meet(b, a)
            #expect(a.saved.policies[i].mitmHeld == nil)
            b.edit("One", "one.example", "redirect:bank.example;to:other.example")
            await meet(b, a)
            let p = a.saved.policies[i]
            #expect(p.mitmHeld == (accepts ? nil : true) && p.mitm == ["bank.example"], "\(accepts)")
            guard !accepts else { continue }
            #expect(p.mitmAgreed?.lines == ["bank.example"] && p.mitmAgreed?.redirects == [])
            // Also through later rounds, about other things.
            b.edit("Two", "other.example")
            await meet(b, a)
            #expect(a.sites("Two") == ["other.example"] && a.saved.policies[i].mitmHeld == true && a.saved.policies[i].mitmAgreed?.lines == ["bank.example"])
            a.edit("Two", "again.example")
            a.saved.intercepts.acceptsIncoming = true
            await meet(a, b)
            #expect(b.sites("Two") == ["again.example"] && a.saved.policies[i].mitmHeld == true)
            // Until there is nothing to ask any more.
            b.edit("One", "one.example", "two.example")
            await meet(b, a)
            #expect(a.saved.policies[i].mitmHeld == nil && a.saved.policies[i].mitm == ["bank.example"])
        }
    }
}
