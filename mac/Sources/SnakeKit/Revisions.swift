import Foundation

/// The helper's settings can be changed by several apps: this computer's
/// and those that manage it. A save names the revision of the settings it
/// was made from, and the helper refuses it when they changed meanwhile.
public struct Revisions: Sendable {
    /// This app's own saves: the revision each was made from, and made.
    private var next: [String: String] = [:]

    public init() {}

    /// The revision that settings made from `old` are to be saved on: the
    /// saves this app made since are in them already.
    public func newest(_ old: String?) -> String? {
        guard var r = old else { return nil }
        while let n = next[r] { r = n }
        return r
    }

    public mutating func saved(from old: String?, made new: String?) {
        if let old, let new, old != new { next[old] = new }
    }
}

extension ClientConfig {
    /// The settings in the helper's answer.
    public static func answer(_ data: Data) throws -> ClientConfig {
        struct Said: Decodable { var revision: String? }
        var c = try GoTime.decoder().decode(ClientConfig.self, from: data)
        c.revision = try JSONDecoder().decode(Said.self, from: data).revision
        var there = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        there["revision"] = nil
        c.newer = lacks(try JSONSerialization.jsonObject(with: JSONEncoder().encode(c)), there)
        return c
    }

    /// The settings alone are the same.
    public func same(as other: ClientConfig) -> Bool {
        var a = self
        a.revision = other.revision
        a.newer = other.newer
        a.olderWords = other.olderWords
        a.synced = other.synced
        return a == other
    }

    /// Without what an app says of itself when it sends them.
    public mutating func forgetSender() { (exitsKnown, onlyHereKnown) = (nil, nil) }

    /// These, from the helper, are `sent` as the helper saves it: it leaves
    /// out what is empty and what names a thing that is gone.
    public func holds(_ sent: ClientConfig) -> Bool {
        guard let a = tidied(by: sent), let b = sent.tidied(by: sent) else { return same(as: sent) }
        return a == b
    }

