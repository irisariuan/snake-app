import Foundation

/// This device's settings in the words of the document.
struct SyncExport {
    let config: ClientConfig
    let state: SyncState
    /// What iCloud holds, and how that looks in this device's settings.
    let theirs: SyncDoc
    let there: SyncLocal
    private var known: [String: SyncDoc.TunnelName] { theirs.tunnels }
    private(set) var links: [String: String]
    private var tunnels: [String: SyncDoc.TunnelName]
    private let now: SyncLocal
    private let brought: FromRouters
    private let newID: () -> String
    /// Routers that were saved here at the last round and were forgotten since.
    private let forgotten: Set<String>
    private let byExits: Bool
    /// Policies or exits (uids) for which the person chose since what is shared.
    private let shares: [String: PolicyTunnels]
    private(set) var own: OwnTunnels
    /// Names of tunnels in the document before the round.
    private let wereNamed: Set<String>
    private let mine: Set<String>

    init(_ config: ClientConfig, state: SyncState, links: [String: String], theirs: SyncDoc, there: SyncLocal,
         own: OwnTunnels, wereNamed: Set<String>, shares: [String: PolicyTunnels], byExits: Bool, newID: @escaping () -> String) {
        self.byExits = byExits
        self.config = config
        self.state = state
        self.links = links
        self.theirs = theirs
        self.there = there
        self.newID = newID
        self.own = own
        self.wereNamed = wereNamed
        self.shares = shares
        mine = Set(config.tunnels.map(\.id))
        tunnels = theirs.tunnels.merging(state.base?.tunnels ?? [:]) { a, _ in a }
        brought = FromRouters(config)
        now = SyncLocal(config, but: brought, byExits: byExits)
        forgotten = state.local.routers.subtracting(now.routers)
    }

    /// What this device wants the document to be: the last one, with what
    /// was changed here since.
    mutating func doc() -> SyncDoc {
        var base = state.base ?? SyncDoc()
        var d = SyncDoc()
        if byExits { d.format = SyncDoc.exitsFormat }
        var before = state.base == nil ? SyncLocal() : state.local.forgetting(forgotten)
        if state.base != nil, config.useExits == true, !byExits { before.policies = wereByExits() }
        renameFolders(&before, &base)
        d.policies = items(now.policies, before.policies, base.policies, theirs.policies, there.policies, key: "uid")
        d.policies = ordered(d.policies, now: now.policies, before: before.policies, base: base.policies, key: "uid")
        // One that led to a router forgotten here is no word about it.
        let led = Set(state.local.exits.keys("uid")).subtracting(before.exits.keys("uid"))
        d.exits = items(now.exits, before.exits, base.exits, theirs.exits, there.exits, key: "uid", hidden: led, exits: true)
        if byExits { share(&d.exits, base.exits, now.exits) } else { share(&d.policies, base.policies, now.policies) }
        d.profiles = items(now.profiles, before.profiles, base.profiles, theirs.profiles, there.profiles, key: "uid")
        d.profiles = ordered(d.profiles, now: now.profiles, before: before.profiles, base: base.profiles, key: "uid")
        d.folders = items(now.folders, before.folders, base.folders, theirs.folders, there.folders, key: "name", hidden: brought.folders)
        d.lists = items(now.lists, before.lists, base.lists, theirs.lists, there.lists, key: "name", hidden: brought.lists)
        d.mitmLists = items(now.mitmLists, before.mitmLists, base.mitmLists, theirs.mitmLists, there.mitmLists, key: "name")
        d.extensions = items(now.extensions, before.extensions, base.extensions, theirs.extensions, there.extensions, key: "name")
        d.global = marked(now.global == there.global ? theirs.global : item(now.global, before.global, base.global, .global), now.global, .global)
        let dns = now.dns == there.dns ? theirs.dns : item(now.dns ?? [:], before.dns ?? [:], base.dns ?? [:], .global)
        d.dns = dns?.isEmpty == true ? nil : dns
        d.defaultProfile = now.defaultProfile == before.defaultProfile || isRoutersDefault ? base.defaultProfile : now.defaultProfile
        var names = base.routers
        for r in config.routers where names[r.key] == nil { names[r.key] = r.name ?? "" }
        d.tunnels = tunnels.filter { d.usedTunnels.contains($0.key) }
        nameExits(&d.exits, base.exits, d.tunnels.values.map(\.name))
        d.routers = names.filter { d.usedRouters.contains($0.key) }
        return d
    }

