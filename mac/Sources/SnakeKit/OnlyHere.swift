import Foundation

// What the person keeps on this device: whole things of the settings
// (`onlyHere`, and all that is in such a folder), or some lines of a policy
// (`rulesHere`). The sync leaves both out (Sync/SyncHere.swift). The marks are
// in the settings themselves (config.KeepOnlyHere in snake-core), so losing the
// sync's own file gives nothing away.

/// Something of the settings that can be kept on this device, named as all
/// devices name it.
public enum SyncedItem: Hashable, Codable, Sendable {
    /// By their uids.
    case policy(String), profile(String), exit(String)
    /// By their names.
    case folder(String), list(String), mitmList(String), script(String)
}

extension Policy { public var synced: SyncedItem? { uid.map(SyncedItem.policy) } }
extension Profile { public var synced: SyncedItem? { uid.map(SyncedItem.profile) } }
extension Exit { public var synced: SyncedItem? { uid.map(SyncedItem.exit) } }
extension Folder { public var synced: SyncedItem { .folder(name) } }
extension RuleList { public var synced: SyncedItem { .list(name) } }
extension MITMList { public var synced: SyncedItem { .mitmList(name) } }
extension ExtensionCode { public var synced: SyncedItem { .script(name.extensionKey) } }

/// The lines of a policy that are only this device's. Each is in the policy's
/// own list of that name too, which is what counts (config.RulesHere). In
/// `domains`, a rule with several lines is one text (RuleLines).
public struct RulesHere: Codable, Equatable, Sendable {
    @NullAsEmpty public var domains: [String] = []
    @NullAsEmpty public var asns: [Int] = []
    @NullAsEmpty public var cidrs: [String] = []
    @NullAsEmpty public var apps: [String] = []
    @NullAsEmpty public var excludeApps: [String] = []
    @NullAsEmpty public var mitm: [String] = []

    enum CodingKeys: String, CodingKey {
        case domains, asns, cidrs, apps, mitm
        case excludeApps = "exclude_apps"
    }

    public init() {}

    public var count: Int { domains.count + asns.count + cidrs.count + apps.count + excludeApps.count + mitm.count }
    public var isEmpty: Bool { count == 0 }

    var namesSites: Bool { !domains.isEmpty || !asns.isEmpty || !cidrs.isEmpty }
}

/// `all` parted in what is marked and the rest.
private func parted<T: Hashable>(_ marks: [T], _ all: [T]) -> (here: [T], rest: [T]) {
    guard !marks.isEmpty else { return ([], all) }
    let on = Set(marks)
    return (all.filter(on.contains), all.filter { !on.contains($0) })
}

/// The same for lines for sites, where one rule can have several.
private func partedRules(_ marks: [String], _ lines: [String]) -> (here: [String], rest: [String]) {
    guard !marks.isEmpty else { return ([], lines) }
    let p = parted(marks, RuleLines.grouped(lines))
    return (p.here, RuleLines.lines(p.rest))
}

extension Policy {
    /// The lines kept here that it still has.
    public var here: RulesHere {
        guard let h = rulesHere else { return RulesHere() }
        var out = RulesHere()
        out.domains = partedRules(h.domains, domains).here
        out.asns = parted(h.asns, asns).here
        out.cidrs = parted(h.cidrs, cidrs).here
        out.apps = parted(h.apps, apps).here
        out.excludeApps = parted(h.excludeApps, excludeApps).here
        out.mitm = parted(h.mitm, mitm).here
        return out
    }

    /// The policy as the other devices have it.
    public var withoutHere: Policy {
        guard let h = rulesHere else { return self }
        var p = self
        p.rulesHere = nil
        p.domains = partedRules(h.domains, domains).rest
        p.asns = parted(h.asns, asns).rest
        p.cidrs = parted(h.cidrs, cidrs).rest
        p.apps = parted(h.apps, apps).rest
        p.excludeApps = parted(h.excludeApps, excludeApps).rest
        p.mitm = parted(h.mitm, mitm).rest
        if let a = mitmAgreed {
            p.mitmAgreed?.lines = parted(h.mitm, a.lines).rest
            p.mitmAgreed?.redirects = parted(RuleLines.lines(h.domains), a.redirects).rest
        }
        return p
    }

