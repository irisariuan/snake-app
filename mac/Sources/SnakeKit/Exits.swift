import Foundation

/// A named way out that policies share (snake-core config.Exit): which tunnels
/// or router, and how the traffic is protected. A policy says what it catches,
/// its exit where that goes, and a profile which exit a policy has while it
/// runs.
///
/// A policy with an exit takes nothing of its own older settings (action to
/// otherRouters, tunnels, killSwitch, country, selection, leak, missing), nor
/// of its folder's or the Default page's. The helper writes those itself, for
/// older programs and for iCloud.
public struct Exit: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case tunnels, router, direct, block }

    public var id: String
    public var name: String
    private var kindWord: String?
    /// With a router they are used while its tunnel cannot be.
    @NullAsEmpty public var tunnels: [String] = []
    /// As Policy.selection and Policy.country.
    public var selection: String?
    public var country: String?
    /// Blocks instead of going out directly.
    @MissingAsOff public var killSwitch: Bool = false
    public var leak: Leak?
    /// The saved router's key, its policy (nil: its own rules decide) and the
    /// tunnel picked in that.
    public var router: String?
    public var routerPolicy: String?
    public var routerTunnel: String?
    /// "block": not the tunnels while the router cannot be reached.
    public var fallback: String?
    public var missing: [Missing]?
    public var uid: String?
    /// Kept on this device (Sync/OnlyHere.swift).
    public var onlyHere: Bool?

    enum CodingKeys: String, CodingKey {
        case onlyHere = "only_here"
        case id, name, tunnels, selection, leak, router, fallback, missing, uid
        case kindWord = "kind"
        case country = "expected_country"
        case killSwitch = "kill_switch"
        case routerPolicy = "router_policy"
        case routerTunnel = "router_tunnel"
    }

    public init(id: String, name: String, kind: Kind = .tunnels) {
        self.id = id
        self.name = name
        self.kind = kind
    }

    public var kind: Kind {
        get { kindWord.flatMap(Kind.init(rawValue:)) ?? .tunnels }
        set { kindWord = newValue == .tunnels ? nil : newValue.rawValue }
    }

    /// The two that are always there and not in the settings.
    public static let directID = "direct", blockID = "block"
    public static var direct: Exit { Exit(id: directID, name: tr("Direct"), kind: .direct) }
    public static var block: Exit { Exit(id: blockID, name: tr("Block"), kind: .block) }

    public var isBuiltIn: Bool { id == Self.directID || id == Self.blockID }

    /// Nothing leaves without its way, by its settings. "Block" while the
    /// router cannot be reached means the kill switch too: on the router's own
    /// network only that counts.
    public var blocksOtherwise: Bool { killSwitch || kind == .router && fallback == "block" }

    /// The same, or as something it names is not on this device.
    public var holds: Bool { blocksOtherwise || !(missing ?? []).isEmpty }

    /// It goes by the order of its tunnels, not by what they measure.
    public var ordered: Bool { (selection ?? "").isEmpty || selection == "priority" }

    public var symbol: String {
        switch kind {
        case .tunnels: "lock.shield"
        case .router: "wifi.router"
        case .direct: "arrow.up.right"
        case .block: "nosign"
        }
    }

    // In the place of an exit's id, until the settings are saved
    // (ClientConfig.settleExits): one that is only this tunnel or router.
    public static func only(tunnel id: String) -> String { "tunnel:" + id }
    public static func only(router key: String) -> String { "router:" + key }

    /// The policy as this exit has it route.
    func give(_ policy: Policy) -> Policy {
        var p = policy
        (p.tunnels, p.selection, p.country, p.leak, p.missing) = (tunnels, selection, country, leak ?? Leak(), missing)
        p.killSwitch = holds
        (p.via, p.viaFallback, p.atRouters, p.routerPolicy, p.groupPolicies) = (nil, nil, nil, nil, nil)
        switch kind {
        case .tunnels: p.awayAction = .tunnel
        case .direct: (p.awayAction, p.killSwitch) = (.direct, true)
        case .block: p.awayAction = .block
        case .router:
            p.awayAction = .via
            (p.via, p.viaFallback) = (router, fallback)
            if let router {
                p.atRouters = [router: (routerPolicy ?? "").isEmpty ? Place(action: .routerDecides)
                    : Place(action: .routerPolicy, routerPolicy: routerPolicy, routerTunnel: routerTunnel)]
            }
        }
        p.otherRouters = Place(action: p.awayAction, via: p.via)
        return p
    }
}

