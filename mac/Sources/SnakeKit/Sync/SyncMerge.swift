import Foundation

/// Something the person should know after a round: two devices changed the
/// same thing while they did not hear of each other.
public enum SyncNotice: Codable, Equatable, Hashable, Sendable {
    /// Both versions are there: this device's, switched off, under `copy`.
    case policyTwice(name: String, copy: String)
    case listTwice(name: String, copy: String)
    case extensionTwice(name: String, copy: String)
    /// The other device's settings are used.
    case folder(name: String)
    case exit(name: String)
    case defaults
    /// The other device's order is used.
    case order
    /// Another device deleted the one that this device uses.
    case defaultProfileDeleted(name: String)
    /// The other device's way to connect is used.
    case tunnel(name: String)
    /// The devices have different ones under this name.
    case tunnelApart(name: String)
    /// Another device took the tunnels out of iCloud.
    case tunnelsRemoved
    /// Another device deleted a policy that had rules of this device.
    case rulesKept(name: String, copy: String)
    /// Another device changed its rules to version 2.
    case rulesApart(name: String, copy: String)
    /// Another device changed a rule list to version 2, and a policy in version 1
    /// uses it.
    case listKept(name: String, copy: String)
    /// On elsewhere, but this device does not sync that.
    case arrivedOff(names: [String])

    public var text: String {
        switch self {
        case .policyTwice(let name, let copy):
            tr("“\(name)” was changed on two devices at the same time. The version from iCloud is used, and the version of this device is kept as “\(copy)”, switched off.")
        case .listTwice(let name, let copy):
            tr("The rule list “\(name)” was changed on two devices at the same time. The version from iCloud is used, and the version of this device is kept as “\(copy)”.")
        case .extensionTwice(let name, let copy):
            tr("The extension “\(name)” was changed on two devices at the same time. The version from iCloud is used, and the version of this device is kept as “\(copy)”.")
        case .folder(let name):
            tr("The settings of the folder “\(name)” were changed on two devices at the same time. The ones from iCloud are used.")
        case .exit(let name):
            tr("The exit “\(name)” was changed on two devices at the same time. The settings from iCloud are used.")
        case .defaults:
            tr("The settings that all policies share were changed on two devices at the same time. The ones from iCloud are used.")
        case .order:
            tr("The order of the policies was changed on two devices at the same time. The one from iCloud is used.")
        case .defaultProfileDeleted(let name):
            tr("The profile “\(name)” was deleted on another device. It was the default profile here, so this device has none now. Check which policies are on.")
        case .tunnel(let name):
            tr("The tunnel “\(name)” was changed on two devices at the same time. The version from iCloud is used.")
        case .tunnelApart(let name):
            tr("The tunnel “\(name)” is not the same on this device and in iCloud, so this device keeps its own and does not share it.")
        case .tunnelsRemoved:
            tr("Another device removed the tunnels from iCloud, so they are no longer synced. The tunnels on this device stay.")
        case .rulesKept(let name, let copy):
            tr("“\(name)” was deleted on another device. The rules that you added to it on this device are kept as “\(copy)”, switched off.")
        case .rulesApart(let name, let copy):
            tr("The rules of “\(name)” were changed to version 2 on another device. The rules that you added to it on this device are kept as “\(copy)”, switched off.")
        case .listKept(let name, let copy):
            tr("The rule list “\(name)” was changed to version 2. A policy in version 1 uses it and cannot read that, so it goes on with the list as it was, kept as “\(copy)”.")
        case .arrivedOff(let names):
            names.count == 1
                ? tr("“\(names[0])” is a new policy from another device. It is switched off here, because this device does not sync which policies are on.")
                : tr("These policies are new from other devices: \(names.prefix(10).joined(separator: ", ") + (names.count > 10 ? "…" : "")). They are switched off here, because this device does not sync which policies are on.")
        }
    }
}

/// Joins what this device changed and what the others changed since `base`.
struct SyncMerge {
    private(set) var base: SyncDoc
    private(set) var mine: SyncDoc
    private(set) var theirs: SyncDoc
    /// Policies (uids) that are on here, though the document may not say so.
    private let on: Set<String>
    /// Policies (uids) that are on here in each profile (its uid), where this
    /// device does not sync that.
    private let runs: [String: Set<String>]
    /// This device's default profile (its uid).
    private let home: String?
    let newID: () -> String
    private let byExits: Bool
    /// Exits that let traffic out as it is.
    private let direct: Set<String>
    /// The profiles in which a device wrote down a policy's exit.
    private var wrote: [String: Set<String>] = [:]
    private(set) var notices: [SyncNotice] = []
    /// The uids of policies that were made as another version, and of which.
    private(set) var copies: [String: String] = [:]