    /// As it came from the other devices, with the lines that `was` has here. In
    /// a MITM tab the first line that fits counts, and of the rules for sites
    /// the last one that does, so this device's win. A line that they have by
    /// now is everyone's.
    func adding(hereOf was: Policy) -> Policy {
        guard was.rulesHere != nil else { return self }
        let h = was.here, old = was.withoutHere
        var p = self, n = RulesHere()
        func add<T: Hashable>(_ list: WritableKeyPath<Policy, [T]>, _ mark: WritableKeyPath<RulesHere, [T]>, first: Bool = false, rules: ([T]) -> [T] = { $0 }, lines: ([T]) -> [T] = { $0 }) {
            let mine = h[keyPath: mark], theirs = self[keyPath: list]
            guard !mine.isEmpty else { return }
            // Nothing came: they stay where they are.
            if theirs == old[keyPath: list] {
                n[keyPath: mark] = mine
                p[keyPath: list] = was[keyPath: list]
                return
            }
            let has = Set(rules(theirs)), new = mine.filter { !has.contains($0) }
            n[keyPath: mark] = new
            p[keyPath: list] = first ? lines(new) + theirs : theirs + lines(new)
        }
        add(\.domains, \.domains, rules: RuleLines.grouped, lines: RuleLines.lines)
        add(\.asns, \.asns)
        add(\.cidrs, \.cidrs)
        add(\.apps, \.apps)
        add(\.excludeApps, \.excludeApps)
        add(\.mitm, \.mitm, first: true)
        p.rulesHere = n.isEmpty ? nil : n
        p.agreeHere()
        return p
    }

    /// While rules from elsewhere wait, the lines written here do not.
    mutating func agreeHere() {
        let h = here
        guard mitmHeld == true, !h.mitm.isEmpty || !h.domains.isEmpty && mitmAgreed != nil else { return }
        var a = mitmAgreed ?? MITMAgreed()
        a.lines = h.mitm.filter { !a.lines.contains($0) } + a.lines
        a.redirects += RuleLines.lines(h.domains).filter { ClientConfig.isRedirect($0) && !a.redirects.contains($0) }
        mitmAgreed = a
    }

    /// Without its lines of this device it would take more: every site of its
    /// apps, or these sites of every app.
    public enum Broader: Sendable { case allSites, allApps }

    public var broaderElsewhere: Broader? {
        let p = withoutHere
        func hasSites(_ p: Policy) -> Bool { !p.domains.isEmpty || !p.asns.isEmpty || !p.cidrs.isEmpty || !p.lists.isEmpty }
        if !apps.isEmpty, p.apps.isEmpty, allTraffic == true || hasSites(p) { return .allApps }
        if allTraffic != true, !p.apps.isEmpty, hasSites(self), !hasSites(p) { return .allSites }
        return nil
    }
}