extension ClientConfig {
    /// Where they are saved, with the revision they were made from.
    public var saveTarget: String {
        let said = [revision.map { "revision=" + pathSegment($0) }, synced ? "synced=1" : nil].compactMap(\.self)
        return "/v1/config" + (said.isEmpty ? "" : "?" + said.joined(separator: "&"))
    }

    /// These as they are sent. Whoever sends exits it knows says so, or the
    /// helper takes it for an older program and goes by the older settings:
    /// that is right for what iCloud changed, which has only those.
    public var asSent: ClientConfig {
        var c = self
        c.exitsKnown = useExits == true && !olderWords ? true : nil
        c.onlyHereKnown = true
        return c
    }

    // MARK: Reading

    /// The exit with this id, also the two built in ones, and one that is made
    /// only when the settings are saved.
    public func exit(_ id: String?) -> Exit? {
        guard let id, !id.isEmpty else { return nil }
        if id == Exit.directID { return .direct }
        if id == Exit.blockID { return .block }
        return exits.first { $0.id == id } ?? exitToMake(id)
    }

    /// The exit a policy has while a profile runs (nil: none does). nil: it
    /// goes by its own settings, as one followed from a router does.
    public func exitID(of p: Policy, in profile: Int?) -> String? {
        guard p.from == nil else { return nil }
        if let profile, let id = profiles.first(where: { $0.id == profile })?.exits?[String(p.id)], !id.isEmpty { return id }
        return p.exit?.isEmpty == false ? p.exit : nil
    }

    /// The policy as it routes while a profile runs.
    public func effective(_ p: Policy, in profile: Int?) -> Policy {
        guard let e = exit(exitID(of: p, in: profile)) else { return effective(p) }
        var q = e.give(p)
        if !folderOn(p) { q.enabled = false }
        q.leak = chosen(q.leak ?? Leak())
        return q
    }

    /// The same for each exit it has, where it is on. Never empty.
    public func ways(_ p: Policy) -> [Policy] {
        var seen: [String?] = [], out: [Policy] = []
        func add(_ profile: Int?) {
            let id = exitID(of: p, in: profile)
            if !seen.contains(id) {
                seen.append(id)
                out.append(effective(p, in: profile))
            }
        }
        if p.enabled { add(nil) }
        for prof in profiles where prof.policies.contains(p.id) { add(prof.id) }
        if out.isEmpty { add(nil) }
        return out
    }

    /// The policies that have this exit somewhere, on or not.
    public func policies(usingExit id: String) -> [Policy] {
        policies.filter { p in
            p.from == nil && (p.exit == id || profiles.contains { $0.exits?[String(p.id)] == id })
        }
    }

    /// Where an exit leads, in a few words.
    public func summary(of e: Exit, here: String) -> String {
        let named = e.tunnels.compactMap { id in tunnels.first { $0.id == id }?.name }
            + (e.missing ?? []).filter { $0.kind == Missing.tunnel }.map { tr("\($0.name ?? "") (not on \(here))") }
        let list = named.joined(separator: e.ordered ? tr(", then ") : ", ")
        switch e.kind {
        case .direct: return tr("Out as it is, without a tunnel")
        case .block: return e.killSwitch ? tr("Refused, also while Snake is paused") : tr("Refused")
        case .router:
            let name = savedRouter(key: e.router ?? "")?.title ?? e.missing?.first { $0.kind == Missing.router }?.name ?? tr("a router not saved here")
            let what = (e.routerPolicy ?? "").isEmpty ? tr("\(name), by its own rules") : tr("\(name), by its policy “\(e.routerPolicy ?? "")”")
            if e.fallback == "block" { return what + tr(", else blocked") }
            return list.isEmpty ? what : what + tr(", else ") + list
        case .tunnels: return list.isEmpty ? tr("No tunnel chosen yet") : list
        }
    }