    init(base: SyncDoc?, mine: SyncDoc, theirs: SyncDoc, on: Set<String> = [], runs: [String: Set<String>] = [:], home: String? = nil, newID: @escaping () -> String) {
        self.base = base ?? SyncDoc()
        self.mine = mine
        self.theirs = theirs
        (self.on, self.runs, self.home) = (on, runs, mine.byExits ? home : mine.defaultProfile)
        self.newID = newID
        byExits = mine.byExits
        direct = mine.directExits.union(theirs.directExits)
        for list in [\SyncDoc.folders, \SyncDoc.lists, \SyncDoc.mitmLists] {
            let here = self.mine.renamed(list, since: self.base), there = self.theirs.renamed(list, since: self.base)
            for (old, new) in here where there[old] == nil && self.theirs.rename(list, old, new) { _ = self.base.rename(list, old, new) }
            for (old, new) in there where here[old] == nil && self.mine.rename(list, old, new) { _ = self.base.rename(list, old, new) }
        }
        spellAlike()
        placeExits()
    }

    /// Writes down which exit a policy has in each profile where it is on, also
    /// when that is its own one: another device that changes the policy's exit
    /// knows nothing of a profile where it was not on. settleExits takes out
    /// again what says nothing.
    private mutating func placeExits() {
        guard byExits else { return }
        func on(_ d: SyncDoc) -> [(uid: String, policies: Set<String>)] { d.profiles.compactMap { p in p.text("uid").map { ($0, Set(p.texts("policies"))) } } }
        func said(_ f: SyncFields) -> SyncFields { f["exits"]?.fields ?? [:] }
        func write(_ d: inout SyncDoc, _ more: (_ policy: String, _ f: SyncFields) -> SyncFields) {
            for i in d.policies.indices {
                guard let uid = d.policies[i].text("uid") else { continue }
                let all = said(d.policies[i]).merging(more(uid, d.policies[i])) { a, _ in a }
                d.policies[i]["exits"] = all.isEmpty ? nil : .object(all)
            }
        }
        func own(_ f: SyncFields, _ uid: String, _ profiles: [(uid: String, policies: Set<String>)]) -> SyncFields {
            guard let exit = f["exit"] else { return [:] }
            return Dictionary(profiles.filter { $0.policies.contains(uid) }.map { ($0.uid, exit) }, uniquingKeysWith: { a, _ in a })
        }
        for d in [mine, theirs] {
            for f in d.policies { wrote[f.text("uid") ?? "", default: []].formUnion(said(f).keys) }
        }
        let was = on(base), old = base.policies.byKey("uid")
        // Sent out directly by another device, which did not know that they are
        // on here in a profile. Any other new exit counts there too.
        let there = theirs.policies.byKey("uid")
        let opened = Set(mine.policies.filter { f in
            !direct.contains(f.text("exit") ?? "") && there[f.text("uid") ?? ""]?.text("exit").map(direct.contains) == true
        }.keys("uid"))
        for d in [\SyncMerge.mine, \SyncMerge.theirs] {
            let profiles = on(self[keyPath: d]).map { p in (uid: p.uid, policies: d == \SyncMerge.mine ? p.policies.union((runs[p.uid] ?? []).intersection(opened)) : p.policies) }
            let there = Set(profiles.map(\.uid))
            write(&self[keyPath: d]) { uid, f in
                own(f, uid, profiles).merging(old[uid].map { b in
                    // Switched off or deleted there is no word about its exit.
                    own(b, uid, was).filter { said(b)[$0.key] == nil }.merging(said(b).filter { !there.contains($0.key) }) { a, _ in a }
                } ?? [:]) { a, _ in a }
            }
        }
        write(&base) { uid, f in own(f, uid, was) }
    }

    /// The core takes "Work" and "work" for one extension, so all three write
    /// a name the same way: the way that is new, or else iCloud's.
    private mutating func spellAlike() {
        func names(_ d: SyncDoc) -> [String: String] {
            Dictionary(d.extensions.keys("name").map { ($0.extensionKey, $0) }, uniquingKeysWith: { a, _ in a })
        }
        let was = names(base), now = names(mine)
        let use = now.merging(names(theirs)) { m, t in was[t.extensionKey].map { $0.utf8.elementsEqual(t.utf8) } == true ? m : t }
        func spell(_ d: inout SyncDoc) {
            for i in d.extensions.indices {
                if let n = d.extensions[i].text("name"), let new = use[n.extensionKey] { d.extensions[i]["name"] = .string(new) }
            }
        }
        spell(&base)
        spell(&mine)
        spell(&theirs)
    }

