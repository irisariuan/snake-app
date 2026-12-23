import Foundation

/// This device's settings in the words of the document.
struct SyncExport {
    let config: ClientConfig
    let state: SyncState
    /// Tunnels iCloud knows by now.
    let known: [String: SyncDoc.TunnelName]
    private(set) var links: [String: String]
    private var tunnels: [String: SyncDoc.TunnelName]
    private let now: SyncLocal
    private let brought: FromRouters
    private let newID: () -> String

    /// Routers that were saved here at the last round and were forgotten since.
    private var forgotten: Set<String> { state.local.routers.subtracting(now.routers) }

    init(_ config: ClientConfig, state: SyncState, links: [String: String], known: [String: SyncDoc.TunnelName],
         newID: @escaping () -> String) {
        self.config = config
        self.state = state
        self.links = links
        self.known = known
        self.newID = newID
        tunnels = known.merging(state.base?.tunnels ?? [:]) { a, _ in a }
        brought = FromRouters(config)
        now = SyncLocal(config, but: brought)
    }

    /// What this device wants the document to be: the last one, with what
    /// was changed here since.
    mutating func doc() -> SyncDoc {
        let base = state.base ?? SyncDoc()
        var d = SyncDoc()
        let before = state.base == nil ? SyncLocal() : state.local
        d.policies = items(now.policies, before.policies, base.policies, key: "uid")
        d.policies = ordered(d.policies, now: now.policies, before: before.policies, base: base.policies, key: "uid")
        d.profiles = items(now.profiles, before.profiles, base.profiles, key: "uid")
        d.profiles = ordered(d.profiles, now: now.profiles, before: before.profiles, base: base.profiles, key: "uid")
        d.folders = items(now.folders, before.folders, base.folders, key: "name", hidden: brought.folders)
        d.lists = items(now.lists, before.lists, base.lists, key: "name", hidden: brought.lists)
        d.global = item(now.global, before.global, base.global)
        d.defaultProfile = now.defaultProfile == before.defaultProfile || isRoutersDefault ? base.defaultProfile : now.defaultProfile
        var names = base.routers
        for r in config.routers where names[r.key] == nil { names[r.key] = r.name ?? "" }
        d.tunnels = tunnels.filter { d.usedTunnels.contains($0.key) }
        d.routers = names.filter { d.usedRouters.contains($0.key) }
        return d
    }

    private var isRoutersDefault: Bool {
        config.defaultProfile.map(brought.profiles.contains) ?? false
    }

    /// Items here now, and those of the document that this device has
    /// from a router under the same name (`hidden`).
    private mutating func items(_ now: [SyncFields], _ before: [SyncFields], _ base: [SyncFields], key: String,
                                hidden: Set<String> = []) -> [SyncFields] {
        let was = before.byKey(key), doc = base.byKey(key), here = now.byKey(key)
        var out: [SyncFields] = []
        for b in base {
            guard let k = b.text(key) else { continue }
            if let n = here[k] {
                out.append(item(n, was[k] ?? [:], b))
            } else if hidden.contains(k) || was[k] == nil {
                // Never here (this app could not read it), so not deleted here.
                out.append(b)
            }
        }
        for n in now {
            if let k = n.text(key), doc[k] == nil { out.append(item(n, [:], [:])) }
        }
        return out
    }

    /// The document's order, unless it was changed here.
    private func ordered(_ list: [SyncFields], now: [SyncFields], before: [SyncFields], base: [SyncFields], key: String) -> [SyncFields] {
        let order = SyncOrder.merged(base: before.keys(key), mine: now.keys(key), theirs: base.keys(key)).order
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return list.sorted { rank[$0.text(key) ?? ""] ?? .max < rank[$1.text(key) ?? ""] ?? .max }
    }

    /// Part by part: what is as it was stays as the document has it.
    private mutating func item(_ now: SyncFields, _ was: SyncFields, _ base: SyncFields) -> SyncFields {
        let n = SyncUnits(now), w = SyncUnits(was), b = SyncUnits(base)
        var out = b
        let keepsPlaces = !base.isEmpty && !forgotten.isDisjoint(with: base.routersNamed)
        for k in Set(n.parts.keys).union(w.parts.keys) where !["tunnels", "missing"].contains(k) {
            if n[k] == w[k] || keepsPlaces && SyncUnits.isPlace(k) { continue }
            switch k {
            case "routers":
                let gone = Set(was.texts(k)).subtracting(now.texts(k)).subtracting(forgotten)
                out[k] = SyncOrder.set(base.texts(k), adding: now.texts(k), removing: gone)
            case "policies":
                out[k] = SyncOrder.set(base.texts(k), adding: now.texts(k), removing: Set(was.texts(k)).subtracting(now.texts(k)))
            default:
                out[k] = n[k]
            }
        }
        out["tunnels"] = refs(now, was, base)
        return out.fields
    }