    /// The same, with what happens while that cannot be used.
    public func detail(of e: Exit, here: String) -> String {
        var parts = [summary(of: e, here: here)]
        if let code = e.country { parts.append(tr("only in \(Country.name(code))")) }
        if e.kind == .tunnels || e.kind == .router { parts.append(e.holds ? tr("else blocked") : tr("else out directly")) }
        return parts.joined(separator: " · ")
    }

    // MARK: Choosing

    /// The saved tunnels and routers that no exit is about alone.
    public var tunnelsWithoutExit: [Tunnel] {
        tunnels.filter { t in !exits.contains { $0.kind == .tunnels && $0.tunnels == [t.id] } }
    }
    public var routersWithoutExit: [RouterLink] {
        routers.filter { r in !exits.contains { $0.kind == .router && $0.router == r.key } }
    }

    private func exitToMake(_ id: String) -> Exit? {
        if let t = tunnels.first(where: { Exit.only(tunnel: $0.id) == id }) {
            var e = newExit(named: t.name)
            e.id = id
            e.tunnels = [t.id]
            return e
        }
        if let r = routers.first(where: { Exit.only(router: $0.key) == id }) {
            var e = newExit(named: r.title)
            (e.id, e.kind, e.router) = (id, .router, r.key)
            return e
        }
        return nil
    }

    /// Makes the exits that were chosen by a tunnel or router alone.
    public mutating func settleExits() {
        func ids() -> [String] { policies.compactMap(\.exit) + profiles.flatMap { ($0.exits ?? [:]).values } }
        for tag in Set(ids()).sorted() {
            guard var e = exitToMake(tag) else { continue }
            if let same = exits.first(where: { $0.kind == e.kind && $0.tunnels == e.tunnels && $0.router == e.router && $0.killSwitch == e.killSwitch && (e.kind == .tunnels || ($0.routerPolicy ?? "").isEmpty) }) {
                e.id = same.id
            } else {
                e.id = nextExitID
                exits.append(e)
            }
            replaceExit(tag, by: e.id)
        }
    }

    private mutating func replaceExit(_ old: String, by new: String) {
        for i in policies.indices where policies[i].exit == old { policies[i].exit = new }
        for i in profiles.indices { profiles[i].exits = profiles[i].exits?.mapValues { $0 == old ? new : $0 } }
    }

    private var nextExitID: String {
        var n = 1
        while exits.contains(where: { $0.id == "e\(n)" }) { n += 1 }
        return "e\(n)"
    }

    /// Whether another exit has this name: the helper refuses two alike.
    public func exitNameTaken(_ name: String, except id: String? = nil) -> Bool {
        let key = Tunnel.nameKey(name)
        return exits.contains { $0.id != id && Tunnel.nameKey($0.name) == key }
    }

    /// A new exit, not saved yet. As a new policy was before: nothing leaves
    /// without its tunnel, encrypted DNS that would get around it is refused,
    /// and calls go the way of their site.
    public func newExit(named name: String = "") -> Exit {
        var free = name, n = 2
        while !name.isEmpty, exitNameTaken(free) { (free, n) = ("\(name) \(n)", n + 1) }
        var e = Exit(id: nextExitID, name: free)
        e.killSwitch = true
        e.leak = .usual
        return e
    }

