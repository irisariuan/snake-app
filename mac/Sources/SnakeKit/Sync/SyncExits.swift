import Foundation

// Exits in the document (format 9): each with its uid, and a policy names the
// one it has (`exit`) and those it has in profiles (`exits`, by the profile's
// uid). The older settings of policies, folders and the Default page are not
// there any more. "direct" and "block" are named as they are.
//
// A document from before has only the older settings. Such a one is synced in
// those words until this device and iCloud are the same, and then written anew
// (ExitsUpgrade).

extension SyncDoc {
    static let exitsFormat = 9

    var byExits: Bool { format >= Self.exitsFormat }

    /// What says which tunnels it shares: a policy, or since exits those.
    var choosers: [SyncFields] { byExits ? exits : policies }

    static func chooser(_ uid: String, byExits: Bool) -> OwnTunnels.Item { byExits ? .exit(uid) : .policy(uid) }

    /// Exits by which traffic goes out as it is, at least at one place.
    var directExits: Set<String> {
        Set(exits.filter { $0.text("kind") == Exit.Kind.direct.rawValue || $0.text("kind") == Exit.Kind.router.rawValue && $0.text("router_policy") == nil }.keys("uid"))
            .union([Exit.directID])
    }
}

extension SyncFields {
    /// Settings of a folder that exits replace.
    static let olderOfFolder: Set<String> = ["tunnels", "kill_switch", "leak", "missing", OwnTunnels.field]

    /// The exits a policy names.
    var exitsNamed: [String] { [text("exit")].compactMap { $0 } + (self["exits"]?.fields ?? [:]).values.compactMap(\.string) }

    /// An exit without this device's id for it, and as the helper keeps it:
    /// without what says nothing.
    init(exit e: Exit) {
        self = SyncFields(of: e).without(["id"])
        if self["kill_switch"] == .bool(false) { self["kill_switch"] = nil }
        for (key, usual) in ["kind": Exit.Kind.tunnels.rawValue, "fallback": "tunnels", "selection": "priority"] where text(key) == usual { self[key] = nil }
    }

    /// The policy with its exits as the document names them.
    /// - Parameter profiles: those whose exits are named.
    func naming(_ p: Policy, in c: ClientConfig, profiles: [Profile]) -> SyncFields {
        var f = without(Self.older.union(["exit", "exits", OwnTunnels.field, OwnTunnels.apart]))
        guard let own = c.exitRef(p.exit) else { return f }
        f["exit"] = .string(own)
        var other: SyncFields = [:]
        for prof in profiles {
            if let uid = prof.uid, let ref = c.exitRef(prof.exits?[String(p.id)]) { other[uid] = .string(ref) }
        }
        f["exits"] = other.isEmpty ? nil : .object(other)
        return f
    }
}

extension Exit {
    /// The name is made of a tunnel's: by the helper (all of them, with commas)
    /// or the app, with a number when it was taken.
    static func isNamed(_ name: String, after tunnels: [String]) -> Bool { rest(of: name, without: tunnels, all: false) }

    /// Made of these alone.
    static func isNamed(_ name: String, onlyAfter tunnels: [String]) -> Bool { rest(of: name, without: tunnels, all: true) }

    private static func rest(of name: String, without tunnels: [String], all: Bool) -> Bool {
        // A tunnel's own name can have commas: the longest ones first.
        let keys = Set(tunnels.map(Tunnel.nameKey)).filter { !$0.isEmpty }.map { ", \($0), " }.sorted { ($1.count, $0) < ($0.count, $1) }
        func test(_ name: String) -> Bool {
            var left = ", \(Tunnel.nameKey(name)), "
            for k in keys {
                while let r = left.range(of: k) {
                    if !all { return true }
                    left.replaceSubrange(r, with: ", ")
                }
            }
            return all && left == ", "
        }
        if test(name) { return true }
        guard let i = name.lastIndex(of: " "), Int(name[name.index(after: i)...]) != nil else { return false }
        return test(String(name[..<i]))
    }
}

extension ClientConfig {
    /// What the document calls an exit (its id here); nil: none.
    func exitRef(_ id: String?) -> String? {
        guard let id, !id.isEmpty else { return nil }
        if id == Exit.directID || id == Exit.blockID { return id }
        return exits.first { $0.id == id }?.uid
    }