    /// Policies and profiles of this device that are the same as ones in
    /// iCloud, though each device made its own: their uids here and there.
    /// - Parameters:
    ///   - switches: whether one that is on and one that is off differ.
    ///   - sameList: whether this device's policy (its uid) uses just these
    ///     tunnels of the document.
    static func twins(base: SyncDoc?, mine: SyncDoc, theirs: SyncDoc, switches: Bool = true, sameList: (_ policy: String, _ tunnels: [String]) -> Bool) -> [String: String] {
        var out: [String: String] = [:]
        func pair(_ m: [SyncFields], _ t: [SyncFields], _ b: [SyncFields], same: (SyncFields, SyncFields) -> Bool) {
            let known = Set(b.keys("uid"))
            var free = t.filter { f in f.text("uid").map { u in !known.contains(u) && !m.contains { $0.text("uid") == u } } ?? false }
            for f in m {
                guard let u = f.text("uid"), !known.contains(u), !t.contains(where: { $0.text("uid") == u }),
                      let i = free.firstIndex(where: { same(f, $0) }) else { continue }
                out[u] = free.remove(at: i).text("uid")
            }
        }
        func users(_ exit: SyncFields, _ d: SyncDoc) -> [String] {
            d.policies.filter { $0.exitsNamed.contains(exit.text("uid") ?? "") }.map(nameKey).sorted()
        }
        // Policies name profiles and exits, so these are paired first.
        pair(mine.profiles, theirs.profiles, base?.profiles ?? []) { nameKey($0) == nameKey($1) }
        pair(mine.exits, theirs.exits, base?.exits ?? []) { m, t in
            let shares = [m.tunnelsShared, t.tunnelsShared], usual = shares == [.saved, .saved]
            let but = Set(["uid", "name", OwnTunnels.field] + (usual ? [] : [OwnTunnels.apart, "tunnels"]))
            // One without a name in the document: the policies that have it tell.
            let alike = m["name"] != nil && t["name"] != nil ? nameKey(m) == nameKey(t) : users(m, mine) == users(t, theirs) && !users(m, mine).isEmpty
            guard alike, m.without(but) == t.without(but) else { return false }
            return usual || shares.contains(.own) || sameList(m.text("uid") ?? "", t.texts("tunnels"))
        }
        let known = out
        func named(_ f: SyncFields) -> SyncFields {
            var f = f
            f["exit"] = f.text("exit").map { .string(known[$0] ?? $0) }
            if let other = f["exits"]?.fields {
                f["exits"] = .object(Dictionary(other.map { (known[$0] ?? $0, $1.string.map { .string(known[$0] ?? $0) } ?? $1) }, uniquingKeysWith: { a, _ in a }))
            }
            return f
        }
        pair(mine.policies, theirs.policies, base?.policies ?? []) { m, t in
            let m = named(m)
            let shares = [m.tunnelsShared, t.tunnelsShared], usual = shares == [.saved, .saved]
            let but = Set(["uid", OwnTunnels.field] + (switches ? [] : ["enabled"]) + (usual ? [] : [OwnTunnels.apart, "tunnels"]))
            guard m.without(but) == t.without(but) else { return false }
            // Where each device chooses, the tunnels are no difference.
            return usual || shares.contains(.own) || sameList(m.text("uid") ?? "", t.texts("tunnels"))
        }
        return out
    }

    private static func nameKey(_ f: SyncFields) -> String {
        (f.text("name") ?? "").trimmingCharacters(in: .whitespaces).lowercased()
    }

    mutating func doc() -> SyncDoc {
        var d = SyncDoc()
        d.tunnels = mine.tunnels.merging(theirs.tunnels) { _, t in t }
        d.routers = mine.routers.merging(theirs.routers) { _, t in t }
        if byExits { d.format = SyncDoc.exitsFormat }
        d.policies = policies()
        d.exits = exits()
        d.lists = lists(\.lists)
        d.mitmLists = lists(\.mitmLists)
        d.extensions = extensions()
        d.folders = folders()
        let g = item(base.global, mine.global, theirs.global)
        d.global = g.fields
        var (mineDNS, theirDNS) = (mine.dns ?? [:], theirs.dns ?? [:])
        SyncFields.saferDNS(&mineDNS, &theirDNS, since: base.dns ?? [:])
        let dns = item(base.dns ?? [:], mineDNS, theirDNS)
        d.dns = dns.fields.isEmpty ? nil : dns.fields
        if g.clash || dns.clash { notices.append(.defaults) }
        d.profiles = profiles(d.policies)
        d.defaultProfile = mine.defaultProfile == base.defaultProfile ? theirs.defaultProfile
            : theirs.defaultProfile == base.defaultProfile ? mine.defaultProfile : theirs.defaultProfile ?? mine.defaultProfile
        if !d.profiles.contains(where: { $0.text("uid") == d.defaultProfile }) { d.defaultProfile = nil }
        for i in d.policies.indices {
            if let used = Hiss.usedLists(d.policies[i].texts("domains")) { d.policies[i].set("lists", used) }
        }
        revive(&d)
        settleVersions(&d)
        settleExits(&d)
        arrange(&d)
        d.tunnels = d.tunnels.filter { d.usedTunnels.contains($0.key) }
        d.routers = d.routers.filter { d.usedRouters.contains($0.key) }
        return d
    }