    /// The tunnels of a policy, folder or the global settings.
    private mutating func refs(_ now: SyncFields, _ was: SyncFields, _ base: SyncFields) -> SyncValue? {
        let mine = Set(config.tunnels.map(\.id)), old = base.texts("tunnels")
        let here = now.texts("tunnels").filter(mine.contains)
        let lacks = now.missingTunnels
        if here == was.texts("tunnels").filter(mine.contains), lacks == was.missingTunnels { return base["tunnels"] }
        var out: [String] = []
        for id in here {
            // Several of the document's tunnels can be the same one here.
            let r = old.filter { links[$0] == id && !out.contains($0) }
            out += r.isEmpty ? [ref(id)] : r
        }
        // A tunnel deleted here, or never here, is still the policy's on the
        // other devices: it keeps its place.
        let kept = old.filter { r in
            !out.contains(r) && (lacks.contains(r) || links[r].map { was.texts("tunnels").contains($0) && !mine.contains($0) } ?? false)
        }
        for r in kept {
            let ahead = old.prefix { $0 != r }.last { out.contains($0) }
            out.insert(r, at: ahead.flatMap { out.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        }
        for r in lacks where !out.contains(r) && tunnels[r] != nil { out.append(r) }
        return out.isEmpty ? nil : .array(out.map(SyncValue.string))
    }

    /// The document's id of a tunnel of this device, made when it has none.
    private mutating func ref(_ id: String) -> String {
        let mine = links.filter { $0.value == id }.keys.sorted()
        let r = mine.first { known[$0] != nil } ?? mine.first ?? newID()
        links[r] = id
        if tunnels[r] == nil, let t = config.tunnels.first(where: { $0.id == id }) {
            tunnels[r] = .init(name: t.name, type: t.type)
        }
        return r
    }
}

extension [SyncFields] {
    func keys(_ key: String) -> [String] { compactMap { $0.text(key) } }

    /// Without what has no key or one that was there before.
    func unique(_ key: String) -> [SyncFields] {
        var seen = Set<String>()
        return filter { $0.text(key).map { !$0.isEmpty && seen.insert($0).inserted } ?? false }
    }

    func byKey(_ key: String) -> [String: SyncFields] {
        Dictionary(compactMap { f in f.text(key).map { ($0, f) } }, uniquingKeysWith: { a, _ in a })
    }
}

enum SyncOrder {
    /// A list that is a set: the old one with changes, in the old order.
    static func set(_ old: [String], adding: [String], removing: Set<String>) -> SyncValue? {
        var out = old.filter { !removing.contains($0) }
        for a in adding where !out.contains(a) { out.append(a) }
        return out.isEmpty ? nil : .array(out.map(SyncValue.string))
    }

    /// One order out of two that came from `base`. Whoever moved something
    /// wins; when both did, theirs does (`clash`). What only one has stays
    /// behind what it follows there.
    static func merged(base: [String], mine: [String], theirs: [String]) -> (order: [String], clash: Bool) {
        let m = Set(mine), t = Set(theirs), b = Set(base)
        let both = m.intersection(t).intersection(b)
        let was = base.filter(both.contains)
        let movedHere = mine.filter(both.contains) != was, movedThere = theirs.filter(both.contains) != was
        let mineLeads = movedHere && !movedThere
        var out = mineLeads ? mine : theirs
        let other = mineLeads ? theirs : mine
        var has = Set(out)
        for (i, k) in other.enumerated() where has.insert(k).inserted {
            if let ahead = i > 0 ? out.firstIndex(of: other[i - 1]) : nil {
                out.insert(k, at: ahead + 1)
            } else {
                // Two lists that never met: theirs, then mine.
                out.insert(k, at: base.isEmpty ? out.count : 0)
            }
        }
        let clash = movedHere && movedThere && mine.filter(both.contains) != theirs.filter(both.contains)
        return (out, clash)
    }
}
