import Foundation

/// Following a router (snake-core daemon/follow.go): a profile of this
/// device has the policies of a saved router that apply to it, also away
/// from home, and goes along with their changes. The router's owner allows
/// it on the router's page. What is the router's is marked `from`, also the
/// folder its policies are in, which holds nothing else; the switches and the
/// place of that folder are the person's.

/// Where a policy, a profile, a rule list or an extension comes from.
public struct Origin: Codable, Equatable, Hashable, Sendable {
    /// The saved router's key.
    public var router: String
    /// A policy's number at the router.
    public var id: Int?
    /// The name of a rule list or an extension at the router.
    public var name: String?

    public init(router: String, id: Int? = nil, name: String? = nil) {
        self.router = router
        self.id = id
        self.name = name
    }
}

/// A router the device follows, or asked to.
public struct FollowStatus: Codable, Equatable, Sendable {
    public var router: String
    /// The profile with its policies; nil until the router's owner decided.
    public var profile: Int?
    /// ok, waiting, refused or ended (nobody answered).
    public var state: String
    /// Why the router was not reached, or its policies are not used.
    public var problem: String?
    /// The router takes changes of its policies from this device.
    public var mayEdit: Bool?
    /// When the router answered last, and when its policies changed.
    public var checked: Date?
    public var changed: Date?

    enum CodingKeys: String, CodingKey {
        case router, profile, state, problem, checked, changed
        case mayEdit = "may_edit"
    }

    public init(router: String, state: String) {
        self.router = router
        self.state = state
    }

    public var isWaiting: Bool { state == "waiting" }

    /// In a few words, for the list of routers.
    public var text: String {
        switch state {
        case "ok": problem == nil ? tr("Followed") : tr("Followed, with a Problem")
        case "waiting": tr("Waiting to Be Allowed")
        case "refused": tr("Not Allowed")
        default: tr("Not Answered")
        }
    }
}

/// All there is to show of a followed router.
public struct FollowDetail: Codable, Equatable, Sendable {
    /// A tunnel of the router, and what it is on this device.
    public struct Tunnel: Codable, Equatable, Identifiable, Sendable {
        /// Instead of a tunnel of the device.
        public static let via = "/via", block = "/block"

        public var id: String
        public var name: String
        /// A tunnel of the device, `via`, `block` or "": the one of the same name.
        public var choice: String
        /// What that comes to.
        public var now: String

        /// As shown: its name on the router and its type.
        public var label: String { SnakeKit.Tunnel.routerLabel(id: id, name: name) }
    }

    /// What of a policy is not here as on the router.
    public struct Note: Codable, Equatable, Sendable {
        /// The policy here.
        public var id: Int
        @NullAsEmpty public var notes: [String] = []
        /// Its kill switch is on here whatever the router says, as a tunnel
        /// of it is not on this device: it cannot be changed from here.
        public var killForced: Bool?

        enum CodingKeys: String, CodingKey {
            case id, notes
            case killForced = "kill_forced"
        }
    }

    /// A policy of the router that is left out here, as the person made it
    /// their own.
    public struct Own: Codable, Equatable, Identifiable, Sendable {
        /// Its number at the router.
        public var id: Int
        public var name: String
    }

    public var router: String
    /// How many of the router's policies are for other devices.
    public var others: Int?
    @NullAsEmpty public var tunnels: [Tunnel] = []
    @NullAsEmpty public var policies: [Note] = []
    @NullAsEmpty public var own: [Own] = []
}

/// The helper's answer about what is followed.
public struct FollowInfo: Codable, Equatable, Sendable {
    /// What the router's page shows of this device. The code is missing
    /// before it asked a router.
    public var name: String
    public var code: String?
    @NullAsEmpty public var follows: [FollowDetail] = []
}

// Not inside their functions: a protocol's functions are generic.
private struct StopQuestion: Encodable { var router: String, remove: Bool }
private struct TunnelsQuestion: Encodable { var router: String, tunnels: [String: String] }
private struct OwnQuestion: Encodable { var id: Int, keep: Bool }
private struct BackQuestion: Encodable { var router: String, id: Int }

extension HelperAPI {
    static var noFollowing: String { tr("The Snake that runs the policies is older and cannot follow a router. Update it first.") }