    // MARK: One item

    private struct Merged {
        var fields: SyncFields
        /// The same with this device's word where both changed something.
        var mine: SyncFields
        var clash = false
    }

    /// Where a clash of these is no loss: the other device's word is used.
    private static let light: Set<String> = ["at", "name", "folder", "parent"]

    private func item(_ base: SyncFields, _ mine: SyncFields, _ theirs: SyncFields) -> Merged {
        let b = SyncUnits(base), m = SyncUnits(mine), t = SyncUnits(theirs)
        var out = SyncUnits([:]), own = SyncUnits([:]), clash = false
        for k in Set(b.parts.keys).union(m.parts.keys).union(t.parts.keys) {
            if k == OwnTunnels.field {
                // Each device speaks for itself.
                let was = b[k]?.strings ?? [], now = m[k]?.strings ?? []
                var all = Set(t[k]?.strings ?? []).union(now.filter { !was.contains($0) }).subtracting(was.filter { !now.contains($0) })
                if theirs.tunnelsShared == base.tunnelsShared, mine.sharesMore(than: base) {
                    // The others say anew what they have besides.
                    all = Set(now)
                } else if all.isEmpty, let there = t[k]?.strings, !now.isEmpty, !there.isEmpty {
                    // Each took out its own and still counted on the other
                    // one's: nobody said that the traffic may go another way.
                    all = [OwnTunnels.someone]
                }
                out[k] = all.isEmpty ? nil : .array(all.sorted().map(SyncValue.string))
                own[k] = out[k]
            } else if m[k] == t[k] || m[k] == b[k] {
                out[k] = t[k]
                own[k] = t[k]
            } else if t[k] == b[k] {
                out[k] = m[k]
                own[k] = m[k]
            } else if k == "kill_switch" {
                // The safe one of the two.
                out[k] = .bool(true)
                own[k] = .bool(true)
            } else {
                out[k] = t[k]
                own[k] = m[k]
                clash = clash || !Self.light.contains(k)
            }
        }
        // Each change was right for the policy it was made in: a policy one
        // device sent out directly must not take what the other added to it.
        // Not by what only placeExits wrote down.
        let wrote = wrote[mine.text("uid") ?? ""] ?? []
        var about = Set(b.parts.keys).union(m.parts.keys).union(t.parts.keys).filter {
            SyncUnits.takes.contains($0) || SyncUnits.isPlace($0) && (!$0.hasPrefix("exits/") || wrote.contains(String($0.dropFirst("exits/".count))))
        }
        // Nor do the rules of one version fit what the other device added in the
        // other one, such as an address, a MITM rule or a rule list.
        let rules = SyncUnits.takes.union(SyncUnits.opens)
        if m.form != t.form,
           rules.contains(where: { m[$0] != b[$0] && m[$0] != t[$0] }), rules.contains(where: { t[$0] != b[$0] && m[$0] != t[$0] }) {
            for k in rules { (out[k], own[k]) = (t[k], m[k]) }
            clash = true
        }
        // The MITM tab goes with the version of the rules that is taken.
        if m.isHiss != t.isHiss { about.formUnion(SyncUnits.opens) }
        if about.contains(where: { m[$0] != b[$0] && m[$0] != t[$0] }), about.contains(where: { t[$0] != b[$0] && m[$0] != t[$0] }),
           out.goesDirect(direct) || out.usesTags {
            // An exit given to it here in a profile that says nothing of one
            // there stays, unless that is what lets the traffic out.
            for k in about where !(k.hasPrefix("exits/") && t[k] == nil && b[k] == nil && m[k]?.string.map(direct.contains) != true) { (out[k], own[k]) = (t[k], m[k]) }
            clash = true
        }
        return Merged(fields: out.fields, mine: own.fields, clash: clash)
    }

    /// The items of a list. One deleted on one side and changed on the other
    /// stays. `clash` gives this device's version of one both changed.
    private func items(_ list: KeyPath<SyncDoc, [SyncFields]>, _ key: String,
                       clash: (_ used: SyncFields, _ mine: SyncFields) -> Void) -> [SyncFields] {
        let b = base[keyPath: list].byKey(key), m = mine[keyPath: list].byKey(key), t = theirs[keyPath: list].byKey(key)
        let order = SyncOrder.merged(base: base[keyPath: list].keys(key), mine: mine[keyPath: list].keys(key), theirs: theirs[keyPath: list].keys(key)).order
        return order.compactMap { k in
            switch (m[k], t[k]) {
            case (let m?, let t?):
                let r = item(b[k] ?? [:], m, t)
                if r.clash { clash(r.fields, r.mine) }
                return r.fields
            case (let one?, nil), (nil, let one?): return b[k]?.without([OwnTunnels.field]) == one.without([OwnTunnels.field]) ? nil : one
            case (nil, nil): return nil
            }
        }
    }

