import Foundation

// A device can keep to itself which policies are on: their own switches, those
// of their folders, and which policies each profile runs. The document knows
// nothing of that: to it, such a device changed no switch.

/// A switch that is not the same here and in iCloud.
public struct SwitchChange: Hashable, Identifiable, Sendable {
    public let id: String
    /// Of a policy or a folder.
    public let name: String
    public let isFolder: Bool
    /// What it becomes here.
    public let on: Bool
    /// The profile it is switched in; nil: where none runs, or a folder.
    public let profile: String?
}

extension ClientConfig {
    /// The policies (uids) that are on in each profile (its uid).
    var runsInProfiles: [String: Set<String>] {
        let uids = Dictionary(policies.compactMap { p in p.uid.map { (p.id, $0) } }, uniquingKeysWith: { a, _ in a })
        return Dictionary(profiles.compactMap { p in p.uid.map { ($0, Set(p.policies.compactMap { uids[$0] })) } }, uniquingKeysWith: { a, _ in a })
    }

    /// With the switches as the document has them. What it does not know is
    /// off, and a profile it does not know runs what runs there: the others
    /// hear nothing of this device's switches.
    /// - Parameters:
    ///   - local: how `base` looked here.
    ///   - keeping: what the document does not know stays as it is here.
    func withSwitches(of theirs: SyncDoc?, base: SyncDoc?, local: SyncLocal, keeping: Bool) -> ClientConfig {
        var c = self
        let brought = FromRouters(self), now = SyncLocal(self, but: brought, byExits: (base ?? theirs)?.byExits == true)
        /// Its fields there, or at the last round when it was deleted since.
        func find(_ list: KeyPath<SyncDoc, [SyncFields]>, _ key: String) -> (String) -> SyncFields? {
            let there = theirs?[keyPath: list].byKey(key) ?? [:], was = base?[keyPath: list].byKey(key) ?? [:]
            return { there[$0] ?? was[$0] }
        }

        let policy = find(\.policies, "uid")
        for i in c.policies.indices where !brought.policies.contains(c.policies[i].id) {
            if let f = c.policies[i].uid.flatMap(policy) {
                c.policies[i].enabled = f["enabled"] == .bool(true)
            } else if !keeping {
                c.policies[i].enabled = false
            }
        }

        let folder = find(\.folders, "name")
        var old: [String: String] = [:]
        for (was, new) in now.asFolders.renamed(\.folders, since: local.asFolders) { old[new] = was }
        for i in c.folders.indices where !brought.folders.contains(c.folders[i].name) {
            let n = c.folders[i].name
            if let f = folder(n) ?? old[n].flatMap(folder) {
                c.folders[i].off = f["off"] == .bool(true) ? true : nil
            } else if !keeping {
                c.folders[i].off = nil
            }
        }

        let there = Set(theirs?.policies.keys("uid") ?? []), running = (theirs ?? base).map { $0.running(in: $0.defaultProfile) } ?? []
        let profile = theirs?.profiles.byKey("uid") ?? [:], was = base?.profiles.byKey("uid") ?? [:]
        for i in c.profiles.indices where !brought.profiles.contains(c.profiles[i].id) {
            let had = Set(c.profiles[i].policies), u = c.profiles[i].uid ?? ""
            let known = profile[u] != nil || was[u] != nil
            let on = Set((profile[u] ?? was[u])?.texts("policies") ?? []), before = Set((was[u] ?? profile[u])?.texts("policies") ?? [])
            c.profiles[i].policies = c.policies.filter { p in
                if brought.policies.contains(p.id) { return had.contains(p.id) }
                guard let uid = p.uid, policy(uid) != nil else { return keeping && had.contains(p.id) }
                if !known { return keeping ? had.contains(p.id) : running.contains(uid) }
                return (there.contains(uid) ? on : before).contains(uid)
            }.map(\.id)
        }
        return c
    }