    /// The exit a new policy starts with: the person's first one that lets
    /// nothing out without its tunnel, else a tunnel without an exit, else
    /// what there is. nil: there is none to choose yet.
    var usualExit: String? {
        let own = exits.filter { $0.kind == .tunnels && !$0.tunnels.isEmpty }
        return own.first(where: \.holds)?.id ?? tunnelsWithoutExit.first { $0.enabled }.map { Exit.only(tunnel: $0.id) } ?? own.first?.id
            ?? exits.first { $0.kind == .router }?.id ?? routers.first.map { Exit.only(router: $0.key) }
    }

    /// Gives a policy an exit in a profile (nil: while none runs, and in all
    /// profiles that say nothing else).
    public mutating func setExit(_ id: String, policy: Int, in profile: Int?) {
        guard let k = policies.firstIndex(where: { $0.id == policy && $0.from == nil }) else { return }
        guard let profile else { return policies[k].exit = id }
        guard let i = profiles.firstIndex(where: { $0.id == profile }) else { return }
        profiles[i].setExit(policies[k].exit == id ? nil : id, policy: policy)
    }

    /// Gives a policy its exits everywhere: its own, and those of the profiles
    /// that have another.
    public mutating func setExits(_ id: String?, in other: [Int: String], policy: Int) {
        guard let k = policies.firstIndex(where: { $0.id == policy && $0.from == nil }) else { return }
        policies[k].exit = id
        for i in profiles.indices {
            let own = other[profiles[i].id]
            profiles[i].setExit(own == id ? nil : own, policy: policy)
        }
    }

    // MARK: Changing

    /// Saves an exit, new or changed.
    public mutating func saveExit(_ exit: Exit) {
        var e = exit
        e.name = e.name.trimmingCharacters(in: .whitespaces)
        e.killSwitch = e.blocksOtherwise
        if e.kind != .router {
            (e.router, e.routerPolicy, e.routerTunnel, e.fallback) = (nil, nil, nil, nil)
            e.missing?.removeAll { $0.kind == Missing.router }
        }
        if e.kind == .direct || e.kind == .block { (e.tunnels, e.selection, e.country, e.missing) = ([], nil, nil, nil) }
        // What another device uses here was settled by choosing.
        if !e.tunnels.isEmpty { e.missing?.removeAll { $0.isElsewhere } }
        // It was blocked for want of a way: until it has one.
        let ends = savedRouter(key: e.router ?? "")?.tunnel.map { id in tunnels.contains { $0.id == id } } ?? false
        if !e.tunnels.isEmpty || e.kind == .router && (ends || e.fallback == "block") { e.missing?.removeAll { $0.kind == Missing.choice } }
        if e.missing?.isEmpty == true { e.missing = nil }
        if let i = exits.firstIndex(where: { $0.id == e.id }) { exits[i] = e } else { exits.append(e) }
    }

    /// Removes an exit; the policies that had it get another.
    public mutating func removeExit(id: String, for other: String) {
        replaceExit(id, by: other)
        exits.removeAll { $0.id == id }
        for i in profiles.indices {
            for (policy, exit) in profiles[i].exits ?? [:] where policies.first(where: { String($0.id) == policy })?.exit == exit {
                profiles[i].exits?[policy] = nil
            }
        }
    }

    /// Removes a policy with what the profiles say about it: the next new
    /// one may get its number.
    public mutating func removePolicy(id: Int) {
        policies.removeAll { $0.id == id }
        for i in profiles.indices {
            profiles[i].policies.removeAll { $0 == id }
            profiles[i].setExit(nil, policy: id)
        }
    }

    /// The tunnels an exit goes through: those tried for one connection.
    func way(of e: Exit) -> [String] {
        switch e.kind {
        case .tunnels: e.tunnels
        case .router: [savedRouter(key: e.router ?? "")?.tunnel].compactMap { $0 } + (e.fallback == "block" ? [] : e.tunnels)
        default: []
        }
    }

