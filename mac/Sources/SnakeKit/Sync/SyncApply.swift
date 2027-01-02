import Foundation

extension SyncRound {
    /// The document as this device's settings: its tunnels in place of the
    /// document's, with those that only this device has, and what it lacks
    /// said in `missing`.
    /// - Parameter names: what an item is called in `config`, when that is
    ///   something else.
    /// - Parameter accepts: MITM rules that would wait for the person are used.
    static func applied(_ doc: SyncDoc, to config: ClientConfig, links: [String: String], own mine: OwnTunnels,
                        taken: TakenIDs = TakenIDs(), names: [OwnTunnels.Item: OwnTunnels.Item] = [:], accepts: Bool = false) throws -> ClientConfig {
        var c = config
        c.renameRoutersFolders(but: Set(doc.folders.compactMap { $0.text("name") }))
        c.renameRoutersLists(but: Set(doc.lists.compactMap { $0.text("name") }))
        /// As before, with these names.
        var was = config
        was.ruleLists = c.ruleLists
        let brought = FromRouters(c)
        let tunnels = Set(c.tunnels.map(\.id)), routers = Set(c.routers.map(\.key))

        /// What each uses here now.
        var uses: [OwnTunnels.Item: (tunnels: [String], missing: [Missing])] = [:]
        for p in c.policies { if let u = p.uid { uses[.policy(u)] = (p.tunnels, p.missing ?? []) } }
        for f in c.folders { uses[.folder(f.name)] = (f.tunnels ?? [], f.missing ?? []) }
        for e in c.exits { if let u = e.uid { uses[.exit(u)] = (e.tunnels, e.missing ?? []) } }
        if c.global != nil || !mine.first { uses[.global] = (c.global?.tunnels ?? [], c.global?.missing ?? []) }

        /// An exit, policy, folder or the global settings in this device's words.
        func here(_ fields: SyncFields, _ item: OwnTunnels.Item) -> SyncFields {
            var f = fields, own: [String] = [], missing: [Missing] = []
            for ref in fields.texts("tunnels") {
                if let id = links[ref], tunnels.contains(id) {
                    if !own.contains(id) { own.append(id) }
                } else {
                    let t = doc.tunnels[ref]
                    missing.append(Missing(kind: Missing.tunnel, id: ref, name: t?.name.isEmpty == false ? t?.name : ref, type: t?.type))
                }
            }
            let now = uses[names[item] ?? item]
            own = mine.joined(own, now?.tunnels ?? []) { tunnels.contains($0) && mine.has($0, in: item, was: names[item]) }
            // Others use their own there. Without any here it is blocked,
            // unless this device had none on purpose. Where each chooses for
            // itself, it waits on, whatever the others do.
            let used = !fields.texts(OwnTunnels.field).isEmpty
            let waits = now?.missing.contains { $0.kind == Missing.tunnel } ?? false
            if own.isEmpty, missing.isEmpty, used && (now.map { !$0.tunnels.isEmpty } ?? true) || waits && (used || mine.apart.contains(item)) {
                missing.append(.elsewhere)
            }
            (f[OwnTunnels.field], f[OwnTunnels.apart]) = (nil, nil)
            f.set("tunnels", own)
            if var places = f["at_routers"]?.fields {
                places = places.filter { routers.contains($0.key) }
                f["at_routers"] = places.isEmpty ? nil : .object(places)
            }
            var seen = Set<String>()
            for key in f.routersNamed where !routers.contains(key) && seen.insert(key).inserted {
                missing.append(Missing(kind: Missing.router, id: key, name: doc.routers[key].flatMap { $0.isEmpty ? nil : $0 } ?? RouterLink.fingerprint(of: key) ?? key))
            }
            f["missing"] = missing.isEmpty ? nil : .array(missing.map { .object(SyncFields(of: $0)) })
            return f
        }

        /// One left out could send traffic past a policy, so all or nothing.
        func read<T: Decodable>(_ f: SyncFields, _ type: T.Type) throws -> T {
            do { return try f.decoded(type) } catch { throw SyncError.unreadable }
        }

        let byExits = doc.byExits
        if !byExits {
            let global = try read(here(doc.global, .global), PolicySettings.self)
            c.global = global.isEmpty ? nil : global
        }
        if byExits { try (doc.dns ?? [:]).putDNS(in: &c) }
        let exits = byExits ? try Self.exits(doc, in: c, taken: taken.exits, here: here) : (c.exits, [:])
        /// What the document says of a policy's exit, here. One it does not
        /// explain lets nothing out.
        func exit(_ ref: String?) -> String { ref.flatMap { exits.ids[$0] } ?? Exit.blockID }

        // Folders and lists: what a router brought stays.
        var folders = try doc.folders.map { f in
            let name = f.text("name") ?? ""
            guard byExits else { return try read(here(f, .folder(name)), Folder.self) }
            // What exits replace is this device's: older programs read it.
            var new = try read(f, Folder.self), old = name
            if case .folder(let was)? = names[.folder(name)] { old = was }
            if let was = c.folders.first(where: { $0.name == old && $0.from == nil }) {
                (new.tunnels, new.killSwitch, new.leak, new.missing) = (was.tunnels, was.killSwitch, was.leak, was.missing)
            }
            return new
        }
        // The copies of policies that waited, made of a clash, wait too.
        let waited = Set(config.policies.filter { $0.mitmHeld == true }.compactMap(\.uid))
        func hasWaited(_ uid: String?) -> Bool {
            guard let uid else { return false }
            if case .policy(let of)? = names[.policy(uid)], waited.contains(of) { return true }
            return waited.contains(uid)
        }
        let names = Set(folders.map(\.name))
        folders += c.folders.filter { !names.contains($0.name) && brought.folders.contains($0.name) }
        c.ruleLists = try doc.lists.map { try read($0, RuleList.self) }.filter { !brought.lists.contains($0.name) }
            + c.ruleLists.filter { brought.lists.contains($0.name) }
        let renamed = Self.renamed(config.mitmLists, in: doc)
        // Lists with other lines now while a version waited here, or with the
        // version that was turned down here: their policies ask.
        var undecided = Set<String>()
        c.mitmLists = try doc.mitmLists.map { f in
            var l = try read(f.without(["waiting", "skipped"]), MITMList.self)
            // Another device may have said yes to what waits here.
            let old = renamed.first { $0.value == l.name }?.key ?? l.name
            if let was = config.mitmLists.first(where: { $0.name == old }), l.isUndecided(after: was) { undecided.insert(l.name) }
            if let was = config.mitmLists.first(where: { $0.name == old && $0.source == l.source }) {
                l.skipped = was.skipped
                if let waiting = was.waiting { l.offer(waiting) }
            }
            return l
        }
        // A followed policy is on this device alone, but its MITM tab can use
        // the lists: iCloud says nothing about it.
        for i in c.policies.indices where brought.policies.contains(c.policies[i].id) && !c.policies[i].mitmLists.isEmpty {
            let old = c.policies[i]
            for (k, name) in old.mitmLists.enumerated() {
                if let new = renamed[name] {
                    c.policies[i].mitmLists[k] = new
                } else if !c.mitmLists.contains(where: { $0.name == name }), var gone = config.mitmLists.first(where: { $0.name == name }) {
                    // Deleted elsewhere, but in use here: it stays, for this
                    // device.
                    gone.onlyHere = true
                    c.mitmLists.append(gone)
                }
            }
            if c.opensMore(c.policies[i], than: old, in: was) { c.policies[i].mitmHeld = true }
            if accepts, old.mitmHeld != true, undecided.isDisjoint(with: c.policies[i].mitmLists) { c.policies[i].useMITM() }
            if c.policies[i].mitmHeld == true { c.policies[i] = c.goingOn(c.policies[i], from: old, in: was) }
        }
        c.extensions = try doc.extensions.map { f in
            var f = f
            // What is empty is left out there.
            if f["code"] == nil { f["code"] = .string("") }
            // Only a router's has it, and none of those is in iCloud.
            f["from"] = nil
            return try read(f, ExtensionCode.self)
        }

        // Policies keep their number here, and the places among those of a router.
        let before = Dictionary(c.policies.compactMap { p in p.uid.map { ($0, p) } }, uniquingKeysWith: { a, _ in a })
        let ids = Dictionary(c.policies.compactMap { p in p.uid.map { ($0, p.id) } }, uniquingKeysWith: { a, _ in a })
        var next = max(c.nextPolicyID, taken.policy + 1)
        var list = try doc.policies.map { f -> Policy in
            let said = f
            var f = byExits ? f.without(SyncFields.older.union(["exits"])) : here(f, .policy(f.text("uid") ?? ""))
            let id = f.text("uid").flatMap { ids[$0] } ?? next
            f["id"] = .int(Int64(id))
            if f["enabled"] == nil { f["enabled"] = .bool(false) }
            if f["name"] == nil { f["name"] = .string("") }
            f["mitm_held"] = nil
            f["mitm_agreed"] = nil
            f["exit"] = nil
            var p = try read(f, Policy.self)
            // What it opens here now changes only when the person says so.
            let old = f.text("uid").flatMap { before[$0] }
            p.exit = byExits ? exit(said.text("exit")) : old?.exit
            if byExits, let old { p = p.withOlder(of: old) }
            if c.needsYes(p, after: old, in: config) { p.mitmHeld = true }
            // The person said yes to all that comes in. What waited before that
            // goes on waiting.
            if accepts, !hasWaited(p.uid), undecided.isDisjoint(with: p.mitmLists) { p.useMITM() }
            // What was agreed to before is used until then.
            if p.mitmHeld == true { p = c.goingOn(p, from: old, in: config) }
            if id == next { next += 1 }
            return p
        }[...]
        var policies: [Policy] = []
        for p in c.policies {
            if brought.policies.contains(p.id) { policies.append(p) } else if let q = list.popFirst() { policies.append(q) }
        }
        c.policies = policies + list

        // A router's extension stays, under a new name where the person has
        // one of its name now, also in the router's rules. The core finds it by
        // its mark.
        let theirs = config.extensions.filter { $0.from != nil }
        func isTaken(_ x: ExtensionCode) -> Bool { c.extensions.contains { $0.name.extensionKey == x.name.extensionKey } }
        let clash = theirs.filter(isTaken)
        c.extensions += theirs.filter { !isTaken($0) }
        for var x in clash {
            let old = x.name
            x.name = c.freeExtension(x.from?.name ?? old)
            for i in c.policies.indices where c.policies[i].from?.router == x.from?.router {
                let p = c.policies[i]
                if Hiss.isHiss(p.domains) {
                    guard !Hiss.asks(p.domains, extension: old) else { throw SyncError.extensionNamedAlike(policy: p.name, name: x.from?.name ?? old) }
                    continue
                }
                c.policies[i].domains = ClientConfig.rules(c.policies[i].domains, asking: old, now: x.name)
            }
            c.extensions.append(x)
        }
        guard c.extensions.count <= ExtensionCode.mostOfThem, c.extensions.reduce(0, { $0 + $1.code.utf8.count }) <= ExtensionCode.mostTogether else {
            throw SyncError.extensionsTooLarge
        }
        c.folders = folders
        c.groupFolders()

        // Profiles, with the switches of a router's policies as they are.
        let numbers = Dictionary(c.policies.compactMap { p in p.uid.map { ($0, p.id) } }, uniquingKeysWith: { a, _ in a })
        let had = c.profiles
        var nextProfile = max(had.map(\.id).max() ?? 0, taken.profile) + 1
        var profiles: [Profile] = []
        for f in doc.profiles {
            guard let uid = f.text("uid") else { continue }
            let old = had.first { $0.uid == uid }
            var p = f
            p["id"] = .int(Int64(old?.id ?? nextProfile))
            p["policies"] = nil
            if p["name"] == nil { p["name"] = .string("") }
            var q = try read(p, Profile.self)
            if old == nil { nextProfile += 1 }
            (q.exits, q.beside) = (old?.exits, old?.beside)
            q.routers = f.texts("routers").filter(routers.contains)
            q.policies = f.texts("policies").compactMap { numbers[$0] } + (old?.policies.filter(brought.policies.contains) ?? [])
            profiles.append(q)
        }
        let routersProfiles = had.filter { brought.profiles.contains($0.id) }
        let theirLinks = Set(profiles.flatMap(\.routers))
        if byExits {
            let there = doc.policies.byKey("uid")
            c.exits = exits.exits
            c.useExits = true
            for i in profiles.indices {
                profiles[i].exits = nil
                for p in c.policies where !brought.policies.contains(p.id) {
                    guard let ref = there[p.uid ?? ""]?["exits"]?.fields?.text(profiles[i].uid ?? "") else { continue }
                    let id = exit(ref)
                    if id != p.exit { profiles[i].setExit(id, policy: p.id) }
                }
            }
        }
        let alive = Set(c.exits.map(\.id) + [Exit.directID, Exit.blockID])
        var called = Set(profiles.map { Tunnel.nameKey($0.name) })
        c.profiles = profiles + routersProfiles.map { p in
            var p = p
            // It gives way to one of this name that came from another device:
            // the helper refuses two.
            let name = p.name
            var n = 1
            while !called.insert(Tunnel.nameKey(p.name)).inserted {
                n += 1
                p.name = "\(name) \(n)"
            }
            p.routers.removeAll(where: theirLinks.contains)
            // A router's profile is this device's, but its exits are shared.
            if byExits { p.exits = p.exits?.mapValues { alive.contains($0) ? $0 : Exit.blockID } }
            return p
        }
        if byExits {
            // Each device has its own. A new one starts with the document's.
            let new = mine.new && config.defaultProfile == nil && !had.contains { !brought.profiles.contains($0.id) }
            if new { c.defaultProfile = profiles.first { $0.uid == doc.defaultProfile }?.id }
            if !c.profiles.contains(where: { $0.id == c.defaultProfile }) { c.defaultProfile = nil }
        } else if !routersProfiles.contains(where: { $0.id == c.defaultProfile }) {
            c.defaultProfile = c.profiles.first { $0.uid != nil && $0.uid == doc.defaultProfile }?.id
        }
        if !c.profiles.contains(where: { $0.id == c.profilePick }) { c.profilePick = nil }

        if byExits { return c }

        // A policy that names no way this device can use, such as one that
        // only a router's policy carries, on a device that works alone.
        for i in c.policies.indices where !brought.policies.contains(c.policies[i].id) {
            let p = c.policies[i], uses = c.effective(p)
            guard (uses.missing ?? []).isEmpty else { continue }
            let old = before[p.uid ?? ""]
            if uses.tunnels.isEmpty && c.lacksWay(p) && (p.awayAction == .tunnel || !config.wentTheSame(old, as: p))
                || c.staysBlocked(p, after: old)
            {
                c.policies[i].missing = [Missing(kind: Missing.choice)]
            }
        }
        c.dropExits(changedSince: config)
        return c
    }
}

