import Foundation

// What the person keeps on this device (OnlyHere.swift) never gets into a
// round. SyncHere takes it out of the settings before one and puts it back
// after. To the round the other devices' version of such a thing is there in
// its place, as it was after the last round (SyncState.local): nothing about
// it was changed or deleted here.

/// Numbers and ids that the round must not give to something new.
struct TakenIDs: Sendable {
    var policy = 0, profile = 0
    var exits = Set<String>()
}

struct SyncHere {
    /// The settings as they are.
    private let whole: ClientConfig
    /// What the round is about.
    private(set) var shared: ClientConfig
    /// What is kept here, for the next round.
    private(set) var items = Set<SyncedItem>()
    private(set) var notices: [SyncNotice] = []

    private let local: SyncLocal
    private let syncsDNS: Bool, syncsSwitches: Bool
    private let wasLent: [String: Set<String>]
    /// SyncState.lent after this round.
    private(set) var lent: [String: Set<String>]?
    /// The others' version comes in the place of this device's, or of none.
    private var movedIn = Set<SyncedItem>()
    private var policies = Set<Int>(), profiles = Set<Int>(), exits = Set<String>()
    private var folders = Set<String>(), lists = Set<String>(), mitmLists = Set<String>(), scripts = Set<String>()

    var taken: TakenIDs {
        TakenIDs(policy: whole.policies.map(\.id).max() ?? 0, profile: whole.profiles.map(\.id).max() ?? 0, exits: Set(whole.exits.map(\.id)))
    }

    /// - Parameters:
    ///   - before: what was kept here after the last round. One that is gone
    ///     since makes room for the other devices' version.
    ///   - lent: SyncState.lent.
    ///   - removing: what the person wants taken from the other devices.
    ///   - taking: what is on all devices again, as the others have it.
    ///   - dns: whether this device syncs the encrypted DNS settings.
    ///   - switches: whether it syncs which policies are on.
    ///   - cloud: what is in iCloud now. What was deleted there meanwhile
    ///     cannot be taken: the version here stays, and stays here.
    init(_ config: ClientConfig, local: SyncLocal, before: Set<SyncedItem>, lent: [String: Set<String>], removing: Set<SyncedItem>, taking: Set<SyncedItem>, dns: Bool, switches: Bool, cloud: SyncDoc?) throws {
        var whole = config
        whole.markWithin()
        self.whole = whole
        self.local = local
        syncsDNS = dns
        syncsSwitches = switches
        wasLent = lent
        shared = whole
        if !dns || !lent.isEmpty || !before.isEmpty || !removing.isEmpty || !taking.isEmpty || whole.keepsSomething { try split(before, removing, taking.filter { cloud?.has($0) ?? true }) }
    }

    private mutating func split(_ before: Set<SyncedItem>, _ removing: Set<SyncedItem>, _ taking: Set<SyncedItem>) throws {
        for p in whole.policies where whole.isOnlyHere(p) {
            policies.insert(p.id)
            if let u = p.uid { items.insert(.policy(u)) }
        }
        for p in whole.profiles where p.onlyHere == true && p.from == nil {
            profiles.insert(p.id)
            if let u = p.uid { items.insert(.profile(u)) }
        }
        for e in whole.exits where e.onlyHere == true {
            exits.insert(e.id)
            if let u = e.uid { items.insert(.exit(u)) }
        }
        for f in whole.folders where whole.isOnlyHere(f) { folders.insert(f.name); items.insert(.folder(f.name)) }
        for l in whole.ruleLists where l.onlyHere == true && l.from == nil { lists.insert(l.name); items.insert(.list(l.name)) }
        for l in whole.mitmLists where l.onlyHere == true { mitmLists.insert(l.name); items.insert(.mitmList(l.name)) }
        for x in whole.extensions where x.onlyHere == true && x.from == nil { scripts.insert(x.name.extensionKey); items.insert(.script(x.name.extensionKey)) }

        shared.policies = shared.policies.filter { !policies.contains($0.id) }.map(\.withoutHere)
        shared.profiles.removeAll { profiles.contains($0.id) }
        shared.exits.removeAll { exits.contains($0.id) }
        shared.folders.removeAll { folders.contains($0.name) }
        shared.ruleLists.removeAll { lists.contains($0.name) && $0.from == nil }
        shared.mitmLists.removeAll { mitmLists.contains($0.name) }
        shared.extensions.removeAll { scripts.contains($0.name.extensionKey) && $0.from == nil }

        // Of these only the number stays: the round puts the others' version in.
        let taken = taking.intersection(items).subtracting(removing).filter(isThere)
        items.subtract(taken)
        for item in taken {
            switch item {
            case .policy(let u): whole.policies.filter { $0.uid == u }.forEach { policies.remove($0.id) }
            case .profile(let u): whole.profiles.filter { $0.uid == u }.forEach { profiles.remove($0.id) }
            case .exit(let u): whole.exits.filter { $0.uid == u }.forEach { exits.remove($0.id) }
            case .folder(let n): folders.remove(n)
            case .list(let n): lists.remove(n)
            case .mitmList(let n): mitmLists.remove(n)
            case .script(let n): scripts.remove(n)
            }
        }

        /// The others' version stands there: it is kept here, or was until its
        /// version here was deleted.
        let items = items
        func stands(_ item: SyncedItem, _ isHere: Bool) -> Bool { !removing.contains(item) && (items.contains(item) || taken.contains(item) || before.contains(item) && !isHere) }
        movedIn = taken.union(before.filter { !whole.has($0) && stands($0, false) })
        try others(stands)
        holdBack()
        try othersPolicies(stands)
        placeFolders()
        // The others hear of no default profile that they do not have.
        if let d = shared.defaultProfile, profiles.contains(d) {
            shared.defaultProfile = shared.profiles.first { $0.uid != nil && $0.uid == local.defaultProfile }?.id
        }
        if let d = shared.profilePick, profiles.contains(d) { shared.profilePick = nil }
        if !syncsDNS { try (local.dns ?? [:]).putDNS(in: &shared) }
    }