extension ClientConfig {
    static func isRedirect(_ line: String) -> Bool {
        line.range(of: #"redirect\s*[:\[]"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    func has(_ item: SyncedItem) -> Bool { isOwn(item) }

    /// It is this device's own, not a router's.
    func isOwn(_ item: SyncedItem) -> Bool {
        switch item {
        case .policy(let u): policies.contains { $0.uid == u && $0.from == nil }
        case .folder(let n): folders.contains { $0.name == n && $0.from == nil }
        case .profile(let u): profiles.contains { $0.uid == u && $0.from == nil }
        case .exit(let u): exits.contains { $0.uid == u }
        case .list(let n): ruleLists.contains { $0.name == n && $0.from == nil }
        case .mitmList(let n): mitmLists.contains { $0.name == n }
        case .script(let n): extensions.contains { $0.name.extensionKey == n.extensionKey && $0.from == nil }
        }
    }

    /// It is kept here, by its own mark or its folder's.
    public func isOnlyHere(_ p: Policy) -> Bool { p.from == nil && (p.onlyHere == true || folderChain(p.folder).contains { $0.onlyHere == true && $0.from == nil }) }
    public func isOnlyHere(_ f: Folder) -> Bool { f.from == nil && folderChain(f.name).contains { $0.onlyHere == true } }

    public func isOnlyHere(_ item: SyncedItem) -> Bool {
        switch item {
        case .policy(let u): policies.first { $0.uid == u }.map(isOnlyHere) ?? false
        case .folder(let n): folders.first { $0.name == n }.map(isOnlyHere) ?? false
        case .profile(let u): profiles.contains { $0.uid == u && $0.onlyHere == true && $0.from == nil }
        case .exit(let u): exits.contains { $0.uid == u && $0.onlyHere == true }
        case .list(let n): ruleLists.contains { $0.name == n && $0.onlyHere == true && $0.from == nil }
        case .mitmList(let n): mitmLists.contains { $0.name == n && $0.onlyHere == true }
        case .script(let n): extensions.contains { $0.name.extensionKey == n.extensionKey && $0.onlyHere == true && $0.from == nil }
        }
    }

    /// What the screen calls it.
    public func name(of item: SyncedItem) -> String {
        switch item {
        case .policy(let u): policies.first { $0.uid == u }?.name ?? ""
        case .profile(let u): profiles.first { $0.uid == u }?.name ?? ""
        case .exit(let u): exits.first { $0.uid == u }?.name ?? ""
        case .folder(let n), .list(let n), .mitmList(let n), .script(let n): n
        }
    }

    /// Marks it, or takes the mark away. With a folder goes all that is in it.
    public mutating func setOnlyHere(_ item: SyncedItem, _ on: Bool) {
        let mark: Bool? = on ? true : nil
        switch item {
        case .policy(let u): for i in policies.indices where policies[i].uid == u { policies[i].onlyHere = mark }
        case .folder(let n):
            for i in policies.indices where folder(policies[i].folder, isIn: n) { policies[i].onlyHere = mark }
            for i in folders.indices.filter({ folder(folders[$0].name, isIn: n) }) { folders[i].onlyHere = mark }
        case .profile(let u): for i in profiles.indices where profiles[i].uid == u { profiles[i].onlyHere = mark }
        case .exit(let u): for i in exits.indices where exits[i].uid == u { exits[i].onlyHere = mark }
        case .list(let n): for i in ruleLists.indices where ruleLists[i].name == n { ruleLists[i].onlyHere = mark }
        case .mitmList(let n): for i in mitmLists.indices where mitmLists[i].name == n { mitmLists[i].onlyHere = mark }
        case .script(let n): for i in extensions.indices where extensions[i].name.extensionKey == n.extensionKey { extensions[i].onlyHere = mark }
        }
    }

    /// Takes the mark from a folder and from what is in it that the others have.
    /// The rest was never theirs, so it stays here.
    mutating func share(folder n: String, where there: (SyncedItem) -> Bool) {
        for i in policies.indices where folder(policies[i].folder, isIn: n) {
            if let u = policies[i].uid, there(.policy(u)) { policies[i].onlyHere = nil }
        }
        for i in folders.indices.filter({ folder(folders[$0].name, isIn: n) }) where folders[i].name == n || there(.folder(folders[i].name)) { folders[i].onlyHere = nil }
    }

    /// The item with all that is in it, when it is a folder.
    func within(_ item: SyncedItem) -> [SyncedItem] {
        guard case .folder(let n) = item else { return [item] }
        return folders.filter { folder($0.name, isIn: n) }.map { .folder($0.name) }
            + policies.compactMap { p in folder(p.folder, isIn: n) ? p.uid.map(SyncedItem.policy) : nil }
    }

    /// What is in a folder of this device has the mark itself, so that moving it
    /// out sends nothing to iCloud.
    mutating func markWithin() {
        guard folders.contains(where: { $0.onlyHere == true }) else { return }
        let own = Set(folders.filter { isOnlyHere($0) }.map(\.name))
        for i in folders.indices where own.contains(folders[i].name) { folders[i].onlyHere = true }
        for i in policies.indices where policies[i].from == nil && policies[i].folder.map(own.contains) == true { policies[i].onlyHere = true }
    }
}