    /// The exits that keep a tunnel from being deleted: those that name it,
    /// and those left without any tunnel that is on when it goes. An exit that
    /// is only this tunnel and that no policy has goes with it.
    public func exits(keeping tunnel: String) -> [Exit] {
        let on = Set(tunnels.filter(\.enabled).map(\.id)).subtracting([tunnel])
        return exits.filter { e in
            let way = way(of: e)
            guard way.contains(tunnel), !goesWith(e, tunnel) else { return false }
            return e.tunnels.contains(tunnel) || on.isDisjoint(with: way)
        }
    }

    /// Something needs the tunnel: it is not deleted while the settings are
    /// only this device's.
    public func isKept(_ tunnel: String) -> Bool { !exits(keeping: tunnel).isEmpty || !policies(keeping: tunnel).names.isEmpty }

    /// What the exits that use a tunnel say to its deletion. nil: none does.
    /// - Parameter deletes: it goes all the same (the settings are synced).
    public func exitsText(deleting tunnel: String, deletes: Bool, here: String) -> String? {
        let kept = exits(keeping: tunnel)
        guard !kept.isEmpty else { return nil }
        let names = kept.map { "“\($0.name)”" }.formatted(.list(type: .and))
        if deletes { return tr("These exits lose it: \(names). One without another way blocks its traffic on \(here) until you choose one.") }
        return kept.allSatisfy { $0.tunnels.contains(tunnel) }
            ? tr("These exits still go through it: \(names). Take it out of them first.")
            : tr("These exits still go through it, some by way of a saved router: \(names). Give them another way first.")
    }

    private func goesWith(_ e: Exit, _ tunnel: String) -> Bool {
        e.kind == .tunnels && e.tunnels == [tunnel] && policies(usingExit: e.id).isEmpty
    }

    mutating func takeFromExits(tunnel id: String, leaving missing: ((OwnTunnels.Item) -> Missing)?) {
        exits = exits.filter { !goesWith($0, id) }
        for i in exits.indices {
            let named = exits[i].tunnels.contains(id)
            guard named || way(of: exits[i]).contains(id) else { continue }
            exits[i].tunnels.removeAll { $0 == id }
            guard let missing else { continue }
            // One that reached its router through it has no other way, and
            // would go out directly.
            let left = named ? missing(.exit(exits[i].uid ?? "")) : Missing(kind: Missing.choice)
            let stranded = exits[i].fallback != "block" && !way(of: exits[i]).contains { $0 != id }
            if (named || stranded), exits[i].missing?.contains(left) != true { exits[i].missing = (exits[i].missing ?? []) + [left] }
        }
    }

    /// What went to the router uses the exit's tunnels now; without any it is
    /// blocked if it was not to leave without one, else it goes out directly,
    /// as it did while the router could not be reached.
    mutating func takeFromExits(router key: String) {
        for e in exits where e.kind == .router && e.router == key {
            // One that waits for something is blocked now, and stays so.
            let strict = e.holds
            if e.tunnels.isEmpty && (e.missing ?? []).allSatisfy({ $0.kind != Missing.tunnel }) || policies(usingExit: e.id).isEmpty {
                removeExit(id: e.id, for: strict ? Exit.blockID : Exit.directID)
            } else if let i = exits.firstIndex(where: { $0.id == e.id }) {
                exits[i].kind = .tunnels
                (exits[i].router, exits[i].routerPolicy, exits[i].routerTunnel, exits[i].fallback) = (nil, nil, nil, nil)
                exits[i].missing?.removeAll { $0.kind == Missing.router }
                if exits[i].missing?.isEmpty == true { exits[i].missing = nil }
                // What is still missing blocks already, only here.
                exits[i].killSwitch = e.blocksOtherwise || strict && exits[i].missing == nil
            }
        }
    }
}

extension Profile {
    /// What a policy does in it. nil: off; "": on, through the exit it had.
    public mutating func setWay(_ exit: String?, of p: Policy) {
        let has = policies.contains(p.id)
        guard let exit else { return policies.removeAll { $0 == p.id } }
        if !has { policies.append(p.id) }
        if !exit.isEmpty { setExit(exit == p.exit ? nil : exit, policy: p.id) }
    }