    /// Nothing starts this profile but the person.
    func isByHand(_ p: Profile) -> Bool { p.id != defaultProfile && p.routers.isEmpty }
}

extension SyncRound {
    /// The exits of the document, and this device's ids for them.
    static func exits(_ doc: SyncDoc, in c: ClientConfig, taken others: Set<String> = [], here: (SyncFields, OwnTunnels.Item) -> SyncFields) throws -> (exits: [Exit], ids: [String: String]) {
        let had = Dictionary(c.exits.compactMap { e in e.uid.map { ($0, e) } }, uniquingKeysWith: { a, _ in a })
        // A router's profile is only here, and so is which exits it uses.
        let routers = Set(c.profiles.filter { $0.from != nil }.flatMap { ($0.exits ?? [:]).values })
        let used = Set(doc.policies.flatMap(\.exitsNamed)).union(c.exits.filter { routers.contains($0.id) }.compactMap(\.uid))
        var names = Set(doc.exits.keys("name").map(Tunnel.nameKey))
        var ids = [Exit.directID: Exit.directID, Exit.blockID: Exit.blockID], taken = Set(c.exits.map(\.id)).union(others), next = 1
        let exits = try doc.exits.map { f -> Exit in
            let uid = f.text("uid") ?? "", old = had[uid]
            var g = here(f, .exit(uid))
            while taken.contains("e\(next)") { next += 1 }
            let id = old?.id ?? "e\(next)"
            taken.insert(id)
            ids[uid] = id
            g["id"] = .string(id)
            if f.text("name") == nil {
                // Every device has its own name for it.
                let name = old?.name ?? tr("Exit")
                var free = name, n = 2
                while !names.insert(Tunnel.nameKey(free)).inserted { (free, n) = ("\(name) \(n)", n + 1) }
                g["name"] = .string(free)
            }
            guard var e = try? g.decoded(Exit.self) else { throw SyncError.unreadable }
            // One without a way here would send its traffic out directly.
            let way = c.way(of: e), open = c.tunnels.contains { $0.enabled && way.contains($0.id) }
            guard (e.missing ?? []).isEmpty, e.kind == .tunnels || e.kind == .router && !e.blocksOtherwise else { return e }
            let waited = old?.missing?.contains { $0.kind == Missing.choice } == true
            let same = old.map { $0.kind == e.kind && $0.router == e.router && $0.tunnels.isEmpty && $0.killSwitch == e.killSwitch && ($0.missing ?? []).isEmpty } ?? false
            if way.isEmpty && (e.kind == .tunnels ? used.contains(uid) : !same) || waited && !open { e.missing = [Missing(kind: Missing.choice)] }
            return e
        }
        return (exits, ids)
    }
}

/// From the older settings to exits: what this device and iCloud last had in
/// common, in the new words. What differs from that is a change, as always.
struct ExitsUpgrade {
    private(set) var config: ClientConfig
    private(set) var state: SyncState
    private(set) var theirs: SyncDoc?
    /// Exits of the document that stand for one of this device.
    private(set) var names: [OwnTunnels.Item: OwnTunnels.Item] = [:]
    private var was: ClientConfig
    /// What each policy (its uid) shared.
    private let older: [String: PolicyTunnels]
    /// The policies as the device wrote them that was first with exits.
    private var first: [String: SyncFields] = [:]

    init(_ config: ClientConfig, state: SyncState, theirs: SyncDoc?, newID: () -> String) {
        (self.config, self.state, self.theirs) = (config, state, theirs)
        older = state.base.map { $0.byExits ? [:] : $0.shares } ?? [:]
        was = state.exits ?? config.exitsOnly() ?? ClientConfig()
        if state.exits == nil { asBefore(config) } else if let before = state.exitsBefore { withoutUnsaid(before) }
        for i in was.exits.indices {
            was.exits[i].uid = config.exits.first { $0.id == was.exits[i].id }?.uid ?? was.exits[i].uid ?? newID()
        }
        if let theirs, theirs.byExits {
            pair(with: theirs)
            first = theirs.policies.byKey("uid")
        }
        if let base = state.base, !base.byExits { self.state.base = upgraded(base) }
        if let theirs, !theirs.byExits { self.theirs = upgraded(theirs) }
        local()
        (self.state.exits, self.state.exitsBefore) = (nil, nil)
    }

