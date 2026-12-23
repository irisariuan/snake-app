import Foundation

/// Something the person should know after a round: two devices changed the
/// same thing while they did not hear of each other.
public enum SyncNotice: Codable, Equatable, Hashable, Sendable {
    /// Both versions are there: this device's, switched off, under `copy`.
    case policyTwice(name: String, copy: String)
    case listTwice(name: String, copy: String)
    /// The other device's settings are used.
    case folder(name: String)
    case defaults
    /// The other device's order is used.
    case order

    public var text: String {
        switch self {
        case .policyTwice(let name, let copy):
            tr("“\(name)” was changed on two devices at the same time. The version from iCloud is used, and the version of this device is kept as “\(copy)”, switched off.")
        case .listTwice(let name, let copy):
            tr("The rule list “\(name)” was changed on two devices at the same time. The version from iCloud is used, and the version of this device is kept as “\(copy)”.")
        case .folder(let name):
            tr("The settings of the folder “\(name)” were changed on two devices at the same time. The ones from iCloud are used.")
        case .defaults:
            tr("The settings that all policies share were changed on two devices at the same time. The ones from iCloud are used.")
        case .order:
            tr("The order of the policies was changed on two devices at the same time. The one from iCloud is used.")
        }
    }
}

/// Joins what this device changed and what the others changed since `base`.
struct SyncMerge {
    let base: SyncDoc
    let mine: SyncDoc
    let theirs: SyncDoc
    let newID: () -> String
    private(set) var notices: [SyncNotice] = []

    init(base: SyncDoc?, mine: SyncDoc, theirs: SyncDoc, newID: @escaping () -> String) {
        self.base = base ?? SyncDoc()
        self.mine = mine
        self.theirs = theirs
        self.newID = newID
    }

    /// Policies and profiles of this device that are the same as ones in
    /// iCloud, though each device made its own: their uids here and there.
    static func twins(base: SyncDoc?, mine: SyncDoc, theirs: SyncDoc) -> [String: String] {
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
        pair(mine.policies, theirs.policies, base?.policies ?? []) { $0.without(["uid"]) == $1.without(["uid"]) }
        pair(mine.profiles, theirs.profiles, base?.profiles ?? []) { nameKey($0) == nameKey($1) }
        return out
    }

    private static func nameKey(_ f: SyncFields) -> String {
        (f.text("name") ?? "").trimmingCharacters(in: .whitespaces).lowercased()
    }

    mutating func doc() -> SyncDoc {
        var d = SyncDoc()
        d.tunnels = mine.tunnels.merging(theirs.tunnels) { _, t in t }
        d.routers = mine.routers.merging(theirs.routers) { _, t in t }
        d.policies = policies()
        d.lists = lists()
        d.folders = folders()
        let g = item(base.global, mine.global, theirs.global)
        d.global = g.fields
        if g.clash { notices.append(.defaults) }
        d.profiles = profiles(d.policies)
        d.defaultProfile = mine.defaultProfile == base.defaultProfile ? theirs.defaultProfile
            : theirs.defaultProfile == base.defaultProfile ? mine.defaultProfile : theirs.defaultProfile ?? mine.defaultProfile
        if !d.profiles.contains(where: { $0.text("uid") == d.defaultProfile }) { d.defaultProfile = nil }
        revive(&d)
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
            if m[k] == t[k] || m[k] == b[k] {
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
            case (let one?, nil), (nil, let one?): return b[k] == one ? nil : one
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
        for (uid, copy) in copies {
            if let i = out.firstIndex(where: { $0.text("uid") == uid }) { out.insert(copy, at: i + 1) }
        }
        notices += found
        if SyncOrder.merged(base: base.policies.keys("uid"), mine: mine.policies.keys("uid"), theirs: theirs.policies.keys("uid")).clash {
            notices.append(.order)
        }
        return out
    }

    private mutating func lists() -> [SyncFields] {
        var copies: [SyncFields] = [], found: [SyncNotice] = []
        var names = Set(mine.lists.keys("name") + theirs.lists.keys("name"))
        let out = items(\.lists, "name") { used, mine in
            var copy = mine
            let name = used.text("name") ?? ""
            let other = Self.free(tr("\(name) (other version)"), in: &names)
            copy["name"] = .string(other)
            copies.append(copy)
            found.append(.listTwice(name: name, copy: other))
        }
        notices += found
        return out + copies
    }

    private mutating func folders() -> [SyncFields] {
        var found: [SyncNotice] = []
        var out = items(\.folders, "name") { used, _ in found.append(.folder(name: used.text("name") ?? "")) }
        notices += found
        // Two folders that each device put into the other one.
        for i in out.indices {
            var seen: Set<String> = [out[i].text("name") ?? ""], next = out[i].text("parent")
            while let n = next, let f = out.first(where: { $0.text("name") == n }) {
                if !seen.insert(n).inserted {
                    out[i]["parent"] = nil
                    break
                }
                next = f.text("parent")
            }
        }
        return out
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
        let order = SyncOrder.merged(base: base.profiles.keys("uid"), mine: mine.profiles.keys("uid"), theirs: theirs.profiles.keys("uid")).order
        var names = Set<String>(), linked = Set<String>()
        var out: [SyncFields] = order.compactMap { u in
            guard let mp = m[u], let tp = t[u] else {
                guard let one = m[u] ?? t[u], one != b[u] else { return nil }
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

    /// Folders and lists that a policy still names were deleted on one side
    /// while the other began to use them: they stay.
    private func revive(_ d: inout SyncDoc) {
        func add(_ name: String, _ list: WritableKeyPath<SyncDoc, [SyncFields]>, parent: Bool) {
            guard !name.isEmpty, !d[keyPath: list].keys("name").contains(name) else { return }
            let had = [theirs, mine, base].lazy.compactMap { $0[keyPath: list].byKey("name")[name] }.first
            var f = had ?? ["name": .string(name)]
            if parent, let p = f.text("parent"), !d.folders.keys("name").contains(p) { f["parent"] = nil }
            d[keyPath: list].append(f)
        }
        for p in d.policies {
            if let f = p.text("folder") { add(f, \.folders, parent: true) }
            for l in p.texts("lists") { add(l, \.lists, parent: false) }
        }
        let names = Set(d.folders.keys("name"))
        for i in d.folders.indices where d.folders[i].text("parent").map({ !names.contains($0) }) ?? false {
            d.folders[i]["parent"] = nil
        }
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