    mutating func setExit(_ id: String?, policy: Int) {
        guard id != nil || exits != nil else { return }
        var map = exits ?? [:]
        map[String(policy)] = id
        exits = map.isEmpty ? nil : map
    }
}

/// Where a policy is on, and which exit it has there, while its editor is
/// open: Policy.enabled and Policy.exit are for while no profile runs.
public struct PolicyExits: Equatable, Sendable {
    /// The profiles it is in.
    public var profiles: Set<Int>
    /// Those there were when this was read (meet).
    private(set) var known: Set<Int>
    /// Those where it has another exit than its own.
    public var other: [Int: String] = [:]

    public init(_ p: Policy, in c: ClientConfig, profiles: Set<Int>? = nil) {
        self.profiles = profiles ?? c.profiles(using: p.id)
        known = Set(c.profiles.map(\.id))
        for prof in c.profiles {
            if let id = prof.exits?[String(p.id)], !id.isEmpty { other[prof.id] = id }
        }
    }

    /// Takes in what came since: the profiles, and the exits that were made of
    /// the policy's settings while it had none here.
    public mutating func meet(_ c: ClientConfig, _ p: inout Policy) {
        let new = c.profiles.filter { !known.contains($0.id) }
        guard !new.isEmpty || p.exit?.isEmpty != false else { return }
        let now = c.policies.first { $0.id == p.id }
        // Exits still to be made: its own in the new profiles come with them.
        let waits = c.useExits == true && now != nil && now?.from == nil && now?.exit?.isEmpty != false
        if !waits { known.formUnion(new.map(\.id)) }
        guard let now else { return }
        for prof in new where prof.policies.contains(p.id) { profiles.insert(prof.id) }
        guard p.from == nil, let own = now.exit, !own.isEmpty else { return }
        let unread = p.exit?.isEmpty != false
        if unread { p.exit = own }
        for prof in unread ? c.profiles : new {
            // On by its own exit, it goes on that way.
            other[prof.id] = prof.exits?[String(p.id)] ?? (prof.policies.contains(p.id) ? own : nil)
        }
        other = other.filter { $0.value != p.exit }
    }

    public func isOn(_ p: Policy, in profile: Int?) -> Bool { profile.map(profiles.contains) ?? p.enabled }

    public func exit(_ p: Policy, in profile: Int?) -> String? { profile.flatMap { other[$0] } ?? p.exit }

    /// The one exit it has wherever it is on; nil: several, or none yet.
    public func single(_ p: Policy) -> String? {
        let all = Set(profiles.map { exit(p, in: $0) } + (p.enabled || profiles.isEmpty ? [p.exit] : []))
        return all.count == 1 ? all.first?.flatMap { $0.isEmpty ? nil : $0 } : nil
    }

    public mutating func setOn(_ on: Bool, _ p: inout Policy, in profile: Int?) {
        guard let profile else { return p.enabled = on }
        // Chosen here, whenever the profile came.
        known.insert(profile)
        if on { profiles.insert(profile) } else { profiles.remove(profile) }
    }

    /// On, through this exit.
    public mutating func set(_ id: String, _ p: inout Policy, in profile: Int?) {
        setOn(true, &p, in: profile)
        if let profile, p.exit?.isEmpty == false {
            other[profile] = id
        } else {
            // What the profiles do stays as it was.
            if let old = p.exit, !old.isEmpty { for prof in profiles where other[prof] == nil { other[prof] = old } }
            p.exit = id
        }
        other = other.filter { $0.value != p.exit }
    }

    /// The same everywhere.
    public mutating func setAll(_ id: String, _ p: inout Policy) {
        p.exit = id
        other = [:]
        known.formUnion(profiles)
    }
}

extension ClientConfig {
    /// Saves where a policy is on and its exits; its own is in the policy.
    public mutating func apply(_ way: PolicyExits, to policy: Int) {
        setProfiles(way.profiles, for: policy)
        setExits(policies.first { $0.id == policy }?.exit, in: way.other, policy: policy)
    }