    // MARK: The lists

    private mutating func policies() -> [SyncFields] {
        var copies: [String: SyncFields] = [:], found: [SyncNotice] = []
        var out = items(\.policies, "uid") { used, mine in
            var copy = mine
            let name = used.text("name") ?? ""
            let other = tr("\(name) (other version)")
            copy["name"] = .string(other)
            copy["uid"] = .string(newID())
            copy["enabled"] = .bool(false)
            copies[used.text("uid") ?? ""] = copy
            found.append(.policyTwice(name: name, copy: other))
        }
        self.copies = Dictionary(copies.map { ($1.text("uid") ?? "", $0) }, uniquingKeysWith: { a, _ in a })
        for (uid, copy) in copies {
            if let i = out.firstIndex(where: { $0.text("uid") == uid }) { out.insert(copy, at: i + 1) }
        }
        notices += found
        if SyncOrder.merged(base: base.policies.keys("uid"), mine: mine.policies.keys("uid"), theirs: theirs.policies.keys("uid")).clash {
            notices.append(.order)
        }
        return out
    }

    private mutating func lists(_ list: KeyPath<SyncDoc, [SyncFields]>) -> [SyncFields] {
        var copies: [SyncFields] = [], found: [SyncNotice] = []
        var names = Set(mine[keyPath: list].keys("name") + theirs[keyPath: list].keys("name"))
        let out = items(list, "name") { used, mine in
            var copy = mine
            let name = used.text("name") ?? ""
            let other = Self.free(tr("\(name) (other version)"), in: &names)
            copy["name"] = .string(other)
            // Only one of the two goes on following the address.
            if list == \.mitmLists { copy["source"] = nil }
            copies.append(copy)
            found.append(.listTwice(name: name, copy: other))
        }
        notices += found
        return out + copies
    }

    private mutating func extensions() -> [SyncFields] {
        var copies: [SyncFields] = [], found: [SyncNotice] = []
        var names = Set((mine.extensions + theirs.extensions).keys("name").map(\.extensionKey))
        let out = items(\.extensions, "name") { used, mine in
            var copy = mine
            // A name in rules has no spaces, and at most 64 bytes.
            let name = used.text("name") ?? ""
            var other = "", n = 1
            repeat {
                n += 1
                var stem = name
                while (stem + "-\(n)").utf8.count > 64 { stem.removeLast() }
                other = stem + "-\(n)"
            } while !names.insert(other.extensionKey).inserted
            copy["name"] = .string(other)
            copies.append(copy)
            found.append(.extensionTwice(name: name, copy: other))
        }
        notices += found
        return out + copies
    }

    private mutating func folders() -> [SyncFields] {
        var found: [SyncNotice] = []
        let out = items(\.folders, "name") { used, _ in found.append(.folder(name: used.text("name") ?? "")) }
        notices += found
        return out
    }

    private mutating func exits() -> [SyncFields] {
        var found: [SyncNotice] = []
        let out = items(\.exits, "uid") { used, _ in found.append(.exit(name: used.text("name") ?? tr("Exit"))) }
        notices += found
        return out
    }

    /// Every exit that a policy names is there, also one that was deleted while
    /// the other device began to use it, and no two have one name: the helper
    /// refuses that. A profile that is gone has none.
    private func settleExits(_ d: inout SyncDoc) {
        guard byExits else { return }
        let profiles = d.profiles.byKey("uid").mapValues { Set($0.texts("policies")) }
        for i in d.policies.indices {
            let own = d.policies[i]["exit"], uid = d.policies[i].text("uid") ?? "", policy = copies[uid] ?? uid
            // Where it is off, only what a device had written down (placeExits).
            func says(_ profile: String, _ ref: SyncValue) -> Bool {
                guard let on = profiles[profile], ref != own else { return false }
                return on.contains(policy) || runs[profile]?.contains(policy) == true || wrote[policy]?.contains(profile) == true
            }
            if let other = d.policies[i]["exits"]?.fields?.filter({ says($0.key, $0.value) }) {
                d.policies[i]["exits"] = other.isEmpty ? nil : .object(other)
            }
            for ref in d.policies[i].exitsNamed where ref != Exit.directID && ref != Exit.blockID && !d.exits.contains(where: { $0.text("uid") == ref }) {
                if let had = [theirs, mine, base].lazy.compactMap({ $0.exits.byKey("uid")[ref] }).first { d.exits.append(had) }
            }
        }
        var names = Set<String>()
        let there = Set(theirs.exits.keys("uid"))
        for i in d.exits.indices.filter({ d.exits[$0]["name"] != nil }).sorted(by: { (there.contains(d.exits[$0].text("uid") ?? "") ? 0 : 1, $0) < (there.contains(d.exits[$1].text("uid") ?? "") ? 0 : 1, $1) }) {
            d.exits[i]["name"] = .string(Self.free(d.exits[i].text("name") ?? "", in: &names, folding: true))
        }
    }