    /// The other devices have a version of it.
    private func isThere(_ item: SyncedItem) -> Bool { local.has(item) }

    /// Puts in what the other devices have: all but policies.
    private mutating func others(_ stands: (SyncedItem, Bool) -> Bool) throws {
        func put<T>(_ list: inout [T], _ all: [SyncFields], _ key: String, _ name: (T) -> String?, _ item: (String) -> SyncedItem, _ make: (SyncFields) throws -> T) rethrows {
            let has = Set(list.compactMap(name)), order = all.keys(key)
            for (i, f) in all.enumerated() {
                guard let k = f.text(key), stands(item(k), has.contains(k)) else { continue }
                let new = try make(f), ahead = Set(order[..<i])
                let at = list.lastIndex { name($0).map(ahead.contains) == true }.map { $0 + 1 } ?? 0
                list.insert(new, at: at)
            }
        }
        // A policy of theirs can name an exit that was deleted here.
        let used = Set(local.policies.filter { f in f.text("uid").map { u in stands(.policy(u), whole.policies.contains { $0.uid == u }) } ?? false }.flatMap(\.exitsNamed))
        let ids = Dictionary(whole.exits.map { ($0.uid ?? "", $0.id) }, uniquingKeysWith: { a, _ in a })
        var next = 1, given = Set(whole.exits.map(\.id))
        func freeExit() -> String {
            while !given.insert("e\(next)").inserted { next += 1 }
            return "e\(next)"
        }
        let hasExits = Set(shared.exits.compactMap(\.uid))
        for (i, f) in local.exits.enumerated() {
            guard let u = f.text("uid"), !hasExits.contains(u), stands(.exit(u), ids[u] != nil) || used.contains(u) else { continue }
            let e = try f.merging(["id": .string(ids[u] ?? freeExit()), "name": f["name"] ?? .string("")]) { _, new in new }.decoded(Exit.self)
            let ahead = Set(local.exits[..<i].compactMap { $0.text("uid") })
            shared.exits.insert(e, at: shared.exits.lastIndex { $0.uid.map(ahead.contains) == true }.map { $0 + 1 } ?? 0)
        }
        try put(&shared.folders, local.folders, "name", \.name, SyncedItem.folder) { f in
            var new = try f.decoded(Folder.self)
            if !syncsSwitches { new.off = whole.folders.first { $0.name == new.name }?.off }
            return new
        }
        try put(&shared.ruleLists, local.lists, "name", \.name, SyncedItem.list) { try $0.decoded(RuleList.self) }
        try put(&shared.mitmLists, local.mitmLists, "name", \.name, SyncedItem.mitmList) { try $0.decoded(MITMList.self) }
        let scripts = local.extensions.map { f in f.merging(["key": .string(f.text("name")?.extensionKey ?? "")]) { _, new in new } }
        try put(&shared.extensions, scripts, "key", { $0.name.extensionKey }, SyncedItem.script) { f in
            try f.merging(["code": .string("")]) { old, _ in old }.decoded(ExtensionCode.self)
        }
        let numbers = Dictionary(whole.profiles.map { ($0.uid ?? "", $0.id) }, uniquingKeysWith: { a, _ in a })
        var number = whole.profiles.map(\.id).max() ?? 0
        try put(&shared.profiles, local.profiles, "uid", \.uid, SyncedItem.profile) { f in
            let u = f.text("uid") ?? ""
            if numbers[u] == nil { number += 1 }
            return try f.without(["policies"]).merging(["id": .int(Int64(numbers[u] ?? number)), "name": .string("")]) { old, _ in old }.decoded(Profile.self)
        }
        // A profile only they have now runs what it runs there.
        let uids = Dictionary(shared.policies.compactMap { p in p.uid.map { ($0, p.id) } }, uniquingKeysWith: { a, _ in a })
        let kept = Set(whole.profiles.filter { !profiles.contains($0.id) }.map(\.id)), here = local.policies.byKey("uid")
        for i in shared.profiles.indices where !kept.contains(shared.profiles[i].id) {
            guard let u = shared.profiles[i].uid, let f = local.profiles.byKey("uid")[u] else { continue }
            shared.profiles[i].policies = f.texts("policies").compactMap { uids[$0] }
            if !syncsSwitches, let mine = whole.profiles.first(where: { $0.uid == u }) {
                let has = Set(shared.policies.map(\.id))
                shared.profiles[i].policies = mine.policies.filter(has.contains)
            }
            for (uid, id) in uids {
                if let ref = here[uid]?["exits"]?.fields?.text(u) { shared.profiles[i].setExit(exitID(ref), policy: id) }
            }
        }
        // A router that went to a profile kept here is still the other one's there.
        let away = Set(whole.profiles.filter { profiles.contains($0.id) }.flatMap(\.routers))
        // And here again, once no profile of this device has it.
        let has = Set(whole.profiles.flatMap(\.routers)), saved = Set(whole.routers.map(\.key))
        if !away.isEmpty || !wasLent.isEmpty {
            let was = local.profiles.byKey("uid")
            for i in shared.profiles.indices {
                guard let u = shared.profiles[i].uid, let old = was[u]?.texts("routers") else { continue }
                let now = Set(shared.profiles[i].routers), gone = Set(old).intersection(away)
                let back = (wasLent[u] ?? []).subtracting(has).intersection(saved)
                shared.profiles[i].routers = old.filter { now.contains($0) || gone.contains($0) || back.contains($0) } + shared.profiles[i].routers.filter { !old.contains($0) }
                if !gone.isEmpty, !items.contains(.profile(u)) { lent = (lent ?? [:]).merging([u: gone]) { $0.union($1) } }
            }
        }
        // A router belongs to one profile.
        var linked = Set<String>()
        for i in shared.profiles.indices { shared.profiles[i].routers.removeAll { !linked.insert($0).inserted } }
    }