    private func ask<T: Decodable>(_ method: String, _ path: String, _ body: (some Encodable)?) async throws -> T {
        do {
            let said = try await followCall(method, "/v1/follow" + path, body: body.map { try JSONEncoder().encode($0) })
            do { return try GoTime.decoder().decode(T.self, from: said) } catch { throw HelperError.badReply("\(error)") }
        } catch HelperError.refused(let why) where HelperError.isOlder(why) {
            throw HelperError.refused(Self.noFollowing)
        }
    }

    public func following() async throws -> FollowInfo { try await ask("GET", "", String?.none) }

    /// Asks a saved router whether this device may follow it. name is what
    /// its owner sees of the device.
    public func follow(router: String, name: String) async throws -> HelperStatus {
        try await ask("POST", "", ["router": router, "name": name])
    }

    /// Ends following. remove: its policies go; else they stay as the
    /// person's own.
    public func stopFollowing(router: String, remove: Bool) async throws -> HelperStatus {
        try await ask("POST", "/stop", StopQuestion(router: router, remove: remove))
    }

    /// What the router's tunnels are here (FollowDetail.Tunnel.choice by id).
    public func setFollowTunnels(router: String, _ tunnels: [String: String]) async throws -> HelperStatus {
        try await ask("POST", "/tunnels", TunnelsQuestion(router: router, tunnels: tunnels))
    }

    /// Makes a followed policy the person's own, instead of the router's or
    /// (keep) beside it.
    public func makeOwn(_ id: Int, keep: Bool) async throws -> HelperStatus {
        try await ask("POST", "/own", OwnQuestion(id: id, keep: keep))
    }

    /// Has a policy of the router (FollowDetail.Own) follow it again.
    public func bringBack(router: String, _ id: Int) async throws -> HelperStatus {
        try await ask("POST", "/back", BackQuestion(router: router, id: id))
    }

    /// Changes a followed policy on the router. base: as it was read.
    public func editFollowed(base: Policy, policy: Policy) async throws -> HelperStatus {
        try await ask("POST", "/edit", ["base": base, "policy": policy])
    }

    public func followCall(_ method: String, _ path: String, body: Data?) async throws -> Data {
        throw HelperError.refused(Self.noFollowing)
    }
}

extension HelperStatus {
    public func following(_ router: String) -> FollowStatus? { follows?.first { $0.router == router } }

    /// Whether changes of a followed policy are the router's to make now.
    public func mayEdit(_ p: Policy) -> Bool { p.from.flatMap { following($0.router) }?.mayEdit == true }

    /// The guess shown when a router is asked.
    mutating func asks(_ router: String) {
        var f = following(router) ?? FollowStatus(router: router, state: "")
        (f.state, f.problem) = ("waiting", nil)
        follows = (follows ?? []).filter { $0.router != router } + [f]
    }
}

extension RouterLink {
    /// Its name, else its fingerprint.
    public var title: String {
        if let name, !name.isEmpty { return name }
        return tr("Router ") + (RouterLink.fingerprint(of: key) ?? "")
    }
}

extension ClientConfig {
    /// The name of the router something is from.
    public func routerName(_ from: Origin) -> String { savedRouter(key: from.router)?.title ?? tr("a router") }

    public func policies(from router: String) -> [Policy] { policies.filter { $0.from?.router == router } }

    /// The router whose policies the folder holds; nil: an ordinary folder.
    public func followedRouter(of folder: String?) -> RouterLink? {
        folders.first { $0.name == folder }?.from.flatMap { savedRouter(key: $0.router) }
    }

    /// The folders that a policy or a folder can be put in.
    public var openFolders: [String] {
        let routers = Set(folders.filter { $0.from != nil }.map(\.name))
        return folderOrder.filter { !routers.contains($0) }
    }