    /// After a round: with the switches of `mine`, this device's settings
    /// before it, so that the policies it had run as they did. New ones are
    /// off, and a new profile runs what runs here without it, or at its
    /// router.
    /// - Parameter names: what a folder was called before.
    func keepingSwitches(of mine: ClientConfig, names: [OwnTunnels.Item: OwnTunnels.Item]) -> ClientConfig {
        var c = self
        let had = Dictionary(mine.policies.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), alive = Set(policies.map(\.id))
        for i in c.policies.indices { c.policies[i].enabled = had[c.policies[i].id]?.enabled ?? false }
        for i in c.folders.indices where c.folders[i].from == nil {
            var name = c.folders[i].name
            if case .folder(let old)? = names[.folder(name)] { name = old }
            c.folders[i].off = mine.folders.first { $0.name == name && $0.from == nil }?.off
        }
        let usual = mine.profiles.first { $0.id == mine.defaultProfile }?.policies ?? mine.policies.filter(\.enabled).map(\.id)
        for i in c.profiles.indices {
            let on = mine.profiles.first { $0.id == c.profiles[i].id }?.policies ?? c.profiles[i].routers.lazy.compactMap { mine.profile(linkedTo: $0) }.first?.policies ?? usual
            c.profiles[i].policies = on.filter(alive.contains)
        }
        // Another folder, or none, switches nothing either.
        let ran = Set(mine.policies.filter(mine.folderOn).map(\.id))
        for p in c.policies where ran.contains(p.id) && !c.folderOn(p) && c.runsSomewhere(p.id) {
            let closed = Set(c.folderChain(p.folder).map(\.name))
            for i in c.folders.indices where closed.contains(c.folders[i].name) { c.folders[i].off = nil }
        }
        for p in c.policies where had[p.id] != nil && !ran.contains(p.id) && c.folderOn(p) {
            c.setOn(false, policy: p.id, in: nil)
            for f in c.profiles { c.setOn(false, policy: p.id, in: f.id) }
        }
        return c
    }

    /// With the switches of `old` for what is only on this device.
    func keepingSwitchesHere(of old: ClientConfig) -> ClientConfig {
        guard old.keepsSomething else { return self }
        var c = self
        let mine = Set(old.policies.filter(old.isOnlyHere).map(\.id))
        for (i, p) in old.policies.enumerated() where mine.contains(p.id) { c.policies[i].enabled = p.enabled }
        for (i, f) in old.folders.enumerated() where old.isOnlyHere(f) { c.folders[i].off = f.off }
        for (i, p) in old.profiles.enumerated() {
            let all = p.onlyHere == true && p.from == nil, had = Set(p.policies), on = Set(c.profiles[i].policies)
            guard all || !mine.isEmpty else { continue }
            c.profiles[i].policies = all ? p.policies : policies.map(\.id).filter { mine.contains($0) ? had.contains($0) : on.contains($0) }
        }
        return c
    }

    private func runsSomewhere(_ id: Int) -> Bool {
        policies.contains { $0.id == id && $0.enabled } || profiles.contains { $0.policies.contains(id) }
    }

    /// The uids of the policies that are on, or are in some profile.
    var uidsOn: Set<String> { Set(policies.filter { runsSomewhere($0.id) }.compactMap(\.uid)) }

    /// The switches that are not as in `new`, which has the same policies.
    func switchChanges(to new: ClientConfig) -> [SwitchChange] {
        var out: [SwitchChange] = []
        for (a, b) in zip(folders, new.folders) where (a.off == true) != (b.off == true) {
            out.append(SwitchChange(id: "folder/" + a.name, name: a.name, isFolder: true, on: b.off != true, profile: nil))
        }
        for profile in [nil] + profiles.map(Optional.some) {
            for p in policies {
                let on = new.isOn(p.id, in: profile?.id)
                if on != isOn(p.id, in: profile?.id) { out.append(SwitchChange(id: "\(profile?.id ?? 0)/\(p.id)", name: p.name, isFolder: false, on: on, profile: profile?.name)) }
            }
        }
        return out
    }
}

extension SyncLocal {
    /// What tells of a folder that got another name. Its switch does not: here
    /// it can be another one.
    fileprivate var asFolders: SyncDoc {
        var d = SyncDoc()
        (d.folders, d.policies) = (folders.map { $0.without(["off"]) }, policies)
        return d
    }
}