    private func exitID(_ ref: String) -> String? {
        ref == Exit.directID || ref == Exit.blockID ? ref : shared.exits.first { $0.uid == ref }?.id
    }

    /// Policies on all devices that use something the others do not have, or
    /// would take more there: the others keep the version they have.
    private mutating func holdBack() {
        let waits = shared.policies.filter { p in p.from == nil && (whole.policies.first { $0.id == p.id }.map { !why($0).isEmpty } ?? false) }
        policies.formUnion(waits.map(\.id))
        shared.policies.removeAll { policies.contains($0.id) }
        for u in waits.compactMap(\.uid) { held.insert(.policy(u)) }
    }

    /// Of `policies`, those not kept here on purpose.
    private(set) var held = Set<SyncedItem>()

    private func why(_ p: Policy) -> [SyncProblem] {
        whole.syncProblems(p) { item in
            switch item {
            case .exit(let u): shared.exits.contains { $0.uid == u }
            case .list(let n): shared.ruleLists.contains { $0.name == n }
            case .mitmList(let n): shared.mitmLists.contains { $0.name == n }
            case .script(let n): shared.extensions.contains { $0.name.extensionKey == n.extensionKey }
            case .folder(let n): shared.folders.contains { $0.name == n }
            default: true
            }
        }
    }

    private mutating func othersPolicies(_ stands: (SyncedItem, Bool) -> Bool) throws {
        let ids = Dictionary(whole.policies.map { ($0.uid ?? "", $0.id) }, uniquingKeysWith: { a, _ in a })
        // Also of one that comes from there: what profiles do with it does too.
        let away = policies.union(movedIn.compactMap { if case .policy(let u) = $0 { ids[u] } else { nil } })
        for i in shared.profiles.indices {
            shared.profiles[i].policies.removeAll(where: away.contains)
            for id in away { shared.profiles[i].setExit(nil, policy: id) }
        }
        var next = whole.nextPolicyID, added = false
        let has = Set(shared.policies.compactMap(\.uid)), order = local.policies.keys("uid")
        for (i, f) in local.policies.enumerated() {
            guard let u = f.text("uid"), !has.contains(u), held.contains(.policy(u)) || stands(.policy(u), ids[u] != nil) else { continue }
            let id = ids[u] ?? next
            if ids[u] == nil { next += 1 }
            var p = try f.without(["exit", "exits"]).merging(["id": .int(Int64(id)), "name": .string(""), "enabled": .bool(false)]) { old, new in old }.decoded(Policy.self)
            p.exit = f.text("exit").flatMap(exitID)
            // Its switches are this device's.
            if !syncsSwitches { p.enabled = whole.policies.first { $0.id == id }?.enabled ?? false }
            let ahead = Set(order[..<i])
            shared.policies.insert(p, at: shared.policies.lastIndex { $0.uid.map(ahead.contains) == true }.map { $0 + 1 } ?? 0)
            for k in shared.profiles.indices {
                let u = shared.profiles[k].uid ?? ""
                let on = syncsSwitches ? local.profiles.byKey("uid")[u]?.texts("policies").contains(p.uid ?? "") == true
                    : whole.profiles.first { $0.uid == u }?.policies.contains(id) == true
                if on { shared.profiles[k].policies.append(id) }
                if let ref = f["exits"]?.fields?.text(u) { shared.profiles[k].setExit(exitID(ref), policy: id) }
            }
            added = true
        }
        if added { shared.groupFolders() }
    }

