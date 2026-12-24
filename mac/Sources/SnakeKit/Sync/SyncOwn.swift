import Foundation

/// A policy, folder or the Default page can use tunnels that are not saved in
/// iCloud. Those stay on their device: the document says only which devices
/// have such a tunnel there (`own_tunnels`), so that a device without one
/// blocks the traffic and does not send it another way.
struct OwnTunnels {
    static let field = "own_tunnels"
    /// Says of a policy that each device chooses the tunnels for itself: the
    /// document names none, also not those that are saved in iCloud.
    static let apart = "tunnels_apart"
    /// In the place of a device that is not known.
    static let someone = "?"

    /// The one name of a policy, folder or the global settings here.
    enum Item: Hashable, Codable, Sendable {
        case policy(String), folder(String), global
    }

    /// This device, as the document names it.
    let device: String
    /// Nothing was synced here before.
    let first: Bool
    private let shared: Set<String>
    private let known: Bool
    private let links: [String: String]
    private var refs: [Item: Set<String>] = [:]
    private let before: [Item: Set<String>]
    /// The folders renamed on this device since the last round: their old
    /// names.
    var were: [Item: Item] = [:]
    /// Where each device has its own choice (OwnTunnels.apart).
    let apart: Set<Item>
    /// Where that ended on another device: its choice is everyone's now.
    let joined: Set<Item>

    /// - Parameters:
    ///   - shared: this device's tunnels that are in iCloud.
    ///   - before: what each used for itself after the last round.
    ///   - known: false: nobody could look which ones are in iCloud.
    init(device: String, shared: Set<String>, links: [String: String], before: [Item: Set<String>], theirs: SyncDoc, base: SyncDoc?, known: Bool,
         apart: Set<Item> = [], joined: Set<Item> = []) {
        self.before = before
        self.known = known
        self.apart = apart
        self.joined = joined
        self.device = device
        self.shared = shared
        self.links = links
        first = base == nil
        let there = theirs.items
        for (item, f) in there { refs[item] = Set(f.texts("tunnels")) }
        // One that is no longer named there was taken out of the policy, or
        // out of iCloud: then its device says so.
        for (item, f) in base?.items ?? [:] where known || (there[item]?.texts(Self.field) ?? []).isEmpty {
            refs[item, default: []].formUnion(f.texts("tunnels"))
        }
    }

    /// Whether the item uses the tunnel for itself, and not as one in iCloud.
    /// - Parameter was: the item's name before another device renamed it.
    func has(_ tunnel: String, in item: Item, was: Item? = nil) -> Bool {
        let names = [item, was].compactMap { $0 }, items = names + names.compactMap { were[$0] }
        if items.contains(where: apart.contains) { return true }
        guard !shared.contains(tunnel) else { return false }
        // Shared again: what stands for one in iCloud is no own one there,
        // also while this device cannot look into iCloud's tunnels.
        if !known, items.contains(where: joined.contains), links.values.contains(tunnel) { return false }
        // Another device that adds one it can stand for does not change that.
        return items.contains { before[$0]?.contains(tunnel) ?? false }
            || !items.contains { refs[$0]?.contains { links[$0] == tunnel } ?? false }
    }

    /// What each item of `c` uses for itself.
    /// - Parameter names: what it was called before.
    func all(in c: ClientConfig, names: [Item: Item]) -> [Item: Set<String>] {
        var out: [Item: Set<String>] = [:]
        let mine = Set(c.tunnels.map(\.id))
        func add(_ item: Item, _ tunnels: [String]) {
            let own = tunnels.filter { mine.contains($0) && has($0, in: item, was: names[item]) }
            if !own.isEmpty { out[item] = Set(own) }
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
    func marked(_ f: SyncFields, has: Bool, waiting: Bool) -> SyncFields {
        var f = f, devices = Set(f.texts(Self.field))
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
        for f in folders { if let n = f.text("name") { out[.folder(n)] = f } }
        return out
    }

    /// Without tunnels that are not saved in iCloud: an older app put their
    /// names here, or they were taken out since.
    func only(_ saved: Set<String>) -> SyncDoc {
        var d = self
        d.policies = policies.map { $0.only(saved) }
        d.folders = folders.map { $0.only(saved) }
        d.global = global.only(saved)
        d.tunnels = tunnels.filter { saved.contains($0.key) }
        return d
    }

    /// The policies whose tunnels each device chooses for itself.
    var apart: Set<String> { Set(policies.filter { $0[OwnTunnels.apart] == .bool(true) }.keys("uid")) }

    /// Without the tunnels of these policies.
    func without(tunnelsOf apart: Set<String>) -> SyncDoc {
        guard !apart.isEmpty else { return self }
        var d = self
        d.policies = policies.map { apart.contains($0.text("uid") ?? "") ? $0.only([]) : $0 }
        return d
    }
}

extension SyncFields {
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
