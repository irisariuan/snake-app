import Foundation

/// Which tunnels of an exit the person's devices share (of a policy, in a
/// document from before exits).
public enum PolicyTunnels: String, Codable, CaseIterable, Sendable {
    /// None: each device chooses for itself.
    case own
    /// Those that are saved in iCloud. A device's others stay unnamed.
    case saved
    /// The whole list, by name also what is not saved in iCloud.
    case all
}

/// A policy, folder or the Default page can use tunnels that are not saved in
/// iCloud. Those stay on their device: the document says only which devices
/// have such a tunnel there (`own_tunnels`), so that a device without one
/// blocks the traffic and does not send it another way.
struct OwnTunnels {
    static let field = "own_tunnels"
    /// Says of a policy which tunnels it shares (PolicyTunnels): true: none,
    /// so the document names none; false: all; not there: the saved ones.
    static let apart = "tunnels_apart"
    /// In the place of a device that is not known.
    static let someone = "?"

    /// The one name of a policy, folder or the global settings here.
    enum Item: Hashable, Codable, Sendable {
        case policy(String), exit(String), folder(String), global
    }

    /// This device, as the document names it.
    let device: String
    /// Nothing was synced here before.
    let first: Bool
    /// It has got no policies and no profiles from iCloud so far.
    let new: Bool
    private let shared: Set<String>
    private let known: Bool
    private let links: [String: String]
    private var refs: [Item: Set<String>] = [:]
    private let before: [Item: Set<String>]
    /// The folders renamed on this device since the last round: their old
    /// names.
    var were: [Item: Item] = [:]
    /// Where each device has its own choice (PolicyTunnels.own).
    let apart: Set<Item>
    /// Where the devices share the whole list (PolicyTunnels.all).
    let whole: Set<Item>
    /// Where another device began to share more: its list is everyone's now.
    let joined: Set<Item>
    private let byExits: Bool
    /// The document's tunnels that are saved in iCloud; nil: nobody could look.
    private let saved: Set<String>?

    /// - Parameters:
    ///   - shared: this device's tunnels that are in iCloud.
    ///   - before: what each used for itself after the last round.
    ///   - saved: the document's tunnels in iCloud; nil: nobody could look.
    init(device: String, shared: Set<String>, links: [String: String], before: [Item: Set<String>], theirs: SyncDoc, base: SyncDoc?, saved: Set<String>?,
         apart: Set<Item> = [], whole: Set<Item> = [], joined: Set<Item> = [], byExits isByExits: Bool = false) {
        self.before = before
        self.saved = saved
        byExits = theirs.byExits || base?.byExits == true || isByExits
        known = saved != nil
        self.apart = apart
        self.whole = whole
        self.joined = joined
        self.device = device
        self.shared = shared
        self.links = links
        first = base == nil
        new = base.map { $0.policies.isEmpty && $0.profiles.isEmpty } ?? true
        let there = theirs.items
        for (item, f) in there { refs[item] = Set(f.texts("tunnels")) }
        // One that is no longer named there was taken out of the policy, or
        // out of iCloud: then its device says so.
        for (item, f) in base?.items ?? [:] where known || (there[item]?.texts(Self.field) ?? []).isEmpty {
            // Of a list that had them all, no word about iCloud.
            if !known, f.tunnelsShared == .all, !whole.contains(item) { continue }
            refs[item, default: []].formUnion(f.texts("tunnels"))
        }
    }

    /// Whether the item uses the tunnel for itself, and not as one in iCloud.
    /// - Parameter was: the item's name before another device renamed it.
    func has(_ tunnel: String, in item: Item, was: Item? = nil) -> Bool {
        let names = [item, was].compactMap { $0 }, items = names + names.compactMap { were[$0] }
        if items.contains(where: whole.contains) { return false }
        if items.contains(where: apart.contains) { return true }
        guard !shared.contains(tunnel) else { return false }
        // Shared again: what stands for one in iCloud is no own one there,
        // also while this device cannot look into iCloud's tunnels.
        if !known, items.contains(where: joined.contains), links.values.contains(tunnel) { return false }
        // Another device that adds one it can stand for does not change that.
        return items.contains { before[$0]?.contains(tunnel) ?? false }
            || !items.contains { refs[$0]?.contains { links[$0] == tunnel } ?? false }
    }

    /// Whether the document may name this tunnel (its id there) in the item.
    func names(_ ref: String, in item: Item) -> Bool { whole.contains(item) || saved?.contains(ref) ?? true }

    /// What each item of `c` uses for itself.
    /// - Parameter names: what it was called before.
    func all(in c: ClientConfig, names: [Item: Item]) -> [Item: Set<String>] {
        var out: [Item: Set<String>] = [:]
        let mine = Set(c.tunnels.map(\.id))
        // The policies' are written by their exits then.
        func add(_ item: Item, _ tunnels: [String]) {
            let own = tunnels.filter { mine.contains($0) && has($0, in: item, was: names[item]) }
            if !own.isEmpty { out[item] = Set(own) }
        }
        if byExits {
            for e in c.exits { if let u = e.uid { add(.exit(u), e.tunnels) } }
            return out
        }
        for p in c.policies { if let u = p.uid { add(.policy(u), p.tunnels) } }
        for f in c.folders { add(.folder(f.name), f.tunnels ?? []) }
        add(.global, c.global?.tunnels ?? [])
        return out
    }