    /// An exit is called after its tunnels until the person names it. While the
    /// document does not name such a tunnel, nor does it name the exit: each
    /// device has its own name for it then.
    private func nameExits(_ list: inout [SyncFields], _ base: [SyncFields], _ named: [String]) {
        let here = now.exits.byKey("uid"), was = base.byKey("uid"), cloud = theirs.exits.byKey("uid")
        let known = Set(named.map(Tunnel.nameKey))
        func hidden(_ names: some Sequence<String>) -> [String] { names.filter { !known.contains(Tunnel.nameKey($0)) } }
        let secret = hidden(config.tunnels.map(\.name)), gone = hidden(wereNamed)
        for i in list.indices {
            guard let uid = list[i].text("uid"), let name = here[uid]?.text("name") else { continue }
            if list[i].text("name") == name {
                let new = name != was[uid]?.text("name") && name != cloud[uid]?.text("name")
                if new && Exit.isNamed(name, after: secret) || Exit.isNamed(name, after: gone) { list[i]["name"] = nil }
            } else if list[i].text("name") == nil, Exit.isNamed(name, onlyAfter: named) {
                list[i]["name"] = .string(name)
            }
        }
    }

    /// Writes down what the person chose since to share of these.
    private func share(_ list: inout [SyncFields], _ base: [SyncFields], _ now: [SyncFields]) {
        let old = base.byKey("uid")
        for i in list.indices {
            guard let uid = list[i].text("uid"), let chosen = shares[uid] else { continue }
            list[i].tunnelsShared = chosen
            // More is shared: this device's choice is everyone's, and the
            // others say anew what they have besides. While this one waits
            // for a tunnel, so do they.
            if list[i].sharesMore(than: old[uid] ?? [:]) {
                let waits = now.contains { $0.text("uid") == uid && $0.waits }
                var left = list[i].texts(OwnTunnels.field).filter { $0 == own.device }
                if left.isEmpty, waits, list[i].texts("tunnels").isEmpty { left = [OwnTunnels.someone] }
                list[i].set(OwnTunnels.field, left)
            }
        }
    }

    /// The policies as they were, by their exits: the helper writes the older
    /// settings by those, anew also when a router is saved or forgotten. That
    /// is about this device; a word is only what an exit does or which one it is.
    private func wereByExits() -> [SyncFields] {
        var left = state.exits
        for key in forgotten.sorted() { left?.forgetRouter(key: key) }
        let here = now.policies.byKey("uid"), doc = state.base?.policies.byKey("uid") ?? [:]
        return state.local.policies.map { was in
            guard let uid = was.text("uid"), let has = here[uid] else { return was }
            let new = left.flatMap { config.newSince($0, uid: uid) }
            var out = was
            for key in SyncFields.older where new?.contains(key) == false { out[key] = has[key] }
            var places = out["at_routers"]?.fields ?? [:]
            for key in forgotten { places[key] = nil }
            // One saved here since, of which the others say something already.
            for key in doc[uid]?["at_routers"]?.fields?.keys ?? [:].keys where now.routers.contains(key) && !state.local.routers.contains(key) {
                places[key] = has["at_routers"]?.fields?[key]
            }
            out["at_routers"] = places.isEmpty ? nil : .object(places)
            return out
        }
    }

    /// Gives folders renamed here their new name in what they were, so that
    /// the rest of them is no change.
    private mutating func renameFolders(_ before: inout SyncLocal, _ base: inout SyncDoc) {
        func doc(_ l: SyncLocal) -> SyncDoc {
            var d = SyncDoc()
            (d.folders, d.policies) = (l.folders, l.policies)
            return d
        }
        var was = doc(before)
        for (old, new) in doc(now).renamed(\.folders, since: was).sorted(by: { $0.key < $1.key }) {
            guard base.folders.byKey("name")[old] != nil, base.rename(\.folders, old, new) else { continue }
            _ = was.rename(\.folders, old, new)
            own.were[.folder(new)] = .folder(old)
        }
        (before.folders, before.policies) = (was.folders, was.policies)
    }