    /// Where folders without policies stand is counted in policies.
    private mutating func placeFolders() {
        let there = local.folders.byKey("name")
        for i in shared.folders.indices {
            let n = shared.folders[i].name
            if whole.policies.contains(where: { policies.contains($0.id) && whole.folder($0.folder, isIn: n) }), !shared.policies.contains(where: { shared.folder($0.folder, isIn: n) }) {
                if case .int(let at)? = there[n]?["at"] { shared.folders[i].at = Int(at) }
            } else if let at = whole.folders.first(where: { $0.name == n })?.at, !folders.contains(n) {
                let ahead = Set(whole.policies.prefix(at).map(\.id)).subtracting(policies)
                shared.folders[i].at = shared.policies.lastIndex { ahead.contains($0.id) }.map { $0 + 1 } ?? 0
            }
        }
    }

    // MARK: After the round

    /// The round's settings with what is kept here.
    /// - Parameter names: folders, rule lists and MITM lists (in this order)
    ///   that got another name on another device: old to new.
    mutating func joined(_ round: ClientConfig, names: [[String: String]], newID: () -> String) throws -> ClientConfig {
        guard !syncsDNS || !movedIn.isEmpty || !items.isEmpty || !held.isEmpty || whole.policies.contains(where: { $0.rulesHere != nil }) else { return round }
        var c = round
        leaveThere(&c)
        settle(&c)

        // Exits: this device's versions in their places.
        let mine = whole.exits.filter { exits.contains($0.id) }
        c.exits = Self.merge(whole.exits, c.exits.filter { !exits.contains($0.id) }, mine, \.id)
        rename(&c.exits, \.id, exits, \.name)

        var kept = whole.policies.filter { policies.contains($0.id) }
        kept += deleted(in: c, newID)
        let keptIDs = Set(kept.map(\.id))

        // Folders and lists, by their names.
        func now(_ name: String, _ list: Int) -> String { names[list][name] ?? name }
        c.folders = Self.merge(whole.folders, c.folders.filter { !folders.contains($0.name) }, whole.folders.filter { folders.contains($0.name) }, \.name)
        for i in c.folders.indices where folders.contains(c.folders[i].name) {
            guard let p = c.folders[i].parent, !folders.contains(p) else { continue }
            let new = now(p, 0)
            c.folders[i].parent = c.folders.contains { $0.name == new } ? new : nil
        }
        for i in kept.indices {
            if let f = kept[i].folder, !folders.contains(f) {
                let new = now(f, 0), wasOn = whole.folderOn(kept[i])
                kept[i].folder = c.folders.contains { $0.name == new } ? new : nil
                // It was off with its folder.
                if kept[i].folder == nil, !wasOn { off.insert(kept[i].id) }
            }
            kept[i].renameLists(Dictionary(kept[i].lists.map { ($0, lists.contains($0) ? $0 : now($0, 1)) }, uniquingKeysWith: { a, _ in a }))
            kept[i].mitmLists = kept[i].mitmLists.map { mitmLists.contains($0) ? $0 : now($0, 2) }
        }
        c.ruleLists = Self.merge(whole.ruleLists, c.ruleLists.filter { $0.from != nil || !lists.contains($0.name) }, whole.ruleLists.filter { $0.from == nil && lists.contains($0.name) }, \.name)
        c.mitmLists = Self.merge(whole.mitmLists, c.mitmLists.filter { !mitmLists.contains($0.name) }, whole.mitmLists.filter { mitmLists.contains($0.name) }, \.name)
        c.extensions = Self.merge(whole.extensions, c.extensions.filter { $0.from != nil || !scripts.contains($0.name.extensionKey) },
                                  whole.extensions.filter { $0.from == nil && scripts.contains($0.name.extensionKey) }, { $0.name.extensionKey })
        stay(kept, &c)
        guard c.extensions.count <= ExtensionCode.mostOfThem, c.extensions.reduce(0, { $0 + $1.code.utf8.count }) <= ExtensionCode.mostTogether else { throw SyncError.extensionsTooLarge }

        // Policies, each behind the one it follows.
        c.policies = c.policies.filter { !keptIDs.contains($0.id) }.map { p in
            guard let was = whole.policies.first(where: { $0.id == p.id }) else { return p }
            return p.adding(hereOf: was)
        }
        setApart(&c, newID)
        place(kept, &c)
        keepLists(&c) { now($0, 1) }

        joinProfiles(&c, keptIDs)
        if let d = whole.defaultProfile, profiles.contains(d) { c.defaultProfile = d }
        if let d = whole.profilePick, profiles.contains(d) { c.profilePick = d }
        if !syncsDNS { (c.blockDoT, c.blockDoH, c.dohCanary, c.dnsLists, c.sniffSNI) = (whole.blockDoT, whole.blockDoH, whole.dohCanary, whole.dnsLists, whole.sniffSNI) }
        placeFolders(&c, round)
        c.groupFolders()
        askAgain(&c, names[2])
        // An exit without a way was in no use, here or there, until a policy of
        // the other side came to use it. It blocks until the person chooses.
        let used = Set(c.policies.compactMap(\.exit) + c.profiles.flatMap { ($0.exits ?? [:]).values })
        for i in c.exits.indices where used.contains(c.exits[i].id) && c.exits[i].kind == .tunnels && c.exits[i].tunnels.isEmpty && (c.exits[i].missing ?? []).isEmpty {
            c.exits[i].missing = [Missing(kind: Missing.choice)]
        }
        return c
    }