    /// `list` from the document with this device's own ones of `now` in it,
    /// each behind what it follows.
    func joined(_ list: [String], _ now: [String], own: (String) -> Bool) -> [String] {
        var out = list
        for (i, t) in now.enumerated() where own(t) && !out.contains(t) {
            let ahead = now[..<i].last(where: out.contains).flatMap(out.firstIndex)
            out.insert(t, at: ahead.map { $0 + 1 } ?? 0)
        }
        return out
    }

    /// Says in the document whether this device has its own tunnel there.
    func marked(_ f: SyncFields, in item: Item, has: Bool, waiting: Bool) -> SyncFields {
        var f = f, devices = Set(f.texts(Self.field))
        if whole.contains(item) {
            // Nobody has one besides the list.
            let open = f.texts("tunnels").isEmpty && (waiting || devices.contains(Self.someone))
            f.set(Self.field, open ? [Self.someone] : [])
            return f
        }
        if has {
            devices.remove(Self.someone)
            devices.insert(device)
        } else {
            devices.remove(device)
            // Blocked here until the person says otherwise, also when the
            // tunnel deleted here was the only one.
            if waiting, devices.isEmpty { devices.insert(Self.someone) }
        }
        f.set(Self.field, devices.sorted())
        return f
    }
}

extension Missing {
    private static let own = "own"

    /// Another device uses its own tunnel here, and this one has none.
    static var elsewhere: Missing { Missing(kind: tunnel, id: own, name: tr("a tunnel of another device"), type: own) }

    public var isElsewhere: Bool { kind == Self.tunnel && type == Self.own }
}

extension SyncDoc {
    var items: [OwnTunnels.Item: SyncFields] {
        var out: [OwnTunnels.Item: SyncFields] = [.global: global]
        for p in policies { if let u = p.text("uid") { out[.policy(u)] = p } }
        for e in exits { if let u = e.text("uid") { out[.exit(u)] = e } }
        for f in folders { if let n = f.text("name") { out[.folder(n)] = f } }
        return out
    }

    /// Without tunnels that are not saved in iCloud: an older app put their
    /// names here, or they were taken out since.
    /// - Parameter whole: policies or exits (uids) that share the whole list.
    func only(_ saved: Set<String>, but whole: Set<String>) -> SyncDoc {
        var d = self
        d.policies = policies.map { whole.contains($0.text("uid") ?? "") ? $0 : $0.only(saved) }
        d.exits = exits.map { whole.contains($0.text("uid") ?? "") ? $0 : $0.only(saved) }
        d.folders = folders.map { $0.only(saved) }
        d.global = global.only(saved)
        let used = d.usedTunnels
        d.tunnels = tunnels.filter { saved.contains($0.key) || used.contains($0.key) }
        return d
    }

    /// What the policies or exits (their uids) share, where it is not the usual.
    var shares: [String: PolicyTunnels] {
        choosers.reduce(into: [:]) { all, p in
            if let u = p.text("uid"), p.tunnelsShared != .saved { all[u] = p.tunnelsShared }
        }
    }

    /// Without the tunnels of these policies or exits.
    func without(tunnelsOf apart: Set<String>) -> SyncDoc {
        guard !apart.isEmpty else { return self }
        var d = self
        d.policies = policies.map { apart.contains($0.text("uid") ?? "") ? $0.only([]) : $0 }
        d.exits = exits.map { apart.contains($0.text("uid") ?? "") ? $0.only([]) : $0 }
        return d
    }
}

extension SyncFields {
    /// Which tunnels of the policy the devices share.
    var tunnelsShared: PolicyTunnels {
        get {
            switch self[OwnTunnels.apart] {
            case .bool(let own)?: own ? .own : .all
            default: .saved
            }
        }
        set { self[OwnTunnels.apart] = newValue == .saved ? nil : .bool(newValue == .own) }
    }

    /// The choice went to this from `old`, and the list of the device where
    /// that was made became everyone's.
    func sharesMore(than old: SyncFields) -> Bool {
        tunnelsShared != old.tunnelsShared && (tunnelsShared == .all || old.tunnelsShared == .own)
    }

    /// Without the tunnels that are not in `saved`; a device used them.
    fileprivate func only(_ saved: Set<String>) -> SyncFields {
        let all = texts("tunnels"), left = all.filter(saved.contains)
        guard left != all else { return self }
        var f = self
        f.set("tunnels", left)
        if f.texts(OwnTunnels.field).isEmpty { f.set(OwnTunnels.field, [OwnTunnels.someone]) }
        return f
    }
}