    /// The settings go by exits, and the helper has made them.
    public var hasExits: Bool { useExits == true && policies.allSatisfy { $0.from != nil || $0.exit?.isEmpty == false } }

    /// A profile from its editor, which opened (as `was`) before the helper
    /// had made the exits: with what was made of it since, and the person's
    /// own changes. Some of its routers may have a profile of their own now.
    public func withMade(_ profile: Profile, since was: Profile) -> Profile {
        guard useExits == true, let now = profiles.first(where: { $0.id == profile.id }) else { return profile }
        var p = profile
        let (old, typed) = (was.exits ?? [:], profile.exits ?? [:])
        let changed = Set(old.keys).union(typed.keys).filter { old[$0] != typed[$0] }
        if changed.isEmpty { p.exits = now.exits } else {
            p.exits = (now.exits ?? [:]).merging(changed.map { ($0, typed[$0] ?? "") }) { $1 }.filter { !$0.value.isEmpty }
        }
        if profile.beside == was.beside { p.beside = now.beside }
        let taken = Set(profiles.filter { $0.id != profile.id }.flatMap(\.routers))
        p.routers.removeAll { was.routers.contains($0) && taken.contains($0) }
        return p
    }

    /// Saves a policy from its editor, a new one before `before`.
    public mutating func save(_ policy: Policy, _ way: PolicyExits, before: Int? = nil) {
        var (policy, way) = (policy, way)
        way.meet(self, &policy)
        if let i = policies.firstIndex(where: { $0.id == policy.id }) { policies[i] = policy } else { add(policy, before: before) }
        apply(way, to: policy.id)
    }
}

extension Leak {
    /// Where a new exit and a new policy start.
    static var usual: Leak {
        var l = Leak()
        (l.blockDoT, l.blockDoH, l.webRTC) = (true, true, true)
        return l
    }
}

extension Policy {
    /// Without the settings that its exit replaces.
    var withoutOlder: Policy {
        var p = self
        (p.action, p.tunnels, p.killSwitch, p.routerPolicy, p.groupPolicies) = (nil, [], nil, nil, nil)
        (p.leak, p.via, p.viaFallback, p.atRouters, p.otherRouters) = (nil, nil, nil, nil, nil)
        (p.country, p.selection, p.missing) = (nil, nil, nil)
        return p
    }

    /// What an editor compares: the helper writes the older settings anew.
    public var bySettings: Policy { (exit ?? "").isEmpty ? self : withoutOlder }

    /// With those of another.
    func withOlder(of q: Policy) -> Policy {
        var p = self
        (p.action, p.tunnels, p.killSwitch, p.routerPolicy, p.groupPolicies) = (q.action, q.tunnels, q.killSwitch, q.routerPolicy, q.groupPolicies)
        (p.leak, p.via, p.viaFallback, p.atRouters, p.otherRouters) = (q.leak, q.via, q.viaFallback, q.atRouters, q.otherRouters)
        (p.country, p.selection, p.missing) = (q.country, q.selection, q.missing)
        return p
    }
}

// MARK: iCloud, which has only the older settings

extension ClientConfig {
    /// What says where the policies go, for the next round to compare with.
    /// but: without the exits of these policies (uids).
    func exitsOnly(but waiting: Set<String> = []) -> ClientConfig? {
        guard useExits == true else { return nil }
        var c = ClientConfig()
        (c.useExits, c.exits, c.profiles, c.defaultProfile) = (true, exits, profiles, defaultProfile)
        c.routers = routers.map { RouterLink(key: $0.key) }
        c.policies = policies.filter { $0.from == nil }.map { p in
            var q = Policy(id: p.id, name: "")
            (q.uid, q.exit) = (p.uid, waiting.contains(p.uid ?? "") ? nil : p.exit)
            return q
        }
        return c
    }