    /// Which exits there were nobody kept: an app from before them ran the last
    /// round. What the policies' older settings say since is a change.
    private mutating func asBefore(_ config: ClientConfig) {
        let now = SyncLocal(config).policies.byKey("uid")
        for old in state.local.policies {
            guard let new = now[old.text("uid") ?? ""], let p = was.policies.firstIndex(where: { $0.uid == old.text("uid") }) else { continue }
            let (from, to) = (old.text("action") ?? "tunnel", new.text("action") ?? "tunnel")
            if from != to {
                was.policies[p].exit = from == "direct" || from == "block" ? from : nil
                continue
            }
            guard let e = was.exits.firstIndex(where: { $0.id == was.policies[p].exit }) else { continue }
            if old["tunnels"] != new["tunnels"], new.texts("tunnels") == was.exits[e].tunnels { was.exits[e].tunnels = old.texts("tunnels") }
            if old["kill_switch"] != new["kill_switch"] { was.exits[e].killSwitch = old["kill_switch"] == .bool(true) }
            if old["leak"] != new["leak"] { was.exits[e].leak = try? old["leak"]?.fields?.decoded(Leak.self) }
            if old["expected_country"] != new["expected_country"] { was.exits[e].country = old.text("expected_country") }
            if old["selection"] != new["selection"] { was.exits[e].selection = old.text("selection") }
        }
    }

    /// Policies whose change is not in iCloud yet have the exits from before it.
    private mutating func withoutUnsaid(_ before: ClientConfig) {
        for i in was.policies.indices where was.policies[i].exit?.isEmpty != false {
            guard let old = before.policies.first(where: { $0.uid == was.policies[i].uid }) else { continue }
            was.policies[i].exit = old.exit
            for prof in before.profiles {
                if let k = was.profiles.firstIndex(where: { $0.id == prof.id }) { was.profiles[k].setExit(prof.exits?[String(old.id)], policy: was.policies[i].id) }
            }
            let used = Set([old.exit].compactMap { $0 } + before.profiles.compactMap { $0.exits?[String(old.id)] })
            for e in before.exits where used.contains(e.id) {
                if let k = was.exits.firstIndex(where: { $0.id == e.id }) { was.exits[k] = e } else { was.exits.append(e) }
            }
        }
    }

    /// The person's choices of what to share, made for policies: now for the
    /// exits those have. Where they differ, the one that shares least.
    func moved(_ shares: [String: PolicyTunnels]) -> [String: PolicyTunnels] {
        guard !shares.isEmpty else { return shares }
        var out = shares
        for e in config.exits {
            guard let uid = e.uid else { continue }
            let users = config.policies(usingExit: e.id).compactMap(\.uid)
            guard users.contains(where: { shares[$0] != nil }) else { continue }
            out[uid] = Self.least(users.map { shares[$0] ?? older[$0] ?? .saved })
        }
        return out
    }

    private static func least(_ all: some Collection<PolicyTunnels>) -> PolicyTunnels {
        all.contains(.own) ? .own : all.contains(.saved) || all.isEmpty ? .saved : .all
    }

    /// Another device was first, and each has made its own exits of the same
    /// settings: a policy says which ones are the same.
    private mutating func pair(with doc: SyncDoc) {
        var uids: [String: String] = [:], stands: [String: String] = [:]
        let builtIn: Set = [Exit.directID, Exit.blockID], there = Set(doc.exits.keys("uid"))
        func at(_ use: (_ mine: String, _ theirs: String) -> Void) {
            for f in doc.policies {
                guard let p = was.policies.first(where: { $0.uid == f.text("uid") }), let own = f.text("exit") else { continue }
                var uses = [(p.exit, own)]
                for prof in was.profiles where !was.isByHand(prof) {
                    uses.append((prof.exits?[String(p.id)] ?? p.exit, f["exits"]?.fields?.text(prof.uid ?? "") ?? own))
                }
                for (id, ref) in uses {
                    if let mine = was.exitRef(id), !builtIn.contains(mine), there.contains(ref) { use(mine, ref) }
                }
            }
        }
        at { mine, ref in if uids[mine] == nil, !uids.values.contains(ref) { uids[mine] = ref } }
        at { mine, ref in if !uids.values.contains(ref), stands[ref] == nil { stands[ref] = uids[mine] ?? mine } }
        for i in was.exits.indices { was.exits[i].uid = was.exits[i].uid.map { uids[$0] ?? $0 } }
        for i in config.exits.indices { config.exits[i].uid = config.exits[i].uid.map { uids[$0] ?? $0 } }
        for (ref, mine) in stands { names[.exit(ref)] = .exit(mine) }
    }