extension ClientConfig {
    /// It hands traffic to a saved router that no tunnel of this device ends
    /// at, and has no tunnel of its own: the traffic would go out directly.
    /// On that router's own network the way is the router's.
    func handsToNoTunnel(_ p: Policy) -> Bool {
        let ids = Set(tunnels.map(\.id))
        let places = [Place(action: p.awayAction, via: p.via), p.otherRouters ?? Place()] + (p.atRouters ?? [:]).filter { $0.value.via != $0.key }.values
        return p.viaFallback != "block" && places.contains { pl in
            pl.kind == .via && !(savedRouter(key: pl.via ?? "")?.tunnel.map(ids.contains) ?? false)
        }
    }

    /// It was blocked for want of a way and still has none: a tunnel of its
    /// own that is switched off carries nothing, and the traffic would go out
    /// directly.
    func staysBlocked(_ p: Policy, after old: Policy?) -> Bool {
        guard old?.missing?.contains(where: { $0.kind == Missing.choice }) == true, handsToNoTunnel(p) else { return false }
        return tunnels.filter(\.enabled).allSatisfy { !effective(p).tunnels.contains($0.id) }
    }

    /// It was here already, going where it goes now: that was chosen on this
    /// device.
    fileprivate func wentTheSame(_ old: Policy?, as p: Policy) -> Bool {
        guard let old else { return false }
        let uses = effective(old)
        guard uses.tunnels.isEmpty, (uses.missing ?? []).isEmpty else { return false }
        return old.awayAction == p.awayAction && old.via == p.via && old.viaFallback == p.viaFallback
            && old.atRouters == p.atRouters && old.otherRouters == p.otherRouters
    }
}