    private var isRoutersDefault: Bool {
        config.defaultProfile.map(brought.profiles.contains) ?? false
    }

    /// Items here now, and those of the document that this device has
    /// from a router under the same name (`hidden`).
    private mutating func items(_ now: [SyncFields], _ before: [SyncFields], _ base: [SyncFields],
                                _ theirs: [SyncFields], _ there: [SyncFields], key: String, hidden: Set<String> = [], exits: Bool = false) -> [SyncFields] {
        let was = before.byKey(key), doc = base.byKey(key), here = now.byKey(key)
        let cloud = theirs.byKey(key), seen = there.byKey(key)
        /// Just as iCloud has it, also after a round that this device could
        /// not write down.
        func same(_ k: String) -> SyncFields? {
            // One without a name there got this device's: a new one is a word.
            if exits, cloud[k]?.text("name") == nil, here[k]?.text("name") != was[k]?.text("name") { return nil }
            return here[k] == seen[k] ? cloud[k] : nil
        }
        func at(_ k: String) -> OwnTunnels.Item { exits ? .exit(k) : key == "uid" ? .policy(k) : .folder(k) }
        // Only exits, or policies and folders, have tunnels.
        let uses = [now, base, theirs].joined().contains { $0["tunnels"] != nil || $0["missing"] != nil || $0[OwnTunnels.field] != nil }
        func marked(_ f: SyncFields, _ n: SyncFields, _ k: String) -> SyncFields { uses ? self.marked(f, n, at(k)) : f }
        var out: [SyncFields] = []
        for b in base {
            guard let k = b.text(key) else { continue }
            if let n = here[k] {
                out.append(marked(same(k) ?? item(n, was[k] ?? [:], b, at(k)), n, k))
            } else if hidden.contains(k) {
                out.append(b)
            }
        }
        for n in now {
            if let k = n.text(key), doc[k] == nil { out.append(marked(same(k) ?? item(n, [:], [:], at(k)), n, k)) }
        }
        return out
    }

    /// The document's order, unless it was changed here.
    private func ordered(_ list: [SyncFields], now: [SyncFields], before: [SyncFields], base: [SyncFields], key: String) -> [SyncFields] {
        let order = SyncOrder.merged(base: before.keys(key), mine: now.keys(key), theirs: base.keys(key)).order
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return list.sorted { rank[$0.text(key) ?? ""] ?? .max < rank[$1.text(key) ?? ""] ?? .max }
    }

    /// With word of whether this device has its own tunnel there.
    private func marked(_ f: SyncFields, _ now: SyncFields, _ item: OwnTunnels.Item) -> SyncFields {
        own.marked(f, in: item, has: now.texts("tunnels").contains { mine.contains($0) && own.has($0, in: item) }, waiting: now.waits)
    }

    /// Part by part: what is as it was stays as the document has it.
    private mutating func item(_ now: SyncFields, _ was: SyncFields, _ base: SyncFields, _ item: OwnTunnels.Item) -> SyncFields {
        let n = SyncUnits(now), w = SyncUnits(was), b = SyncUnits(base)
        var out = b
        for k in Set(n.parts.keys).union(w.parts.keys) where !["tunnels", "missing"].contains(k) {
            if n[k] == w[k] { continue }
            switch k {
            case "routers":
                let gone = Set(was.texts(k)).subtracting(now.texts(k))
                out[k] = SyncOrder.set(base.texts(k), adding: now.texts(k), removing: gone)
            case "policies":
                out[k] = SyncOrder.set(base.texts(k), adding: now.texts(k), removing: Set(was.texts(k)).subtracting(now.texts(k)))
            default:
                out[k] = n[k]
            }
        }
        out["tunnels"] = refs(now, was, base, item)
        return out.fields
    }