    private func profiles(_ policies: [SyncFields]) -> [SyncFields] {
        let all = policies.keys("uid"), alive = Set(all)
        // What is gone with a policy is no change of the profile.
        func here(_ d: SyncDoc) -> [String: SyncFields] {
            d.profiles.map { p in
                var p = p
                p.set("policies", p.texts("policies").filter(alive.contains))
                return p
            }.byKey("uid")
        }
        let b = here(base), m = here(mine), t = here(theirs)
        let mineHas = Set(mine.policies.keys("uid")), theirsHas = Set(theirs.policies.keys("uid"))
        let baseHas = Set(base.policies.keys("uid"))
        let order = SyncOrder.merged(base: base.profiles.keys("uid"), mine: mine.profiles.keys("uid"), theirs: theirs.profiles.keys("uid")).order
        var names = Set<String>(), linked = Set<String>()
        var out: [SyncFields] = order.compactMap { u in
            guard let mp = m[u], let tp = t[u] else {
                guard var one = m[u] ?? t[u], one != b[u] else { return nil }
                if b[u] == nil {
                    // A profile and a policy that never met: the policy goes
                    // on doing what it did where it was made, as far as this
                    // device knows: `theirs` has only the last default chosen.
                    let (has, other) = m[u] != nil ? (mineHas, theirs.running(in: theirs.defaultProfile)) : (theirsHas, mine.running(in: home))
                    let new = other.subtracting(has).subtracting(baseHas)
                    let on = Set(one.texts("policies")).union(new)
                    one.set("policies", all.filter(on.contains))
                }
                return one
            }
            let was = b[u] ?? [:]
            var p = item(was, mp, tp).fields
            let routers = Set(was.texts("routers")).subtracting(mp.texts("routers"))
            p["routers"] = SyncOrder.set(tp.texts("routers"), adding: mp.texts("routers").filter { !was.texts("routers").contains($0) }, removing: routers)
            // Switched off means taken out by a device that has the policy:
            // one that deleted it said nothing about its switch.
            let old = Set(was.texts("policies")), on = Set(mp.texts("policies")), there = Set(tp.texts("policies"))
            p.set("policies", all.filter { x in
                let offHere = mineHas.contains(x) && !on.contains(x), offThere = theirsHas.contains(x) && !there.contains(x)
                return old.contains(x) ? !offHere && !offThere : on.contains(x) || there.contains(x)
            })
            return p
        }
        // A router belongs to one profile, and a name to one: theirs first.
        for i in out.indices.sorted(by: { (t[out[$0].text("uid") ?? ""] != nil ? 0 : 1, $0) < (t[out[$1].text("uid") ?? ""] != nil ? 0 : 1, $1) }) {
            let there = Set(t[out[i].text("uid") ?? ""]?.texts("routers") ?? [])
            out[i].set("routers", out[i].texts("routers").filter { r in
                let others = !there.contains(r) && out.indices.contains { $0 != i && (t[out[$0].text("uid") ?? ""]?.texts("routers").contains(r) ?? false) && out[$0].texts("routers").contains(r) }
                return !others && linked.insert(r).inserted
            })
            out[i]["name"] = .string(Self.free(out[i].text("name") ?? "", in: &names, folding: true))
        }
        return out
    }

    /// A policy in version 1 cannot read a list that another device changed to
    /// version 2, so it goes on with the list as it was.
    private mutating func settleVersions(_ d: inout SyncDoc) {
        var kept: [String: String] = [:], taken = Set(d.lists.keys("name"))
        for i in d.policies.indices where !Hiss.isHiss(d.policies[i].texts("domains")) {
            let used = d.policies[i].texts("lists").map { name in
                if let known = kept[name] { return known }
                let now = oldList(&d, name, &taken)
                kept[name] = now
                return now
            }
            d.policies[i].set("lists", used)
        }
    }

    /// The name of the list `name` in version 1, which is added where there is
    /// none. The same name: it is in version 1, or never was.
    private mutating func oldList(_ d: inout SyncDoc, _ name: String, _ taken: inout Set<String>) -> String {
        guard let now = d.lists.first(where: { $0.text("name") == name }), Hiss.isHiss(now.texts("domains")),
              var old = [theirs, mine, base].lazy.compactMap({ $0.lists.first { $0.text("name") == name } }).first(where: { !Hiss.isHiss($0.texts("domains")) }) else { return name }
        if let same = d.lists.first(where: { $0.without(["name"]) == old.without(["name"]) })?.text("name") { return same }
        let free = Self.free(tr("\(name) (version 1)"), in: &taken)
        old["name"] = .string(free)
        d.lists.append(old)
        notices.append(.listKept(name: name, copy: free))
        return free
    }