    /// As config.Validate and validateProfiles in snake-core leave them,
    /// without what it makes of `sent` by itself: the exits of policies that
    /// have none, with the profiles these need.
    private func tidied(by sent: ClientConfig) -> Data? {
        var c = self
        let tunnels = Set(c.tunnels.map(\.id)), routers = Set(c.routers.map(\.key))
        let policies = Set(c.policies.map(\.id)), folders = Set(c.folders.map(\.name))
        let made = Set(sent.useExits == true ? sent.policies.filter { $0.from == nil && ($0.exit ?? "").isEmpty }.map(\.id) : [])
        c.otherDNS = c.otherDNS.flatMap { tunnels.contains($0) ? $0 : nil }
        c.global?.tunnels?.removeAll { !tunnels.contains($0) }
        for i in c.folders.indices {
            c.folders[i].tunnels?.removeAll { !tunnels.contains($0) }
            if let f = c.folders[i].parent, !folders.contains(f) { c.folders[i].parent = nil }
        }
        for i in c.policies.indices {
            c.policies[i].tunnels.removeAll { !tunnels.contains($0) }
            // The helper fills in what goes on meanwhile, or lets go of the rules.
            if let q = sent.policies.first(where: { $0.id == c.policies[i].id }), q.mitmHeld == true, q.mitmAgreed == nil { c.policies[i].useMITM() }
            let p = c.policies[i], isMade = made.contains(p.id)
            if isMade { c.policies[i].exit = nil }
            // The helper writes these by the exit, except when they are what
            // was sent (what iCloud changed).
            if !sent.olderWords {
                if isMade || p.exit?.isEmpty == false { c.policies[i] = c.policies[i].withoutOlder }
            } else if isMade {
                c.policies[i] = c.policies[i].plainOlder
            }
        }
        if !made.isEmpty {
            let exits = Set(sent.exits.map(\.id)), profiles = Set(sent.profiles.map(\.id))
            c.exits.removeAll { !exits.contains($0.id) }
            c.profiles.removeAll { !profiles.contains($0.id) }
            c.defaultProfile = nil
            for i in c.profiles.indices {
                (c.profiles[i].routers, c.profiles[i].beside) = ([], nil)
                for id in made { c.profiles[i].exits?[String(id)] = nil }
            }
        }
        for i in c.exits.indices { c.exits[i].tunnels.removeAll { !tunnels.contains($0) } }
        for i in c.routers.indices {
            if let t = c.routers[i].tunnel, !tunnels.contains(t) { c.routers[i].tunnel = nil }
        }
        for i in c.profiles.indices {
            c.profiles[i].name = c.profiles[i].name.trimmingCharacters(in: .whitespaces)
            c.profiles[i].policies = Self.kept(c.profiles[i].policies, in: policies)
            c.profiles[i].routers = Self.kept(c.profiles[i].routers, in: routers)
            c.profiles[i].exits = c.profiles[i].exits?.filter { id, _ in Int(id).map(policies.contains) == true }
        }
        let profiles = Set(c.profiles.map(\.id))
        c.defaultProfile = c.defaultProfile.flatMap { profiles.contains($0) ? $0 : nil }
        c.profilePick = c.profilePick.flatMap { profiles.contains($0) ? $0 : nil }
        c.profileSwitches = true
        (c.quotedSites, c.namedStars) = (nil, nil) // the helper sets it by the rules it has
        c.forgetSender()
        if c.mitm?.keepBodies == 0 { c.mitm?.keepBodies = nil }
        if c.mitm?.onlyWatched == false { c.mitm?.onlyWatched = nil }
        if c.mitm?.acceptIncoming == false { c.mitm?.acceptIncoming = nil }
        guard let json = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(c)) else { return nil }
        return try? JSONSerialization.data(withJSONObject: Self.filled(json), options: .sortedKeys)
    }

    private static func kept<T: Hashable>(_ list: [T], in known: Set<T>) -> [T] {
        var seen = Set<T>()
        return list.filter { known.contains($0) && seen.insert($0).inserted }
    }

    private static func filled(_ value: Any) -> Any {
        if let o = value as? [String: Any] { return o.mapValues(filled).filter { !isEmpty($0.value) } }
        if let a = value as? [Any] { return a.map(filled) }
        return value
    }

    /// Something set in `there` (both are JSON) is missing in `known`. One
    /// that is off or 0 counts: left out it may mean on.
    private static func lacks(_ known: Any?, _ there: Any) -> Bool {
        if let there = there as? [String: Any] {
            let known = known as? [String: Any] ?? [:]
            return there.contains { name, value in
                if let k = known[name] { return lacks(k, value) }
                return !isEmpty(value)
            }
        }
        if let there = there as? [Any] {
            let known = known as? [Any] ?? []
            return there.count > known.count || zip(known, there).contains { lacks($0, $1) }
        }
        return false
    }

    private static func isEmpty(_ value: Any) -> Bool {
        value is NSNull || (value as? [Any])?.isEmpty == true || (value as? [String: Any])?.isEmpty == true
    }
}

extension Policy {
    /// The older settings without what is the same as saying nothing, which
    /// the helper writes out.
    fileprivate var plainOlder: Policy {
        var p = self
        if p.killSwitch == false || !(p.missing ?? []).isEmpty { p.killSwitch = nil }
        let out = Place(action: p.awayAction, via: p.via)
        if p.otherRouters == out { p.otherRouters = nil }
        p.atRouters = p.atRouters?.filter { $0.value != out }
        if p.action == PlaceAction.tunnel.rawValue { p.action = nil }
        guard var l = p.leak else { return p }
        func off(_ b: Bool?) -> Bool? { b == true ? true : nil }
        (l.blockDoT, l.blockDoH, l.blockQUIC, l.webRTC) = (off(l.blockDoT), off(l.blockDoH), off(l.blockQUIC), off(l.webRTC))
        if l.dnsServer == "announced" { l.dnsServer = nil }
        if l.ipv6 == "tunnel" { l.ipv6 = nil }
        p.leak = l.isEmpty ? nil : l
        return p
    }
}