    /// The tunnels of a policy, folder or the global settings that are saved
    /// in iCloud, or all of a policy that shares them all.
    private mutating func refs(_ now: SyncFields, _ was: SyncFields, _ base: SyncFields, _ item: OwnTunnels.Item) -> SyncValue? {
        if own.apart.contains(item) { return nil }
        if own.joined.contains(item) { return base["tunnels"] }
        let old = base.texts("tunnels"), named = Set(old.compactMap { links[$0] })
        // One of its own that stands for one in iCloud as well is both.
        let here = now.texts("tunnels").filter { mine.contains($0) && (named.contains($0) || !own.has($0, in: item)) }
        let lacks = now.missingTunnels
        // One saved in iCloud since was there, but not for the others.
        if here == was.texts("tunnels").filter({ mine.contains($0) && named.contains($0) }), lacks == was.missingTunnels { return base["tunnels"] }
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
        for r in lacks where !out.contains(r) && tunnels[r] != nil && own.names(r, in: item) { out.append(r) }
        return out.isEmpty ? nil : .array(out.map(SyncValue.string))
    }

    /// The document's id of a tunnel of this device, made when it has none.
    private mutating func ref(_ id: String) -> String {
        let mine = links.filter { $0.value == id }.keys.sorted()
        let r = mine.first { state.vault?.shared[$0] == id } ?? mine.first { known[$0] != nil } ?? mine.first ?? newID()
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
        let both = Set(mine).intersection(theirs).intersection(base)
        let was = base.filter(both.contains), here = mine.filter(both.contains), there = theirs.filter(both.contains)
        let movedHere = here != was, movedThere = there != was
        let mineLeads = movedHere && !movedThere
        var out = mineLeads ? mine : theirs
        let other = mineLeads ? theirs : mine
        var has = Set(out)
        for (i, k) in other.enumerated() where has.insert(k).inserted {
            // Two lists that never met: theirs, then mine.
            let at = i > 0 ? out.firstIndex(of: other[i - 1]).map { $0 + 1 } : nil
            out.insert(k, at: at ?? (base.isEmpty ? out.count : 0))
        }
        return (out, movedHere && movedThere && here != there)
    }
}

extension SyncLocal {
    /// As the app leaves the settings when these routers are forgotten: that
    /// is about this device, and no word about the policies.
    func forgetting(_ routers: Set<String>) -> SyncLocal {
        guard !routers.isEmpty else { return self }
        var c = ClientConfig(), out = self
        c.global = try? global.decoded(PolicySettings.self)
        c.folders = folders.compactMap { try? $0.decoded(Folder.self) }
        c.routers = self.routers.sorted().map { RouterLink(key: $0) }
        let old = policies.enumerated().map { i, f in try? f.merging(["id": .int(Int64(i))]) { a, _ in a }.decoded(Policy.self) }
        c.policies = old.compactMap { $0 }
        // By their uids here: only what forgetting does counts.
        c.useExits = exits.isEmpty ? nil : true
        c.exits = exits.compactMap { f in try? f.merging(["id": .string(f.text("uid") ?? "")]) { _, id in id }.decoded(Exit.self) }
        c.profiles = profiles.enumerated().map { i, f in
            var p = Profile(id: i, name: "")
            p.uid = f.text("uid")
            for (k, policy) in policies.enumerated() { p.setExit(policy["exits"]?.fields?.text(p.uid ?? ""), policy: k) }
            return p
        }
        for i in c.policies.indices { c.policies[i].exit = policies[c.policies[i].id].text("exit") }
        for key in routers.sorted() { c.forgetRouter(key: key) }
        if !exits.isEmpty {
            for p in c.policies { out.policies[p.id] = out.policies[p.id].naming(p, in: c, profiles: c.profiles) }
            out.exits = c.exits.map(SyncFields.init(exit:))
        }
        let now = Dictionary(c.policies.map { ($0.id, SyncFields(of: $0).without(["id"])) }, uniquingKeysWith: { a, _ in a })
        if exits.isEmpty { for i in out.policies.indices { out.policies[i] = now[i] ?? out.policies[i] } }
        for i in out.profiles.indices {
            out.profiles[i].set("routers", out.profiles[i].texts("routers").filter { !routers.contains($0) })
        }
        return out
    }
}

extension SyncFields {
    /// The policy takes every destination of every app.
    var takesAll: Bool {
        self["enabled"] != nil && texts("apps").isEmpty && (self["all_traffic"] == .bool(true)
            || ["domains", "asns", "cidrs", "lists"].allSatisfy { self[$0]?.tidied == nil })
    }
}