    /// The round compared with what the others had, not with what this device
    /// used: MITM rules that come with their version, or with a list that a
    /// policy kept here uses, wait for a yes too.
    private func askAgain(_ c: inout ClientConfig, _ renamed: [String: String]) {
        let old = Dictionary(whole.policies.compactMap { p in p.uid.map { ($0, p) } }, uniquingKeysWith: { a, _ in a })
        let had = Dictionary(whole.mitmLists.map { (renamed[$0.name] ?? $0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let new = c.mitmLists.filter { had[$0.name]?.lines != $0.lines }, lists = Set(new.map(\.name))
        let accepts = whole.intercepts.acceptsIncoming
        let undecided = Set(new.filter { l in had[l.name].map(l.isUndecided) ?? false }.map(\.name))
        let sites = Set(c.ruleLists.map(\.name).filter { c.rules(inList: $0) != whole.rules(inList: $0) })
        for i in c.policies.indices where c.policies[i].from == nil && c.policies[i].mitmHeld != true {
            let p = c.policies[i]
            guard let u = p.uid, movedIn.contains(.policy(u)) || old[u].map({ c.opensMoreHere(p, after: $0, in: whole) }) == true || p.mitmLists.contains(where: lists.contains) || p.lists.contains(where: sites.contains) else { continue }
            guard !accepts || old[u]?.mitmHeld == true || !undecided.isDisjoint(with: p.mitmLists), c.needsYes(p, after: old[u], in: whole) else { continue }
            c.policies[i].mitmHeld = true
            c.policies[i] = c.goingOn(c.policies[i], from: old[u], in: whole)
        }
    }

    /// What the others put in a folder that is only here: the folder here is
    /// another one.
    private mutating func leaveThere(_ c: inout ClientConfig) {
        guard !folders.isEmpty else { return }
        let had = Set(whole.folders.map(\.name)), mine = Set(whole.policies.compactMap(\.uid))
        func away(_ name: String?) -> Bool { c.folderChain(name).contains { folders.contains($0.name) } }
        let gone = c.policies.filter { p in p.from == nil && p.uid.map { !mine.contains($0) } ?? false && away(p.folder) }
        let below = c.folders.filter { $0.from == nil && !had.contains($0.name) && away($0.name) }.map(\.name)
        guard !gone.isEmpty || !below.isEmpty else { return }
        items.formUnion(gone.compactMap { $0.uid.map(SyncedItem.policy) } + below.map(SyncedItem.folder))
        let ids = Set(gone.map(\.id))
        c.policies.removeAll { ids.contains($0.id) }
        // One that this device has stays in the nearest folder that it has.
        for i in c.policies.indices where c.policies[i].folder.map(below.contains) == true {
            c.policies[i].folder = c.folderChain(c.policies[i].folder).first { !below.contains($0.name) }?.name
        }
        c.folders.removeAll { below.contains($0.name) }
        for i in c.profiles.indices {
            c.profiles[i].policies.removeAll(where: ids.contains)
            for id in ids { c.profiles[i].setExit(nil, policy: id) }
        }
    }

    /// Kept policies that are off now.
    private var off = Set<Int>()

    /// A thing that is kept here and that the round met for the first time has
    /// its number here.
    private func settle(_ c: inout ClientConfig) {
        for e in whole.exits where exits.contains(e.id) {
            guard let i = c.exits.firstIndex(where: { $0.uid == e.uid && $0.uid != nil }), c.exits[i].id != e.id else { continue }
            let old = c.exits[i].id
            c.exits[i].id = e.id
            for k in c.policies.indices where c.policies[k].exit == old { c.policies[k].exit = e.id }
            for k in c.profiles.indices { c.profiles[k].exits = c.profiles[k].exits?.mapValues { $0 == old ? e.id : $0 } }
        }
        for p in whole.policies where policies.contains(p.id) {
            guard let i = c.policies.firstIndex(where: { $0.uid == p.uid && $0.uid != nil }), c.policies[i].id != p.id else { continue }
            let old = c.policies[i].id
            c.policies[i].id = p.id
            for k in c.profiles.indices {
                c.profiles[k].policies = c.profiles[k].policies.map { $0 == old ? p.id : $0 }
                let exit = c.profiles[k].exits?[String(old)]
                c.profiles[k].setExit(nil, policy: old)
                c.profiles[k].setExit(exit, policy: p.id)
            }
        }
        for p in whole.profiles where profiles.contains(p.id) {
            guard let i = c.profiles.firstIndex(where: { $0.uid == p.uid && $0.uid != nil }), c.profiles[i].id != p.id else { continue }
            if c.defaultProfile == c.profiles[i].id { c.defaultProfile = p.id }
            c.profiles[i].id = p.id
        }
    }

    /// `round` with `mine` in it, in the order of `old` as far as that goes.
    private static func merge<T, K: Hashable>(_ old: [T], _ round: [T], _ mine: [T], _ key: (T) -> K) -> [T] {
        guard !mine.isEmpty else { return round }
        var out = round
        let own = Dictionary(mine.map { (key($0), $0) }, uniquingKeysWith: { a, _ in a })
        for (i, x) in old.enumerated() {
            guard let m = own[key(x)] else { continue }
            let ahead = Set(old[..<i].map(key))
            // Right behind the nearest one that is still there.
            var at: Int?
            for o in old[..<i].reversed() where at == nil { at = out.firstIndex { key($0) == key(o) } }
            out.insert(m, at: at.map { $0 + 1 } ?? out.firstIndex { !ahead.contains(key($0)) } ?? out.count)
        }
        return out
    }

    /// No two exits, or profiles, have one name: the one that is kept here gives
    /// way.
    private func rename<T, K: Hashable>(_ list: inout [T], _ key: (T) -> K, _ mine: Set<K>, _ name: WritableKeyPath<T, String>) {
        func plain(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces).lowercased() }
        var names = Set(list.filter { !mine.contains(key($0)) }.map { plain($0[keyPath: name]) })
        for i in list.indices where mine.contains(key(list[i])) {
            let old = list[i][keyPath: name]
            var n = 1
            while !names.insert(plain(list[i][keyPath: name])).inserted {
                n += 1
                list[i][keyPath: name] = "\(old) \(n)"
            }
        }
    }

    /// Policies that another device deleted, with their lines of this device.
    private mutating func deleted(in c: ClientConfig, _ newID: () -> String) -> [Policy] {
        let there = Set(c.policies.map(\.id))
        return whole.policies.compactMap { p in
            let h = p.here
            guard !h.isEmpty, !policies.contains(p.id), !there.contains(p.id) else { return nil }
            var q = p
            q.name = tr("\(p.name) (only here)")
            onlyHere(&q, h, of: p, newID)
            off.insert(q.id)
            notices.append(.rulesKept(name: p.name, copy: q.name))
            return q
        }
    }

    /// Makes `q` a policy of this device alone, with only the lines `h` that `p` had here.
    private mutating func onlyHere(_ q: inout Policy, _ h: RulesHere, of p: Policy, _ newID: () -> String) {
        (q.uid, q.onlyHere, q.rulesHere, q.enabled) = (newID(), true, nil, false)
        (q.domains, q.asns, q.cidrs, q.excludeApps, q.mitm) = (RuleLines.lines(h.domains), h.asns, h.cidrs, h.excludeApps, h.mitm)
        // Its sites were for these apps.
        q.apps = h.namesSites ? p.apps : h.apps
        (q.lists, q.mitmLists, q.content, q.mitmAuto, q.allTraffic, q.allTrafficRules) = ([], [], [], false, nil, nil)
        q.useMITM()
        items.insert(.policy(q.uid ?? ""))
    }

    /// Where another device changed a policy's rules to version 2, the lines of this
    /// device have no place among them: they go in a policy behind it, switched off.
    private mutating func setApart(_ c: inout ClientConfig, _ newID: () -> String) {
        var next = max(whole.nextPolicyID, c.nextPolicyID)
        for p in whole.policies where p.rulesHere != nil {
            let h = p.here
            guard let i = c.policies.firstIndex(where: { $0.id == p.id }), c.policies[i].isHiss, h != c.policies[i].fittingNew(hereOf: p) else { continue }
            var q = c.policies[i]
            (q.id, q.name) = (next, tr("\(p.name) (only here)"))
            next += 1
            onlyHere(&q, h, of: p, newID)
            notices.append(.rulesApart(name: p.name, copy: q.name))
            c.policies.insert(q, at: i + 1)
        }
    }

    /// A policy that is only here and in version 1 goes on with a rule list as it
    /// was, when another device changed that to version 2.
    private mutating func keepLists(_ c: inout ClientConfig, now: (String) -> String) {
        var kept: [String: String] = [:]
        for i in c.policies.indices where policies.contains(c.policies[i].id) && !Hiss.isHiss(c.policies[i].domains) {
            for (k, n) in c.policies[i].lists.enumerated() {
                if kept[n] == nil {
                    kept[n] = n
                    if let l = c.ruleLists.first(where: { $0.name == n }), Hiss.isHiss(l.domains),
                       var old = whole.ruleLists.first(where: { $0.from == nil && now($0.name) == n && !Hiss.isHiss($0.domains) }) {
                        let name = tr("\(n) (only here)")
                        (old.name, old.onlyHere) = (name, true)
                        var more = 2
                        while c.ruleLists.contains(where: { $0.name == old.name }) { (old.name, more) = ("\(name) \(more)", more + 1) }
                        c.ruleLists.append(old)
                        items.insert(.list(old.name))
                        notices.append(.listKept(name: n, copy: old.name))
                        kept[n] = old.name
                    }
                }
                c.policies[i].lists[k] = kept[n] ?? n
            }
        }
    }

    /// What a policy of this device uses stays here when another device deletes
    /// it: without it, the policy would take or do something else.
    private func stay(_ kept: [Policy], _ c: inout ClientConfig) {
        for l in Set(kept.flatMap(\.lists)).sorted() where !c.ruleLists.contains(where: { $0.name == l }) {
            guard var gone = whole.ruleLists.first(where: { $0.name == l }) else { continue }
            gone.onlyHere = true
            c.ruleLists.append(gone)
        }
        for l in Set(kept.flatMap(\.mitmLists)).sorted() where !c.mitmLists.contains(where: { $0.name == l }) {
            guard var gone = whole.mitmLists.first(where: { $0.name == l }) else { continue }
            gone.onlyHere = true
            c.mitmLists.append(gone)
        }
        for var x in whole.extensions where x.from == nil && !c.extensions.contains(where: { $0.name.extensionKey == x.name.extensionKey }) {
            let asks = ClientConfig.asks(extension: x.name)
            guard kept.contains(where: { asks($0.domains, $0.mitm) }) else { continue }
            x.onlyHere = true
            c.extensions.append(x)
        }
        let ids = Set(kept.map { String($0.id) }), there = Set(c.exits.map(\.id))
        let used = Set(kept.compactMap(\.exit) + whole.profiles.flatMap { ($0.exits ?? [:]).filter { ids.contains($0.key) }.values })
        let gone = whole.exits.filter { used.contains($0.id) && !there.contains($0.id) }
        c.exits += gone.map { e in
            var e = e
            e.onlyHere = true
            return e
        }
        rename(&c.exits, \.id, Set(gone.map(\.id)), \.name)
    }

    private func place(_ kept: [Policy], _ c: inout ClientConfig) {
        let mine = Dictionary(kept.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), order = whole.policies.map(\.id)
        func takesAll(_ p: Policy) -> Bool { p.allTraffic == true && p.apps.isEmpty }
        for (i, id) in order.enumerated() {
            guard var p = mine[id] else { continue }
            if off.contains(id) { p.enabled = false }
            var ahead: Int?
            for o in order[..<i].reversed() where ahead == nil { ahead = c.policies.firstIndex { $0.id == o } }
            var at = ahead.map { $0 + 1 } ?? 0
            // Not below one that takes everything, unless it was: it would do
            // nothing any more.
            let was = Set(whole.policies[..<i].filter(takesAll).map(\.id))
            if let a = c.policies[..<at].firstIndex(where: { takesAll($0) && !was.contains($0.id) }) {
                // Above all of that one's folder.
                let within = Set(c.folderChain(p.folder).map(\.name))
                let top = c.folderChain(c.policies[a].folder).last { !within.contains($0.name) }?.name
                at = top.flatMap { t in c.policies.firstIndex { c.folder($0.folder, isIn: t) } } ?? a
            }
            c.policies.insert(p, at: at)
        }
    }

    private func joinProfiles(_ c: inout ClientConfig, _ kept: Set<Int>) {
        let alive = Set(c.policies.map(\.id)), ways = Set(c.exits.map(\.id) + [Exit.directID, Exit.blockID])
        let usual = whole.profiles.first { $0.id == whole.defaultProfile }?.policies ?? whole.policies.filter(\.enabled).map(\.id)
        var out = c.profiles.filter { !profiles.contains($0.id) }
        for i in out.indices {
            let was = whole.profiles.first { $0.id == out[i].id }
            let mine = (was?.policies ?? usual).filter { kept.contains($0) && !off.contains($0) }
            let on = Set(out[i].policies).subtracting(kept).union(mine)
            let old = (was?.policies ?? []).filter(on.contains), has = Set(old)
            out[i].policies = old + (out[i].policies + mine).filter { on.contains($0) && !has.contains($0) }
            for id in kept { out[i].setExit(was?.exits?[String(id)], policy: id) }
        }
        // A router that this device's profile has stays with it.
        let away = Set(whole.profiles.filter { profiles.contains($0.id) }.flatMap(\.routers))
        for i in out.indices { out[i].routers.removeAll(where: away.contains) }
        let own = whole.profiles.filter { profiles.contains($0.id) }.map { p in
            var p = p
            p.policies.removeAll { !alive.contains($0) || off.contains($0) }
            for (id, exit) in p.exits ?? [:] {
                guard let n = Int(id) else { continue }
                if !alive.contains(n) { p.setExit(nil, policy: n) } else if !ways.contains(exit) { p.exits?[id] = Exit.blockID }
            }
            return p
        }
        c.profiles = Self.merge(whole.profiles, out, own, \.id)
        rename(&c.profiles, \.id, profiles, \.name)
    }

    private func placeFolders(_ c: inout ClientConfig, _ round: ClientConfig) {
        for i in c.folders.indices where !folders.contains(c.folders[i].name) {
            guard let at = round.folders.first(where: { $0.name == c.folders[i].name })?.at else { continue }
            guard at > 0 else { c.folders[i].at = 0; continue }
            let ahead = Set(round.policies.prefix(at).map(\.id)).subtracting(policies)
            // Where it was, when that is between the same two.
            if let old = whole.folders.first(where: { $0.name == c.folders[i].name })?.at,
               Set(c.policies.prefix(old).map(\.id)).subtracting(policies) == ahead {
                c.folders[i].at = old
            } else {
                c.folders[i].at = c.policies.lastIndex { ahead.contains($0.id) }.map { $0 + 1 } ?? 0
            }
        }
    }
}

extension SyncDoc {
    func has(_ item: SyncedItem) -> Bool {
        switch item {
        case .policy(let u): policies.contains { $0.text("uid") == u }
        case .profile(let u): profiles.contains { $0.text("uid") == u }
        case .exit(let u): exits.contains { $0.text("uid") == u }
        case .folder(let n): folders.contains { $0.text("name") == n }
        case .list(let n): lists.contains { $0.text("name") == n }
        case .mitmList(let n): mitmLists.contains { $0.text("name") == n }
        case .script(let n): extensions.contains { $0.text("name")?.extensionKey == n.extensionKey }
        }
    }
}

/// A policy that waits here (SyncHere.held), as it was in iCloud and here when
/// that began.
struct HeldPolicy: Codable, Equatable, Sendable {
    var doc: SyncFields
    var local: SyncFields
    /// Its MITM rules are written as since format 10 (SyncStars.swift).
    var stars: Bool? = true
}

extension SyncState {
    /// Policies that wait no more go on from there, so that what the others
    /// changed meanwhile meets what was changed here.
    mutating func release(but held: Set<String>, in config: ClientConfig, kept: Set<SyncedItem>) {
        for (u, was) in self.held ?? [:] where !held.contains(u) && !kept.contains(.policy(u)) && config.policies.contains(where: { $0.uid == u }) {
            guard let i = base?.policies.firstIndex(where: { $0.text("uid") == u }), let k = local.policies.firstIndex(where: { $0.text("uid") == u }) else { continue }
            base?.policies[i] = was.doc
            local.policies[k] = was.local
        }
    }

    /// Those that wait now.
    func holding(_ held: Set<String>) -> [String: HeldPolicy]? {
        guard !held.isEmpty else { return nil }
        let doc = base?.policies.byKey("uid") ?? [:], here = local.policies.byKey("uid")
        var out: [String: HeldPolicy] = [:]
        for u in held { out[u] = self.held?[u] ?? doc[u].flatMap { d in here[u].map { HeldPolicy(doc: d, local: $0) } } }
        return out
    }
}

extension SyncLocal {
    func has(_ item: SyncedItem) -> Bool { self[item] != nil }

    subscript(item: SyncedItem) -> SyncFields? {
        switch item {
        case .policy(let u): policies.first { $0.text("uid") == u }
        case .profile(let u): profiles.first { $0.text("uid") == u }
        case .exit(let u): exits.first { $0.text("uid") == u }
        case .folder(let n): folders.first { $0.text("name") == n }
        case .list(let n): lists.first { $0.text("name") == n }
        case .mitmList(let n): mitmLists.first { $0.text("name") == n }
        case .script(let n): extensions.first { $0.text("name")?.extensionKey == n.extensionKey }
        }
    }
}

/// Why a policy that is on all devices is not sent to the others as it is.
public enum SyncProblem: Hashable, Sendable {
    /// It uses something that only this device has.
    case uses(SyncedItem, name: String)
    case broader(Policy.Broader)
}

extension ClientConfig {
    /// Something in it is kept here.
    var keepsSomething: Bool {
        policies.contains { $0.onlyHere == true || $0.rulesHere != nil } || profiles.contains { $0.onlyHere == true } || exits.contains { $0.onlyHere == true }
            || folders.contains { $0.onlyHere == true } || ruleLists.contains { $0.onlyHere == true } || mitmLists.contains { $0.onlyHere == true }
            || extensions.contains { $0.onlyHere == true }
    }

    /// - Parameter there: whether the other devices have a version of it.
    func syncProblems(_ p: Policy, there: (SyncedItem) -> Bool) -> [SyncProblem] {
        guard keepsSomething, p.from == nil, !isOnlyHere(p) else { return [] }
        let q = p.withoutHere
        var out: [SyncProblem] = []
        for id in Set([q.exit].compactMap { $0 } + profiles.filter { $0.onlyHere != true }.compactMap { $0.exits?[String(p.id)] }).sorted() {
            if let e = exits.first(where: { $0.id == id && $0.onlyHere == true }), let u = e.uid, !there(.exit(u)) { out.append(.uses(.exit(u), name: e.name)) }
        }
        for l in q.lists where isOnlyHere(.list(l)) && !there(.list(l)) { out.append(.uses(.list(l), name: l)) }
        for l in q.mitmLists where isOnlyHere(.mitmList(l)) && !there(.mitmList(l)) { out.append(.uses(.mitmList(l), name: l)) }
        for x in extensions where x.onlyHere == true && x.from == nil && !there(.script(x.name.extensionKey)) {
            if ClientConfig.asks(extension: x.name)(q.domains, q.mitm) { out.append(.uses(.script(x.name.extensionKey), name: x.name)) }
        }
        if let b = p.broaderElsewhere(in: self) { out.append(.broader(b)) }
        return out
    }
}