    /// The older settings of a policy that say something new since `was`, by
    /// what its exits are and not by how they are written. nil: where it goes
    /// is another, or was not known.
    func newSince(_ was: ClientConfig, uid: String) -> Set<String>? {
        guard let p = was.policies.first(where: { $0.uid == uid }), let q = policies.first(where: { $0.uid == uid }), p.exit?.isEmpty == false else { return nil }
        // The older settings speak of places: away, and at each router.
        func at(_ router: String?, _ c: ClientConfig, _ p: Policy) -> Exit? {
            c.exit(c.exitID(of: p, in: router.flatMap { c.profile(linkedTo: $0)?.id } ?? c.defaultProfile))
        }
        let places = [nil] + Set((was.routers + routers).map(\.key)).map(Optional.some)
        let goes = [(was.exit(p.exit), exit(q.exit))] + places.map { (at($0, was, p), at($0, self, q)) }
        func way(_ e: Exit) -> [String?] { [e.kind.rawValue, e.router ?? "", e.routerPolicy ?? "", e.routerTunnel ?? "", e.fallback ?? ""] + e.tunnels }
        var out = Set<String>()
        for case (let a?, let b?) in goes where way(a) != way(b) { return nil }
        // Also what an exit does in a profile whose router was forgotten.
        let same = was.profiles.filter { a in profiles.contains { $0.id == a.id } }.map { (was.exit(was.exitID(of: p, in: $0.id)), exit(exitID(of: q, in: $0.id))) }
        for case (let a?, let b?) in goes + same where way(a) == way(b) {
            if a.killSwitch != b.killSwitch { out.insert("kill_switch") }
            if (a.country ?? "") != (b.country ?? "") { out.insert("expected_country") }
            if (a.selection ?? "") != (b.selection ?? "") { out.insert("selection") }
            if (a.missing ?? []) != (b.missing ?? []) { out.insert("missing") }
            if (a.leak ?? Leak()) != (b.leak ?? Leak()) { out.insert("leak") }
        }
        return out
    }

    /// The kill switch in a policy's older settings is only on as something it
    /// names is missing here: that is not for the other devices.
    func killsOnlyHere(_ p: Policy) -> Bool {
        guard p.killSwitch == true, !(p.missing ?? []).isEmpty, p.exit?.isEmpty == false else { return false }
        if exit(exitID(of: p, in: defaultProfile))?.kind == .direct { return false }
        return !([p.exit] + profiles.map { $0.exits?[String(p.id)] }).contains { exit($0)?.blocksOtherwise == true }
    }

    /// Where iCloud changed the older settings, the exits made of the old ones
    /// say nothing any more: the helper makes them anew. Those of a profile
    /// that is only picked by hand stay, as no older setting is about it
    /// (KeepExits in snake-core).
    mutating func dropExits(changedSince old: ClientConfig) {
        guard useExits == true else { return }
        let before = Dictionary(old.policies.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var changed: [Int: String] = [:]
        for i in policies.indices {
            guard policies[i].from == nil, let was = before[policies[i].id], let exit = was.exit, !exit.isEmpty else { continue }
            // What came is compared as it is: a kill switch switched on
            // elsewhere counts here too.
            var before = SyncFields(of: was).filter { SyncFields.older.contains($0.key) }
            if old.killsOnlyHere(was) { before["kill_switch"] = .bool(false) }
            if SyncFields(of: policies[i]).filter({ SyncFields.older.contains($0.key) }) == before {
                policies[i] = policies[i].withOlder(of: was)
            } else {
                changed[policies[i].id] = exit
                policies[i].exit = nil
            }
        }
        for i in profiles.indices {
            let byHand = old.profiles.contains { $0.id == profiles[i].id } && profiles[i].id != defaultProfile && profiles[i].routers.isEmpty
            for (policy, exit) in changed {
                profiles[i].setExit(byHand ? profiles[i].exits?[String(policy)] ?? exit : nil, policy: policy)
            }
        }
    }
}