    /// Folders and lists that a policy (or a folder) still names were deleted
    /// on one side while the other began to use them: they stay.
    private func revive(_ d: inout SyncDoc) {
        func add(_ name: String?, _ list: WritableKeyPath<SyncDoc, [SyncFields]>) {
            guard let name, !name.isEmpty, !d[keyPath: list].keys("name").contains(name) else { return }
            let had = [theirs, mine, base].lazy.compactMap { $0[keyPath: list].byKey("name")[name] }.first ?? ["name": .string(name)]
            d[keyPath: list].append(had)
            add(had.text("parent"), \.folders)
        }
        for f in d.folders { add(f.text("parent"), \.folders) }
        for p in d.policies {
            add(p.text("folder"), \.folders)
            for l in p.texts("lists") { add(l, \.lists) }
            for l in p.texts("mitm_lists") { add(l, \.mitmLists) }
        }
        // An extension can be deleted while rules name it, so it comes back
        // only when no rule did where it was deleted.
        for old in base.extensions {
            guard let name = old.text("name"), !d.extensions.keys("name").contains(name) else { continue }
            let rules = ClientConfig.asks(extension: name)
            func asks(_ d: SyncDoc) -> Bool { d.policies.contains { rules($0.texts("domains"), $0.texts("mitm")) } }
            let without = [mine, theirs].filter { !$0.extensions.keys("name").contains(name) }
            if asks(d), !without.contains(where: asks) { d.extensions.append(old) }
        }
        // Two folders that each device put into the other one.
        for i in d.folders.indices {
            var seen: Set<String> = [d.folders[i].text("name") ?? ""], next = d.folders[i].text("parent")
            while let n = next, let f = d.folders.first(where: { $0.text("name") == n }) {
                if !seen.insert(n).inserted {
                    d.folders[i]["parent"] = nil
                    break
                }
                next = f.text("parent")
            }
        }
    }

    /// Puts no policy below one that takes everything, unless a device had it
    /// there: it would do nothing any more. Folders keep their policies
    /// together, so it goes above the whole folder of that one.
    private mutating func arrange(_ d: inout SyncDoc) {
        let folders = d.folders.byKey("name"), uids = d.policies.keys("uid")
        /// The folders it is in, outermost first, then itself.
        func path(_ p: SyncFields) -> [String] {
            var out: [String] = [], next = p.text("folder")
            while let n = next, let f = folders[n], !out.contains("f" + n) {
                out.insert("f" + n, at: 0)
                next = f.text("parent")
            }
            return out + ["p" + (p.text("uid") ?? "")]
        }
        let paths = Dictionary(d.policies.map { ($0.text("uid") ?? "", path($0)) }, uniquingKeysWith: { a, _ in a })
        let places = [mine, theirs].map { d in Dictionary(d.policies.keys("uid").enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a }) }
        func grouped(_ order: [String]) -> [String] {
            var c = ClientConfig()
            c.folders = d.folders.map { f in
                var g = Folder(name: f.text("name") ?? "")
                g.parent = f.text("parent")
                return g
            }
            let policies = d.policies.byKey("uid"), number = Dictionary(uniqueKeysWithValues: uids.enumerated().map { ($1, $0) })
            c.policies = order.map { u in
                var p = Policy(id: number[u] ?? 0, name: "")
                p.folder = policies[u]?.text("folder")
                return p
            }
            c.groupFolders()
            return c.policies.map { uids[$0.id] }
        }
        let known = Set(mine.policies.keys("uid") + theirs.policies.keys("uid"))
        // Not a copy that is made now: it is off.
        let all = Set(d.policies.filter(\.takesAll).keys("uid")).intersection(known)
        let took = [mine, theirs].map { Set($0.policies.filter(\.takesAll).keys("uid")) }
        let fields = d.policies.byKey("uid")
        /// A device had it below one that took everything there.
        func wasBelow(_ e: String, _ a: String) -> Bool {
            zip(places, took).contains { p, t in
                if t.contains(a), let x = p[a], let y = p[e] { y > x } else { false }
            }
        }
        /// On somewhere: one that is off everywhere hid nothing.
        let on = [mine, theirs].reduce(into: self.on) { s, d in
            s.formUnion(d.running(in: d.defaultProfile))
            for p in d.profiles { s.formUnion(p.texts("policies")) }
        }
        var order = grouped(uids)
        for a in all.sorted(by: { order.firstIndex(of: $0) ?? 0 < order.firstIndex(of: $1) ?? 0 }) {
            guard let i = order.firstIndex(of: a), let high = paths[a] else { continue }
            let below = Set(order[(i + 1)...])
            let sunk = order[(i + 1)...].filter { known.contains($0) && !all.contains($0) && !wasBelow($0, a) }
            for e in sunk {
                let low = paths[e] ?? []
                let shared = zip(high, low).prefix { $0 == $1 }.count
                let top = Array(high.prefix(shared + 1))
                var lifted = order.filter { $0 != e }
                lifted.insert(e, at: lifted.firstIndex { paths[$0]?.starts(with: top) ?? false } ?? 0)
                lifted = grouped(lifted)
                // Not over another one for all that it was below.
                let passed = Set(lifted.drop { $0 != e }).intersection(all).subtracting(order.drop { $0 != e })
                if passed.contains(where: { on.contains($0) && wasBelow(e, $0) }) { continue }
                // Its folder comes along, with policies that a device had
                // below on purpose. Worth it only when they all went direct.
                let along = lifted.prefix { $0 != a }.contains { below.contains($0) && !sunk.contains($0) }
                if along {
                    guard SyncUnits(fields[a] ?? [:]).goesDirect(direct) else { continue }
                    if !notices.contains(.order) { notices.append(.order) }
                }
                order = lifted
            }
        }
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        d.policies.sort { rank[$0.text("uid") ?? ""] ?? 0 < rank[$1.text("uid") ?? ""] ?? 0 }
    }

    /// The name, or it with the first free number.
    private static func free(_ name: String, in taken: inout Set<String>, folding: Bool = false) -> String {
        func key(_ s: String) -> String { folding ? s.trimmingCharacters(in: .whitespaces).lowercased() : s }
        var out = name, n = 2
        while !taken.insert(key(out)).inserted {
            out = "\(name) \(n)"
            n += 1
        }
        return out
    }
}