    /// Shows a followed policy as the person's own, as the helper will make
    /// it: in the same profiles, next to the router's folder, with lists of
    /// its own (snake-core daemon/followfit.go makeOwn).
    public mutating func makeOwn(_ id: Int, keep: Bool) {
        guard let i = policies.firstIndex(where: { $0.id == id }), policies[i].from != nil else { return }
        var p = policies[i]
        let router = p.from?.router
        let holder = folders.first { $0.name == p.folder }
        p.from = nil
        p.uid = nil
        if holder?.from != nil { p.folder = holder?.parent }
        if keep { p.id = nextPolicyID }
        let off = holder?.off == true
        for k in profiles.indices {
            guard let at = profiles[k].policies.firstIndex(of: id) else { continue }
            if off { profiles[k].policies.remove(at: at) } else { profiles[k].policies[at] = p.id }
        }
        if off { p.enabled = false }
        let named = p.lists
        p.renameLists(Dictionary(named.map { ($0, ownList($0)) }, uniquingKeysWith: { a, _ in a }))
        let asked = extensions.filter { x in x.from != nil && Self.asks(extension: x.name)(p.domains, []) }
        for x in asked { p.domains = Self.rules(p.domains, asking: x.name, now: ownExtension(x)) }
        // Not between the router's: in front of them, or behind them when it
        // was the last, or takes all traffic and was not the first.
        let theirs = policies.indices.filter { policies[$0].from?.router == router }
        let first = theirs.first ?? i, last = theirs.last ?? i
        let to = i > first && (i == last || p.allTraffic == true) ? last + 1 : first
        policies.insert(p, at: to)
        let at = to <= i ? i + 1 : i
        if keep {
            policies[at].enabled = false
        } else {
            policies.remove(at: at)
            // A list that no policy of the router uses now goes, or is the
            // person's when a policy of theirs uses it.
            for k in ruleLists.indices.reversed() where named.contains(ruleLists[k].name) && ruleLists[k].from != nil {
                let users = policies(usingList: ruleLists[k].name)
                if users.isEmpty { ruleLists.remove(at: k) } else if users.allSatisfy({ $0.from == nil }) { ruleLists[k].from = nil }
            }
            // The same with extensions.
            for x in asked {
                let users = policies(usingExtension: x.name)
                if users.isEmpty {
                    extensions.removeAll { $0 == x }
                } else if users.allSatisfy({ $0.from == nil }), let k = extensions.firstIndex(of: x) {
                    extensions[k].from = nil
                }
            }
        }
        groupFolders()
    }

    private func ruleList(_ name: String) -> RuleList? { ruleLists.first { $0.name == name } }

    /// The person's list that says the same as a router's: it does not
    /// change with the router.
    private mutating func ownList(_ name: String) -> String {
        guard var own = ruleList(name), own.from != nil else { return name }
        if let same = ruleLists.first(where: { $0.from == nil && $0.domains == own.domains && $0.asns == own.asns && $0.cidrs == own.cidrs }) { return same.name }
        var n = 2
        while ruleLists.contains(where: { $0.name.lowercased() == "\(name) \(n)".lowercased() }) { n += 1 }
        own.name = "\(name) \(n)"
        own.from = nil
        ruleLists.append(own)
        return own.name
    }

    /// The same for an extension: the name of one with its code. The device
    /// asks about it again.
    private mutating func ownExtension(_ x: ExtensionCode) -> String {
        if let same = extensions.first(where: { $0.from == nil && $0.code.utf8.elementsEqual(x.code.utf8) }) { return same.name }
        let name = freeExtension(x.from?.name ?? x.name)
        extensions.append(ExtensionCode(name: name, code: x.code))
        return name
    }

    /// A name like this one that no extension has and no rule asks.
    func freeExtension(_ theirs: String) -> String {
        var name = theirs, n = 2
        while extensions.contains(where: { $0.name.extensionKey == name.extensionKey }) || !policies(usingExtension: name).isEmpty {
            let end = "-\(n)"
            var start = theirs
            while (start + end).utf8.count > 64 { start.removeLast() }
            (name, n) = (start + end, n + 1)
        }
        return name
    }

    /// The part of a followed policy that is its router's, for comparing.
    public func routersPart(of id: Int) -> ClientConfig {
        var part = ClientConfig()
        part.policies = policies.filter { $0.id == id }.map {
            var p = $0
            (p.enabled, p.folder, p.mitm, p.content, p.mitmLists, p.mitmAuto, p.mitmHeld, p.mitmAgreed) = (true, nil, [], [], [], false, nil, nil)
            return p
        }
        return part
    }

    /// The same settings with what this device keeps itself of a followed
    /// policy as in `now`: for an editor that opens again after its router
    /// refused, when that part is saved already.
    public func withOwn(of id: Int, from now: ClientConfig) -> ClientConfig {
        guard var was = policies.first(where: { $0.id == id }), let p = now.policies.first(where: { $0.id == id }) else { return self }
        var c = self
        (was.enabled, was.folder, was.mitm, was.content, was.mitmLists, was.mitmAuto, was.mitmHeld, was.mitmAgreed) = (p.enabled, p.folder, p.mitm, p.content, p.mitmLists, p.mitmAuto, p.mitmHeld, p.mitmAgreed)
        c.replace(was)
        c.profiles = now.profiles
        return c
    }

