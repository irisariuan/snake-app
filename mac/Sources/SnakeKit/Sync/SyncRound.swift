import Foundation

/// One round: this device's settings and what iCloud holds become the same.
public struct SyncRound: Sendable {
    /// The settings this device should have now.
    public let config: ClientConfig
    /// What iCloud should hold now.
    public let doc: SyncDoc
    public let notices: [SyncNotice]
    /// iCloud lacks something of `doc`.
    public let uploads: Bool
    /// What to keep once `config` is saved, and once `doc` is in iCloud.
    public let pulled: SyncState
    public let done: SyncState
    /// Why the tunnels were left out.
    public let vaultProblem: String?

    /// - Parameters:
    ///   - config: this device's settings now.
    ///   - state: what the last round kept.
    ///   - cloud: what iCloud holds; nil: nothing.
    ///   - wished: the tunnels that the person chose to save in iCloud since
    ///     the last round.
    ///   - apart: policies (uids) that the person switched since then: true:
    ///     each device chooses the tunnels.
    ///   - safe: opens the tunnels in iCloud; nil: this device does not share
    ///     them (as without `state.vault`), and leaves what is there.
    /// Throws when `cloud` cannot be used here (SyncError).
    public init(_ config: ClientConfig, state: SyncState, cloud: SyncDoc?, wished: Set<String> = [], apart: [String: Bool] = [:],
                safe: (any SyncSafe)? = nil,
                newID: @escaping () -> String = { UUID().uuidString.lowercased() }) throws {
        var c = config, state = state, sealed = cloud?.vault, vault: VaultRound?, problem: String?
        if let safe, var kept = state.vault {
            let old = cloud?.vault.flatMap { $0 == .removed ? nil : $0 }
            if let old, let sent = kept.sent.first, sent.last == old { kept = sent }
            do {
                let there = try old.map { try SyncVault.read(safe.open($0)) }
                // One that cannot be opened any more says nothing.
                let last = kept.last.flatMap { try? SyncVault.read(safe.open($0)) }
                var v = try VaultRound(c.tunnels, links: state.links, picked: state.picked, saved: state.saved ?? [], wished: wished, state: kept, last: last, theirs: there,
                                       renewed: cloud?.vault == .removed, newID: newID)
                if v.vault != there, there != nil || !v.vault.tunnels.isEmpty { sealed = try safe.seal(v.vault.data(), with: old?.key) }
                (v.pulled.last, v.done.last) = (old, sealed == .removed ? nil : sealed)
                // Removed before it was switched on here: not again.
                v.pulled.seen = kept.seen && !kept.fresh || old != nil
                v.done.seen = v.pulled.seen || v.done.last != nil
                v.pulled.fresh = kept.fresh && old == nil
                if v.done.last != old { v.pulled.sent = [v.done] }
                (c.tunnels, state.links, state.vault, state.saved, vault) = (v.tunnels, v.links, v.done, v.saved, v)
            } catch {
                // The policies do not wait for it, and nothing is noted but
                // that it is there.
                if old != nil {
                    state.vault?.seen = true
                    state.vault?.fresh = false
                }
                problem = error.localizedDescription
            }
        }
        vaultProblem = problem
        c.adoptProfileSwitches()
        c.fillUIDs(newID)
        // Nothing there though something was: iCloud was emptied, which is
        // no word about the policies. This device's go there again.
        var theirs = cloud ?? state.base
        // Which tunnels are saved in iCloud, unless they are closed here.
        let open = vault.map { Set($0.vault.tunnels.keys) } ?? (theirs?.vault.map { $0 == .removed } ?? true ? [] : nil)
        if let open {
            theirs = theirs?.only(open)
            state.base = state.base?.only(open)
        }
        let device = state.device ?? newID()
        state.device = device
        var apart = apart, links: [String: String] = [:]
        /// Settles for which policies each device chooses the tunnels, here
        /// and there, and which tunnels are only this device's.
        func settled() -> OwnTunnels {
            let was = state.base?.apart ?? [], there = theirs?.apart ?? [], known = Set(theirs?.policies.keys("uid") ?? [])
            let alone = was.union(there).union(apart.keys).filter { u in
                let mine = apart[u] ?? was.contains(u)
                return mine == was.contains(u) && known.contains(u) ? there.contains(u) : mine
            }
            theirs = theirs?.without(tunnelsOf: alone)
            state.base = state.base?.without(tunnelsOf: alone)
            // Shared again there: with its tunnels, or with none on purpose.
            let joined = was.subtracting(alone).subtracting(there).filter { u in
                theirs?.policies.contains { $0.text("uid") == u && (!$0.texts("tunnels").isEmpty || $0.texts(OwnTunnels.field).isEmpty) } ?? false
            }
            links = Self.linked(state.links, theirs ?? SyncDoc(), c)
            return OwnTunnels(device: device, shared: Set((vault?.done.shared ?? [:]).values), links: links, before: state.own,
                              theirs: theirs ?? SyncDoc(), base: state.base, known: open != nil,
                              apart: Set(alone.map { .policy($0) }), joined: Set(joined.map { .policy($0) }))
        }
        var own = settled()
        /// The folders that got another name in `doc`.
        func names(_ doc: SyncDoc, since old: SyncDoc?) -> [OwnTunnels.Item: OwnTunnels.Item] {
            guard let old else { return [:] }
            return Dictionary(doc.renamed(\.folders, since: old).map { (.folder($1), .folder($0)) }, uniquingKeysWith: { a, _ in a })
        }

        func export() throws -> (SyncDoc, [String: String]) {
            let there = try theirs.map { SyncLocal(try Self.applied($0, to: c, links: links, own: own, names: names($0, since: state.base))) } ?? SyncLocal()
            var e = SyncExport(c, state: state, links: links, theirs: theirs ?? SyncDoc(), there: there, own: own, apart: apart, newID: newID)
            let d = e.doc()
            own = e.own
            return (d, e.links)
        }
        var (mine, all) = try export()
        var copies: [String: String] = [:]
        let twins = theirs.map { SyncMerge.twins(base: state.base, mine: mine, theirs: $0) } ?? [:]
        if !twins.isEmpty {
            for i in c.policies.indices { c.policies[i].uid = c.policies[i].uid.map { twins[$0] ?? $0 } }
            for i in c.profiles.indices { c.profiles[i].uid = c.profiles[i].uid.map { twins[$0] ?? $0 } }
            for (old, new) in twins { if let on = apart.removeValue(forKey: old) { apart[new] = on } }
            own = settled()
            (mine, all) = try export()
        }
        if let theirs {
            var m = SyncMerge(base: state.base, mine: mine, theirs: theirs, newID: newID)
            var d = m.doc()
            d.vault = sealed
            doc = d
            copies = m.copies
            notices = m.notices + (vault?.notices ?? [])
        } else {
            mine.vault = sealed
            doc = mine
            notices = vault?.notices ?? []
        }
        uploads = cloud != doc
        var before = names(doc, since: mine)
        for (copy, of) in copies { before[.policy(copy)] = .policy(of) }
        self.config = try Self.applied(doc, to: c, links: all, own: own, names: before)

        var s = SyncState()
        s.links = all
        s.picked = state.picked.filter { all[$0.key] == $0.value }
        s.vault = vault?.pulled ?? state.vault
        s.saved = state.saved
        s.device = device
        s.own = own.all(in: self.config, names: before)
        s.base = theirs
        s.local = try theirs.map { SyncLocal(try Self.applied($0, to: c, links: all, own: own, names: names($0, since: state.base))) } ?? SyncLocal()
        pulled = s
        s.base = doc
        s.local = SyncLocal(self.config)
        s.vault = vault?.done ?? state.vault
        done = s
    }

    /// The tunnels the document names that this device has: linked before,
    /// or of the same kind and name.
    private static func linked(_ links: [String: String], _ doc: SyncDoc, _ c: ClientConfig) -> [String: String] {
        let mine = Set(c.tunnels.map(\.id))
        var out = links
        for (ref, t) in doc.tunnels where out[ref].map({ !mine.contains($0) }) ?? true {
            if let same = c.tunnels.first(where: { $0.type == t.type && Tunnel.nameKey($0.name) == Tunnel.nameKey(t.name) }) {
                out[ref] = same.id
            }
        }
        return out
    }
}