extension SyncDoc {
    /// The policies that are on where no router has its own profile.
    func running(in home: String?) -> Set<String> {
        if let home, let p = profiles.first(where: { $0.text("uid") == home }) { return Set(p.texts("policies")) }
        return Set(policies.filter { $0["enabled"] == .bool(true) }.keys("uid"))
    }

    /// The policies' field with the names of `list`.
    private func field(_ list: WritableKeyPath<SyncDoc, [SyncFields]>) -> String { list == \.mitmLists ? "mitm_lists" : "lists" }

    /// The names in `list` (folders or rule lists) that policies use.
    private func uses(_ list: WritableKeyPath<SyncDoc, [SyncFields]>) -> [String: [String]] {
        Dictionary(policies.compactMap { p in
            p.text("uid").map { ($0, list == \.folders ? [p.text("folder")].compactMap { $0 } : p.texts(field(list))) }
        }, uniquingKeysWith: { a, _ in a })
    }

    /// Folders or rule lists with another name since `base`: the name is
    /// gone, and what used it uses a new one, or nothing did and the new one
    /// holds the same.
    func renamed(_ list: WritableKeyPath<SyncDoc, [SyncFields]>, since base: SyncDoc) -> [String: String] {
        let was = base[keyPath: list].byKey("name"), now = self[keyPath: list].byKey("name")
        let gone = was.keys.filter { now[$0] == nil }.sorted()
        var new = now.keys.filter { was[$0] == nil }.sorted()
        guard !gone.isEmpty, !new.isEmpty else { return [:] }
        let before = base.uses(list), after = uses(list)
        var out: [String: String] = [:]
        for g in gone {
            let users = before.compactMap { uid, names in names.contains(g) ? after[uid] : nil }
            let i = new.firstIndex { n in
                users.isEmpty ? was[g]?.without(["name", "at"]) == now[n]?.without(["name", "at"]) : users.allSatisfy { $0.contains(n) }
            }
            if let i { out[g] = new.remove(at: i) }
        }
        return out
    }

    /// Gives one another name, with all that names it. false: it is not
    /// there, or the name is taken.
    mutating func rename(_ list: WritableKeyPath<SyncDoc, [SyncFields]>, _ old: String, _ new: String) -> Bool {
        let names = self[keyPath: list].keys("name")
        guard !names.contains(new), let i = names.firstIndex(of: old) else { return false }
        self[keyPath: list][i]["name"] = .string(new)
        for i in policies.indices {
            if list == \.folders {
                if policies[i].text("folder") == old { policies[i]["folder"] = .string(new) }
            } else {
                let f = field(list)
                policies[i].set(f, policies[i].texts(f).map { $0 == old ? new : $0 })
                if list == \.lists {
                    let rules = policies[i].texts("domains"), named = Hiss.renamingLists(rules, [old: new])
                    if named != rules { policies[i].set("domains", named) }
                }
            }
        }
        if list == \.folders {
            for i in folders.indices where folders[i].text("parent") == old { folders[i]["parent"] = .string(new) }
        }
        return true
    }
}