    /// Shows a followed policy as changed here; its switch, its folder
    /// and its MITM tab stay as they are.
    public mutating func putFollowed(_ changed: Policy) {
        guard let now = policies.first(where: { $0.id == changed.id }) else { return }
        var p = changed
        (p.enabled, p.folder, p.mitm, p.content, p.mitmLists, p.mitmAuto, p.mitmHeld, p.mitmAgreed) = (now.enabled, now.folder, now.mitm, now.content, now.mitmLists, now.mitmAuto, now.mitmHeld, now.mitmAgreed)
        replace(p)
    }

    /// Puts a policy in the place of the one with its number.
    public mutating func replace(_ p: Policy) {
        if let i = policies.firstIndex(where: { $0.id == p.id }) { policies[i] = p }
    }

    /// Following ended. remove: what was the router's goes; else it stays as
    /// the person's own.
    mutating func stopFollowing(_ router: String, remove: Bool) {
        if remove {
            for p in profiles where p.from?.router == router { removeProfile(id: p.id) }
            let gone = Set(policies(from: router).map(\.id))
            policies.removeAll { gone.contains($0.id) }
            folders.removeAll { $0.from?.router == router }
            for i in profiles.indices { profiles[i].policies.removeAll { gone.contains($0) } }
            let unused = Set(ruleLists.filter { $0.from?.router == router && policies(usingList: $0.name).isEmpty }.map(\.name))
            ruleLists.removeAll { $0.from?.router == router && unused.contains($0.name) }
            let unasked = extensions.filter { $0.from?.router == router && policies(usingExtension: $0.name).isEmpty }
            extensions.removeAll(where: unasked.contains)
            for i in extensions.indices where extensions[i].from?.router == router { extensions[i].from = nil }
            return
        }
        for i in policies.indices where policies[i].from?.router == router { policies[i].from = nil }
        for i in folders.indices where folders[i].from?.router == router { folders[i].from = nil }
        for i in profiles.indices where profiles[i].from?.router == router { profiles[i].from = nil }
        for i in ruleLists.indices where ruleLists[i].from?.router == router { ruleLists[i].from = nil }
        for i in extensions.indices where extensions[i].from?.router == router { extensions[i].from = nil }
    }
}

extension SaveQueue.RunEnd {
    /// Why it was not made; nil: it was.
    @MainActor public var complaint: String? {
        switch self {
        case .made: nil
        case .refused(let why, let later): why + SaveLine.alsoUndone(later)
        case .unknown(let why, let later): SaveLine.unsure + why + SaveLine.alsoUndone(later)
        case .undone: SaveQueue<Config, Answer>.undoneWithEarlier
        }
    }
}

extension Policy {
    /// What an editor changes on the router: all but what is the person's
    /// (the switches, the folder and what is intercepted here).
    public func sameOnRouter(as other: Policy) -> Bool {
        var a = self
        (a.enabled, a.folder, a.mitm, a.content, a.mitmLists, a.mitmAuto, a.mitmHeld, a.mitmAgreed) = (other.enabled, other.folder, other.mitm, other.content, other.mitmLists, other.mitmAuto, other.mitmHeld, other.mitmAgreed)
        return a == other
    }
}

extension ClientConfig {
    /// What this device keeps itself of a followed policy: its switch, its
    /// folder, its profiles and the rules of its MITM tab. Only what the editor changed since it was
    /// `opened` is taken from it, so nothing older than what is here is saved.
    public mutating func saveOwn(_ p: Policy, opened: Policy, profiles new: Set<Int>, were: Set<Int>) {
        guard var own = policies.first(where: { $0.id == p.id }) else { return }
        if p.enabled != opened.enabled { own.enabled = p.enabled }
        if p.folder != opened.folder { own.folder = p.folder }
        if (p.mitm, p.content, p.mitmLists, p.mitmAuto, p.mitmHeld) != (opened.mitm, opened.content, opened.mitmLists, opened.mitmAuto, opened.mitmHeld) { (own.mitm, own.content, own.mitmLists, own.mitmAuto, own.mitmHeld, own.mitmAgreed) = (p.mitm, p.content, p.mitmLists, p.mitmAuto, p.mitmHeld, p.mitmAgreed) }
        replace(own)
        setProfiles(profiles(using: p.id).union(new.subtracting(were)).subtracting(were.subtracting(new)), for: p.id)
        groupFolders()
    }
}