extension SyncRound {
    /// The MITM rule lists of this device that have another name in the
    /// document: their name is gone, and one that is new here has their
    /// address, or the same lines.
    static func renamed(_ lists: [MITMList], in doc: SyncDoc) -> [String: String] {
        let names = Set(doc.mitmLists.keys("name"))
        var new = doc.mitmLists.filter { f in !lists.contains { $0.name == f.text("name") } }
        var out: [String: String] = [:]
        for l in lists where !names.contains(l.name) {
            let i = l.source.flatMap { s in new.firstIndex { $0.text("source") == s } }
                ?? new.firstIndex { l.source == nil && $0.text("source") == nil && !l.lines.isEmpty && $0.texts("lines") == l.lines }
            if let i { out[l.name] = new.remove(at: i).text("name") }
        }
        return out
    }
}

extension ClientConfig {
    /// The MITM lines of `p` that only this device has now open or change
    /// something else because of what came from the other devices: the round
    /// did not see these lines.
    func opensMoreHere(_ p: Policy, after old: Policy, in config: ClientConfig) -> Bool {
        let mine = p.here.mitm
        guard !mine.isEmpty else { return false }
        // What waited is asked about again: the round decided without them.
        if old.mitmHeld == true { return true }
        return !Set(redirects(of: p)).isSubset(of: config.redirects(of: old))
            || !takesSame(p, as: old, in: config) && (p.takesNothing || !mine.allSatisfy(Policy.isPlain))
    }

    /// Whether the person has to agree to the MITM rules of `p`, which is of
    /// these settings, when it was `old` in `config`.
    func needsYes(_ p: Policy, after old: Policy?, in config: ClientConfig) -> Bool {
        let all = withListLines(p)
        let one = placesMITM(p)
        if p.hasMITMRules || one, old.map({ $0.mitmHeld == true || opensMore(p, than: $0, in: config) }) ?? true { return true }
        guard !all.mitm.isEmpty || one || p.mitmAuto else { return false }
        // Nor where a redirect: rule leads a site that it opens, or what
        // it opens by itself because of such a rule.
        let leads = Set(redirects(of: p)), led = Set(old.map { config.redirects(of: $0) } ?? [])
        if !leads.isSubset(of: led) { return true }
        return p.mitmAuto && !leads.isEmpty && (old?.mitmAuto != true || old?.mitmHeld == true)
    }
}