    /// Profiles whose exits the older settings told of.
    private var told: [Profile] { was.profiles.filter { $0.from == nil && !was.isByHand($0) } }

    private func policy(_ f: SyncFields) -> SyncFields {
        let p = was.policies.first { $0.uid == f.text("uid") } ?? Policy(id: -1, name: "")
        var g = f.naming(p, in: was, profiles: told)
        // The device that was first may lack the router of such a profile, and
        // then it could not say this: a word of this device, not one that is gone.
        if let there = first[f.text("uid") ?? ""], let other = g["exits"]?.fields {
            let known = other.filter { ($0.value.string) == (there["exits"]?.fields?.text($0.key) ?? there.text("exit")) }
            g["exits"] = known.isEmpty ? nil : .object(known)
        }
        return g
    }

    private func upgraded(_ doc: SyncDoc) -> SyncDoc {
        var d = doc
        d.format = SyncDoc.exitsFormat
        d.global = [:]
        d.folders = doc.folders.map { $0.without(SyncFields.olderOfFolder) }
        d.policies = doc.policies.map(policy)
        var users: [String: [SyncFields]] = [:]
        for (old, new) in zip(doc.policies, d.policies) { for ref in Set(new.exitsNamed) { users[ref, default: []].append(old) } }
        d.exits = was.exits.compactMap { e in e.uid.flatMap { users[$0] }.map { exit(e, of: $0, in: doc) } }
        return d
    }

    /// An exit with the tunnels as the policies that had it named them.
    private func exit(_ e: Exit, of users: [SyncFields], in doc: SyncDoc) -> SyncFields {
        var f = SyncFields(exit: e).without(["missing"])
        // Called after a tunnel: SyncExport says whether it may be named.
        if Exit.isNamed(e.name, after: config.tunnels.map(\.name)) { f["name"] = nil }
        /// What gives a policy its tunnels: itself, a folder or the Default page.
        let folders = doc.folders.byKey("name")
        let users = users.map { p -> SyncFields in
            func gives(_ f: SyncFields) -> Bool { !f.texts("tunnels").isEmpty || !f.texts(OwnTunnels.field).isEmpty }
            var from = p, seen = Set<String>(), next = p.text("folder")
            while !gives(from), let n = next, seen.insert(n).inserted, let f = folders[n] { (from, next) = (f, f.text("parent")) }
            if !gives(from) { from = doc.global }
            from.tunnelsShared = p.tunnelsShared
            return from
        }
        let named = users.flatMap { $0.texts("tunnels") }
        var refs: [String] = []
        for id in e.tunnels { refs += Set(named).filter { state.links[$0] == id && !refs.contains($0) }.sorted() }
        for m in e.missing ?? [] where m.kind == Missing.tunnel && !m.isElsewhere {
            if let ref = m.id, named.contains(ref), !refs.contains(ref) { refs.append(ref) }
        }
        // What is missing here has its place there.
        if let order = users.map({ $0.texts("tunnels") }).first(where: { Set(refs).isSubset(of: $0) }) { refs = order.filter(refs.contains) }
        f.set("tunnels", refs)
        f.set(OwnTunnels.field, Set(users.flatMap { $0.texts(OwnTunnels.field) }).sorted())
        f.tunnelsShared = Self.least(users.map(\.tunnelsShared))
        return f
    }

    private mutating func local() {
        let there = Set(state.base?.exits.keys("uid") ?? [])
        state.local.global = [:]
        state.local.folders = state.local.folders.map { $0.without(SyncFields.olderOfFolder) }
        state.local.policies = state.local.policies.map(policy)
        state.local.exits = was.exits.filter { $0.uid.map(there.contains) ?? false }.map(SyncFields.init(exit:))
        // Its own tunnels in a policy are its own in the exit.
        for e in was.exits {
            guard let uid = e.uid else { continue }
            let users = state.local.policies.filter { $0.exitsNamed.contains(uid) }.compactMap { $0.text("uid") }
            let own = users.reduce(into: Set<String>()) { $0.formUnion(state.own[.policy($1)] ?? []) }.intersection(e.tunnels)
            if !own.isEmpty { state.own[.exit(uid)] = own }
        }
    }
}
