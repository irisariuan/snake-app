import Foundation

/// One round: this device's settings and what iCloud holds become the same.
///
/// snake-core has the same in Go, for other places than iCloud
/// (shared/policysync): a change of what a round or a merge does belongs there
/// too, and its tests compare the two.
public struct SyncRound: Sendable {
    /// The settings this device should have now.
    public private(set) var config: ClientConfig
    /// What iCloud should hold now.
    public let doc: SyncDoc
    public private(set) var notices: [SyncNotice]
    /// iCloud lacks something of `doc`.
    public let uploads: Bool
    /// What to keep once `config` is saved, and once `doc` is in iCloud.
    public private(set) var pulled: SyncState
    public private(set) var done: SyncState
    /// Policies (uids) whose change is only in `doc`: with `pulled` it is still
    /// to be said.
    let waiting: Set<String>
    /// The person's choices of what to share, by exits when the round went over
    /// to those: with `pulled` they are still to be said.
    let shares: [String: PolicyTunnels]
    /// Why the tunnels were left out.
    public let vaultProblem: String?

    /// - Parameters:
    ///   - config: this device's settings now.
    ///   - state: what the last round kept.
    ///   - cloud: what iCloud holds; nil: nothing.
    ///   - wished: the tunnels that the person chose to save in iCloud since
    ///     the last round.
    ///   - shares: policies (uids) for which the person chose since then
    ///     which tunnels are shared.
    ///   - switches: whether it syncs which policies are on.
    ///   - dns: whether it syncs the encrypted DNS settings.
    ///   - removing: what is kept on this device from now on and is to go from
    ///     the others.
    ///   - taking: what is on all devices again, as the others have it.
    ///   - byExits: nil: exits are synced as such, unless what is there is
    ///     from before them. true: also then, so it is written anew; only when
    ///     there is nothing left to sync the old way.
    ///   - key: the key that `cloud` was sealed with, for its tunnels too: the
    ///     other devices have it.
    ///   - safe: opens the tunnels in iCloud; nil: this device does not share
    ///     them (as without `state.vault`), and leaves what is there.
    /// Throws when `cloud` cannot be used here (SyncError).
    init(_ settings: ClientConfig, state: SyncState, cloud: SyncDoc?, wished: Set<String> = [], shares: [String: PolicyTunnels] = [:],
                switches: Bool = true, dns: Bool = true, removing: Set<SyncedItem> = [], taking: Set<SyncedItem> = [], byExits wanted: Bool? = nil, key: String? = nil,
                safe: (any SyncSafe)? = nil,
                newID: @escaping () -> String = { UUID().uuidString.lowercased() }) throws {
        var settings = settings, state = state
        state.upgradeStars()
        settings.adoptProfileSwitches()
        settings.fillUIDs(newID)
        var here = try SyncHere(settings, local: state.local, before: state.here ?? [], lent: state.lent ?? [:], removing: removing, taking: taking, dns: dns, switches: switches, cloud: cloud)
        let heldNow = Set(here.held.compactMap { if case .policy(let u) = $0 { u } else { nil } }), held = state.holding(heldNow)
        let config = here.shared, taken = here.taken
        if cloud != nil { state.release(but: heldNow, in: config, kept: here.items) }
        var c = config, sealed = cloud?.vault, vault: VaultRound?, problem: String?
        // Said again in a document that lacks it: tunnels saved from now on are
        // new ones.
        let wasRemoved = state.base?.vault == .removed && cloud?.vault == nil
        if cloud == nil, wasRemoved { sealed = .removed }
        if let safe, var kept = state.vault {
            let old = cloud?.vault.flatMap { $0 == .removed ? nil : $0 }
            if let old, let sent = kept.sent.first, sent.last == old { kept = sent }
            do {
                let there = try old.map { try SyncVault.read(safe.open($0)) }
                // One that cannot be opened any more says nothing.
                let last = kept.last.flatMap { try? SyncVault.read(safe.open($0)) }
                var v = try VaultRound(c.tunnels, links: state.links, picked: state.picked, saved: state.saved ?? [], wished: wished, state: kept, last: last, theirs: there,
                                       renewed: cloud?.vault == .removed || wasRemoved, newID: newID)
                if v.vault != there, there != nil || !v.vault.tunnels.isEmpty { sealed = try safe.seal(v.vault.data(), with: old?.key ?? key) }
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
        let before = state
        var cloud = cloud
        // Taken out of iCloud, and put back by a device that did not hear of it:
        // it began the document anew. Saved there again they are `renewed`, and
        // another device's own are not among those known here.
        let removed = state.vault == nil && state.base?.vault == .removed && cloud?.vault.map { v in
            v != .removed && (safe.flatMap { s in try? SyncVault.read(s.open(v)) }.map { $0.renewed != true && $0.tunnels.keys.contains { before.links[$0] != nil } } ?? false)
        } == true
        let found = cloud
        if removed || wasRemoved {
            cloud?.vault = .removed
            sealed = removed ? .removed : sealed ?? .removed
        }
        vaultProblem = problem
        c.adoptProfileSwitches()
        let wereNamed = Set([state.base, cloud].compactMap { $0?.tunnels.values.map(\.name) }.joined())
        let byExits = wanted ?? (c.useExits == true && cloud?.byExits != false)
        if cloud?.byExits ?? state.base?.byExits == true || byExits {
            guard c.useExits == true else { throw SyncError.noExits }
            guard byExits, c.hasExits else { throw SyncError.exitsPending }
        }
        c.fillUIDs(newID)
        var replaced = false
        if let cloud, let base = state.base, base.byExits, !cloud.byExits || cloud.id != base.id || cloud.count ?? 0 < base.count ?? 0 {
            // Emptied and filled again, begun anew by a device that could not
            // open it, or an old copy put back: they never met.
            replaced = cloud.id == base.id
            (state.base, state.local) = (nil, SyncLocal())
        }
        // Nothing there though something was: iCloud was emptied, which is
        // no word about the policies. This device's go there again.
        var theirs = cloud ?? state.base
        var stands: [OwnTunnels.Item: OwnTunnels.Item] = [:], shares = shares
        let chosen = shares
        if byExits, state.base.map({ !$0.byExits }) ?? (theirs?.byExits == false) {
            let up = ExitsUpgrade(c, state: state, theirs: theirs, newID: newID)
            shares = up.moved(shares)
            (c, state, theirs, stands) = (up.config, up.state, up.theirs, up.names)
        }
        // Which tunnels are saved in iCloud, unless they are closed here.
        let open = vault.map { Set($0.vault.tunnels.keys) } ?? (theirs?.vault.map { $0 == .removed } ?? true ? [] : nil)
        // From here on `c` has the document's switches, unless this device
        // syncs its own.
        var kept = c
        func masked() -> ClientConfig {
            switches ? kept : kept.withSwitches(of: theirs, base: state.base, local: state.local, keeping: false)
        }
        c = masked()
        let device = state.device ?? newID()
        state.device = device
        var links: [String: String] = [:]
        func item(_ uid: String) -> OwnTunnels.Item { SyncDoc.chooser(uid, byExits: byExits) }
        /// Settles which tunnels each exit (or policy) shares, here and there, and
        /// which ones are only this device's.
        func settled() -> OwnTunnels {
            let was = state.base?.shares ?? [:], there = theirs?.shares ?? [:], known = Set(theirs?.choosers.keys("uid") ?? [])
            func changed(_ u: String) -> Bool { known.contains(u) && there[u] != was[u] }
            // Chosen on another device too: that one was first.
            shares = shares.filter { !changed($0.key) }
            var now = was.merging(shares) { _, new in new }
            for u in Set(was.keys).union(there.keys) where changed(u) { now[u] = there[u] ?? .saved }
            let alone = Set(now.filter { $0.value == .own }.keys), whole = Set(now.filter { $0.value == .all }.keys)
            if let open {
                theirs = theirs?.only(open, but: whole)
                state.base = state.base?.only(open, but: whole)
            }
            theirs = theirs?.without(tunnelsOf: alone)
            state.base = state.base?.without(tunnelsOf: alone)
            // More is shared since, by its list, or by none on purpose.
            let joined = now.keys.filter { u in
                changed(u) && (now[u] == .all || was[u] == .own && now[u] == .saved) && theirs?.choosers.contains { $0.text("uid") == u && (!$0.texts("tunnels").isEmpty || $0.texts(OwnTunnels.field).isEmpty) } ?? false
            }
            links = Self.linked(state.links, theirs ?? SyncDoc(), c)
            return OwnTunnels(device: device, shared: Set((vault?.done.shared ?? [:]).values), links: links, before: state.own,
                              theirs: theirs ?? SyncDoc(), base: state.base, saved: open,
                              apart: Set(alone.map(item)), whole: Set(whole.map(item)), joined: Set(joined.map(item)), byExits: byExits)
        }
        var own = settled()
        /// The folders that got another name in `doc`.
        func names(_ doc: SyncDoc, since old: SyncDoc?) -> [OwnTunnels.Item: OwnTunnels.Item] {
            guard let old else { return stands }
            return stands.merging(doc.renamed(\.folders, since: old).map { (.folder($1), .folder($0)) }) { a, _ in a }
        }

        func export() throws -> (SyncDoc, [String: String]) {
            let there = try theirs.map { SyncLocal(try Self.applied($0, to: c, links: links, own: own, taken: taken, names: names($0, since: state.base)), byExits: byExits) } ?? SyncLocal()
            var e = SyncExport(c, state: state, links: links, theirs: theirs ?? SyncDoc(), there: there, own: own, wereNamed: wereNamed, shares: shares, byExits: byExits, newID: newID)
            let d = e.doc()
            own = e.own
            return (d, e.links)
        }
        var (mine, all) = try export()
        var copies: [String: String] = [:]
        let used = Dictionary(c.policies.map { ($0.uid ?? "", $0.tunnels) } + c.exits.map { ($0.uid ?? "", $0.tunnels) }, uniquingKeysWith: { a, _ in a })
        let twins = theirs.map { t in
            SyncMerge.twins(base: state.base, mine: mine, theirs: t, switches: switches) { u, refs in refs.map { links[$0] ?? "" } == used[u] }
        } ?? [:]
        if !twins.isEmpty {
            for i in kept.policies.indices { kept.policies[i].uid = kept.policies[i].uid.map { twins[$0] ?? $0 } }
            for i in kept.profiles.indices { kept.profiles[i].uid = kept.profiles[i].uid.map { twins[$0] ?? $0 } }
            for i in kept.exits.indices { kept.exits[i].uid = kept.exits[i].uid.map { twins[$0] ?? $0 } }
            c = masked()
            for (old, new) in twins { if let chosen = shares.removeValue(forKey: old) { shares[new] = chosen } }
            own = settled()
            (mine, all) = try export()
        }
        var said: [SyncNotice]
        var doc: SyncDoc
        if let theirs {
            var m = SyncMerge(base: state.base, mine: mine, theirs: theirs, on: kept.uidsOn, runs: switches ? [:] : kept.runsInProfiles,
                              home: kept.profiles.first { $0.id == kept.defaultProfile }?.uid, newID: newID)
            var d = m.doc()
            d.vault = sealed
            d.format = d.formatNeeded
            doc = d
            copies = m.copies
            said = m.notices + (vault?.notices ?? [])
        } else {
            mine.vault = sealed
            mine.format = mine.formatNeeded
            doc = mine
            said = vault?.notices ?? []
        }
        if byExits {
            // A new one where nothing or an old copy is: the others may know of
            // more than this device, and what is not in it was not deleted.
            doc.id = (replaced ? nil : cloud?.id) ?? newID()
            doc.count = cloud?.count
        }
        doc.history = found?.history
        let whole = doc
        if !byExits, c.useExits == true, doc.hasNewStars {
            doc = doc.withoutNewStars(theirs ?? SyncDoc())
            doc.format = doc.formatNeeded
        }
        uploads = found != doc
        if byExits, uploads { doc.count = max(cloud?.count ?? 0, before.base?.count ?? 0) + 1 }
        if doc.count ?? 0 > SyncDoc.mostCounted { (doc.id, doc.count) = (newID(), 1) }
        // Only what joins iCloud with the home device (HomeLink) knows what one
        // that an older app wrote goes on from, and gives it a history again.
        if byExits, uploads, found == nil || found?.history != nil {
            let (history, counted) = state.history(of: doc, over: found, last: before.base, newID: newID)
            (doc.history, state.counted) = (history, counted)
        }
        var called = names(doc, since: mine)
        for (copy, of) in copies { called[.policy(copy)] = .policy(of) }
        let result = try Self.applied(whole, to: c, links: all, own: own, taken: taken, names: called, accepts: config.intercepts.acceptsIncoming)
        self.config = switches ? result : result.keepingSwitches(of: kept, names: called)
        if !switches {
            let had = Set(kept.policies.map(\.id)), on = result.uidsOn
            let new = result.policies.filter { p in !had.contains(p.id) && p.uid.map { on.contains($0) && copies[$0] == nil } ?? false }
            if !new.isEmpty { said.append(.arrivedOff(names: new.map(\.name))) }
        }
        if byExits, let old = kept.defaultProfile, self.config.defaultProfile == nil, let p = kept.profiles.first(where: { $0.id == old }) {
            said.append(.defaultProfileDeleted(name: p.name))
        }
        notices = said

        var s = SyncState()
        s.links = all
        s.picked = state.picked.filter { all[$0.key] == $0.value }
        s.vault = vault?.pulled ?? state.vault
        s.saved = state.saved
        s.device = device
        s.counted = state.counted
        s.own = own.all(in: self.config, names: called)
        self.doc = doc
        let there = theirs?.policies.byKey("uid") ?? [:]
        waiting = Set(doc.policies.filter { $0 != there[$0.text("uid") ?? ""] }.compactMap { $0.text("uid") })
        if !byExits {
            s.exits = self.config.exitsOnly(but: waiting)
            s.exitsBefore = waiting.isEmpty ? nil : state.exitsBefore ?? state.exits
        }
        s.base = theirs
        s.local = try theirs.map { SyncLocal(try Self.applied($0, to: c, links: all, own: own, taken: taken, names: names($0, since: state.base)), byExits: byExits) } ?? SyncLocal()
        if let theirs {
            // A name given here to an exit that has none there is still to be said.
            let named = theirs.exits.byKey("uid").mapValues { $0["name"] != nil }, was = state.local.exits.byKey("uid")
            let now = Dictionary(self.config.exits.map { ($0.uid ?? "", $0.name) }, uniquingKeysWith: { a, _ in a })
            for i in s.local.exits.indices {
                if let uid = s.local.exits[i].text("uid"), named[uid] == false, let old = was[uid]?["name"] ?? now[uid].map(SyncValue.string) { s.local.exits[i]["name"] = old }
            }
        }
        // The default profile chosen here is still to be said, too.
        if byExits, doc.defaultProfile != theirs?.defaultProfile { s.local.defaultProfile = state.local.defaultProfile }
        if byExits, let cloud, !cloud.byExits {
            // While iCloud is from before exits, so is what this device knows of
            // it: another one can be faster to write it anew.
            (s.base, s.local, s.own, s.exits, s.exitsBefore) = (before.base, before.local, before.own, before.exits, before.exitsBefore)
            self.shares = chosen
        } else {
            self.shares = shares
        }
        pulled = s
        (s.exits, s.exitsBefore) = (nil, nil)
        s.own = own.all(in: self.config, names: called)
        if !byExits { s.exits = self.config.exitsOnly() }
        s.base = doc
        s.local = SyncLocal(result, byExits: byExits)
        s.local.leaveUnsaid(doc, of: whole)
        s.vault = vault?.done ?? state.vault
        done = s

        // Only now what is kept here: the state is about the rest.
        let renames = theirs == nil ? [[:], [:], [:]] : [\SyncDoc.folders, \.lists, \.mitmLists].map { doc.renamed($0, since: mine) }
        self.config = try here.joined(self.config, names: renames, newID: newID)
        notices += here.notices
        if let d = settings.defaultProfile, self.config.defaultProfile == d { notices.removeAll { if case .defaultProfileDeleted = $0 { true } else { false } } }
        let keeps: Bool? = self.config.keepsSomething ? true : nil
        (pulled.here, pulled.keeps, pulled.held, pulled.lent) = (here.items, keeps, held, here.lent)
        (done.here, done.keeps, done.held, done.lent) = (here.items, keeps, held, here.lent)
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
