import Foundation

/// What the person's devices share through iCloud: policies, folders, rule
/// lists, extensions, profiles, exits, the encrypted DNS settings and those policies inherit. Whether an
/// extension may run is not here: each device asks for that itself. A tunnel's keys and
/// sign-in only in `vault`, sealed and by the person's choice. Never a saved router's key exchange, nor of HTTPS interception more than
/// the rules of each policy, which wait on a device that has it on (Policy.mitmHeld).
///
/// Things have a name that every device understands: policies and profiles
/// their `uid`, folders, lists and extensions their name, routers their public key, and
/// tunnels an id of this document (`tunnels`) that each device links to a
/// tunnel of its own (SyncState.links).
public struct SyncDoc: Codable, Equatable, Sendable {
    /// Raised when an older app would misread the document; such an app
    /// leaves it alone.
    /// 2: tunnels that are not saved in iCloud are not named. 3: for some
    /// policies each device chooses the tunnels (`OwnTunnels.apart`). 4: some
    /// policies name all their tunnels (PolicyTunnels.all). 5: there are
    /// extensions, which such an app would take out for everyone. 6: the same
    /// for a policy's content rules. 7: and for MITM rule lists. 8:
    /// a policy chooses its tunnel by download speed, which such an app's helper
    /// refuses, with everything else. 9: exits (SyncExits.swift). 10: "*" or "**" in
    /// a MITM rule, which such an app reads as something else (SyncStars.swift). 11: rules in
    /// version 2.1, which such an app does not know. 12: in version 2.2 or later, which name
    /// their rule lists and the apps that they are for.
    public static let format = 12

    /// Without these an app that knows only 3 goes on with it.
    var formatNeeded: Int { byExits ? hasNewer22 ? Self.namedListsFormat : hasNewer ? Self.newerFormat : (hasNewStars ? Self.starsFormat : Self.exitsFormat) : policies.contains { ["speed", "balanced"].contains($0.text("selection")) } ? 8 : !mitmLists.isEmpty || policies.contains { $0["mitm_lists"] != nil } ? 7 : policies.contains { $0["content"] != nil } ? 6 : !extensions.isEmpty ? 5 : policies.contains { $0.tunnelsShared == .all } ? 4 : 3 }

    /// A tunnel as far as the others need to know it.
    public struct TunnelName: Codable, Equatable, Sendable {
        public var name: String
        public var type: String
    }

    public var format = 3
    /// Made with it, since exits. In another one nothing that a device
    /// remembers holds: what is not there was not deleted.
    var id: String?
    /// Goes up each time it is written: one with a lower number is an old copy.
    var count: Int?
    /// In the order that decides.
    var policies: [SyncFields] = []
    var profiles: [SyncFields] = []
    var folders: [SyncFields] = []
    var lists: [SyncFields] = []
    @NullAsEmpty var mitmLists: [SyncFields] = []
    /// With their code. No two have names that differ only by case.
    @NullAsEmpty var extensions: [SyncFields] = []
    @NullAsEmpty var exits: [SyncFields] = []
    var global: SyncFields = [:]
    /// SyncDNS.swift; nil: nothing is set.
    var dns: SyncFields?
    /// The uid of a profile: the last one chosen on a device. Since exits each
    /// device has its own, and only a new one starts with this.
    var defaultProfile: String?
    public var tunnels: [String: TunnelName] = [:]
    /// Names of the routers named above, by key.
    public var routers: [String: String] = [:]
    /// The tunnels themselves, where the person chose that.
    public var vault: SealedVault?
    /// nil: an app that knows none wrote it, or it is from before exits.
    var history: SyncHistory?

    enum CodingKeys: String, CodingKey {
        case format, id, count, policies, profiles, folders, lists, extensions, exits, global, dns
        case mitmLists = "mitm_lists"
        case defaultProfile = "default_profile"
        case tunnels, routers, vault, history
    }

    public init() {}

    /// Nothing to share: a device that was never set up.
    public var isEmpty: Bool { policies.isEmpty && profiles.isEmpty && folders.isEmpty && lists.isEmpty && mitmLists.isEmpty && extensions.isEmpty && exits.isEmpty && global.isEmpty && dns == nil && vault == nil }

    /// A document as it is stored, or why it cannot be used here.
    public static func read(_ data: Data) throws -> SyncDoc {
        struct Format: Decodable { var format: Int }
        guard try JSONDecoder().decode(Format.self, from: data).format <= format else { throw SyncError.newerApp }
        var d = try JSONDecoder().decode(SyncDoc.self, from: data)
        func whole(_ list: [SyncFields], _ keys: String...) -> Bool {
            list.allSatisfy { f in keys.allSatisfy { f.text($0)?.trimmingCharacters(in: .whitespaces).isEmpty == false } }
        }
        guard whole(d.policies, "uid"), whole(d.profiles, "uid", "name"), whole(d.folders, "name"), whole(d.lists, "name"), whole(d.mitmLists, "name"), whole(d.extensions, "name"), whole(d.exits, "uid") else { throw SyncError.unreadable }
        // No device counts so far, and these exits are there without being in it.
        guard (0...Self.mostCounted).contains(d.count ?? 0), !d.exits.contains(where: { [Exit.directID, Exit.blockID].contains($0.text("uid")) }) else { throw SyncError.unreadable }
        d.policies = d.policies.unique("uid")
        d.profiles = d.profiles.unique("uid")
        d.folders = d.folders.unique("name")
        d.lists = d.lists.unique("name")
        d.mitmLists = d.mitmLists.unique("name")
        d.extensions = d.extensions.unique("name")
        d.exits = d.exits.unique("uid")
        // Marks of a device are its own.
        for list in [\SyncDoc.policies, \.profiles, \.folders, \.lists, \.mitmLists, \.extensions, \.exits] {
            for i in d[keyPath: list].indices {
                d[keyPath: list][i]["only_here"] = nil
                d[keyPath: list][i]["rules_here"] = nil
            }
        }
        return d.tidied.withStarsUpgraded
    }

    /// The highest count: one more begins a new document.
    static let mostCounted = 1 << 53

    /// What is empty says nothing.
    var tidied: SyncDoc {
        var d = self
        for list in [\SyncDoc.policies, \.profiles, \.folders, \.lists, \.mitmLists, \.extensions, \.exits] { d[keyPath: list] = d[keyPath: list].map(\.tidied) }
        return d
    }

    public func data() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return try e.encode(self)
    }

    /// The tunnels that are used somewhere, by id.
    var usedTunnels: Set<String> {
        Set((policies + folders + exits + [global]).flatMap { $0.texts("tunnels") })
    }

    var usedRouters: Set<String> {
        Set((policies + exits).flatMap(\.routersNamed) + profiles.flatMap { $0.texts("routers") })
    }
}

public enum SyncError: Error, Equatable {
    /// Another device runs a newer app that shares more than this one can read.
    case newerApp
    /// Something in iCloud is not as this app writes it. Leaving out what it
    /// cannot read could send traffic past a policy, so it takes nothing.
    case unreadable
    /// This device lacks the key that the document is sealed with.
    case locked
    /// It is not sealed any more, so anyone could have written it.
    case inTheOpen
    /// The helper is from before exits, or has not made them yet.
    case noExits, exitsPending
    /// Those of all devices together are more than the core takes.
    case extensionsTooLarge
    /// A router's policy in version 2 asks its extension, whose name one of this
    /// device has too: its rules are not rewritten.
    case extensionNamedAlike(policy: String, name: String)
}

/// What this device keeps between two rounds of the sync. It stays on the
/// device.
public struct SyncState: Codable, Equatable, Sendable {
    /// What iCloud held after the last round; nil: there was none yet.
    public var base: SyncDoc?
    /// `base` as it looked in this device's settings: what differs from it
    /// now was changed here.
    var local = SyncLocal()
    /// This device's tunnel (its id) for each tunnel of the document.
    public var links: [String: String] = [:]
    /// Links that say no more than that the person chose a tunnel of this
    /// device in place of one it lacked.
    var picked: [String: String] = [:]
    /// nil: this device does not share its tunnels.
    var vault: VaultState?
    /// This device's tunnels (their ids) that the person saves in iCloud, and
    /// those that came from there. nil: kept by an app that shared them all.
    var saved: Set<String>?
    /// What the document calls this device (OwnTunnels).
    var device: String?
    /// The highest number that this device gave a change (SyncHistory).
    var counted: Int?
    /// The tunnels a policy, folder or the global settings used for this
    /// device alone after the last round.
    var own: [OwnTunnels.Item: Set<String>] = [:]
    /// What was kept on this device then (SyncHere).
    var here: Set<SyncedItem>?
    /// Something was, also only some rules.
    var keeps: Bool?
    /// Routers (keys) of profiles (uids) on all devices that a profile kept here
    /// has in their place.
    var lent: [String: Set<String>]?
    /// Policies on all devices whose changes here wait.
    var held: [String: HeldPolicy]?
    /// While the document is from before exits: those after the last round
    /// (ClientConfig.exitsOnly). Those of a
    /// policy whose change is not in iCloud yet are left out: all that differs
    /// from `local` is still to be said.
    var exits: ClientConfig?
    /// `exits` as they were before the changes that are not in iCloud yet.
    var exitsBefore: ClientConfig?

    public init() {}

    /// The helper took the round's settings and gave them back as `config`:
    /// it made exits where iCloud changed something, and wrote the older
    /// settings by them. Nobody changed that. waiting: SyncRound.waiting.
    mutating func took(_ config: ClientConfig, waiting: Set<String> = []) {
        guard config.useExits == true, base?.byExits != true else { return }
        exits = config.exitsOnly(but: waiting)
        let now = SyncLocal(config).policies.byKey("uid")
        for i in local.policies.indices {
            let uid = local.policies[i].text("uid") ?? ""
            guard !waiting.contains(uid), let has = now[uid] else { continue }
            for key in SyncFields.older { local.policies[i][key] = has[key] }
        }
    }

    /// Also what an older app kept, which lacks the newer parts: a sync that
    /// forgets where it was goes off. It also wrote empty parts of content rules,
    /// which would look like changes of this device.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        base = try c.decodeIfPresent(SyncDoc.self, forKey: .base)?.tidied
        local = try c.decode(SyncLocal.self, forKey: .local).tidied
        links = try c.decode([String: String].self, forKey: .links)
        picked = try c.decodeIfPresent([String: String].self, forKey: .picked) ?? [:]
        vault = try c.decodeIfPresent(VaultState.self, forKey: .vault)
        saved = try c.decodeIfPresent(Set<String>.self, forKey: .saved)
        device = try c.decodeIfPresent(String.self, forKey: .device)
        counted = try c.decodeIfPresent(Int.self, forKey: .counted)
        own = try c.decodeIfPresent([OwnTunnels.Item: Set<String>].self, forKey: .own) ?? [:]
        here = try c.decodeIfPresent(Set<SyncedItem>.self, forKey: .here)
        keeps = try c.decodeIfPresent(Bool.self, forKey: .keeps)
        lent = try c.decodeIfPresent([String: Set<String>].self, forKey: .lent)
        held = try c.decodeIfPresent([String: HeldPolicy].self, forKey: .held)?.mapValues { HeldPolicy(doc: $0.doc.tidied, local: $0.local.tidied, stars: $0.stars) }
        exits = try c.decodeIfPresent(ClientConfig.self, forKey: .exits)
        exitsBefore = try c.decodeIfPresent(ClientConfig.self, forKey: .exitsBefore)
    }
}

/// The part of a device's settings that is shared, with uids for policies
/// and profiles, and tunnels still by this device's ids.
struct SyncLocal: Codable, Equatable, Sendable {
    var policies: [SyncFields] = []
    var profiles: [SyncFields] = []
    var folders: [SyncFields] = []
    var lists: [SyncFields] = []
    @NullAsEmpty var mitmLists: [SyncFields] = []
    @NullAsEmpty var extensions: [SyncFields] = []
    @NullAsEmpty var exits: [SyncFields] = []
    var global: SyncFields = [:]
    var dns: SyncFields?
    var defaultProfile: String?
    /// The saved routers' keys.
    var routers: Set<String> = []

    var tidied: SyncLocal {
        var l = self
        for list in [\SyncLocal.policies, \.profiles, \.folders, \.lists, \.mitmLists, \.extensions, \.exits] { l[keyPath: list] = l[keyPath: list].map(\.tidied) }
        return l
    }

    init() {}

    /// Everything but what a router brought: each device gets that from the
    /// router itself. Policies and profiles need their uids.
    /// - Parameter byExits: in the words of a document that has exits.
    init(_ c: ClientConfig, byExits: Bool = false) { self.init(c, but: FromRouters(c), byExits: byExits) }

    init(_ c: ClientConfig, but brought: FromRouters, byExits: Bool = false) {
        let own = c.policies.filter { !brought.policies.contains($0.id) }
        let named = c.profiles.filter { !brought.profiles.contains($0.id) }
        policies = own.map { p in
            var f = SyncFields(of: p).without(["id", "mitm_held", "mitm_agreed", "exit"])
            if byExits { return f.naming(p, in: c, profiles: named) }
            if c.killsOnlyHere(p) { f["kill_switch"] = .bool(false) }
            return f
        }
        folders = c.folders.filter { !brought.folders.contains($0.name) }.map(SyncFields.init(of:))
        if byExits {
            folders = folders.map { $0.without(SyncFields.olderOfFolder) }
            exits = c.exits.filter { $0.uid != nil }.map(SyncFields.init(exit:))
        }
        lists = c.ruleLists.filter { !brought.lists.contains($0.name) }.map(SyncFields.init(of:))
        // What waits for a yes, or got a no, is about this device alone, and so
        // is a list that stays for a router's policy (SyncApply).
        mitmLists = c.mitmLists.filter { $0.onlyHere != true }.map { SyncFields(of: $0).without(["waiting", "skipped"]) }
        extensions = c.extensions.filter { $0.from == nil }.map(SyncFields.init(of:))
        // Of an exit's policy it says nothing, and a router's keeps to its own.
        global = byExits ? [:] : c.global.map(SyncFields.init(of:)) ?? [:]
        dns = byExits ? .dns(of: c) : nil
        routers = Set(c.routers.map(\.key))
        let uids = Dictionary(own.compactMap { p in p.uid.map { (p.id, $0) } }, uniquingKeysWith: { a, _ in a })
        for p in c.profiles where !brought.profiles.contains(p.id) {
            // Its exits are with the policies.
            var f = SyncFields(of: p).without(["id", "exits", "beside"])
            f.set("policies", p.policies.compactMap { uids[$0] })
            profiles.append(f)
            if p.id == c.defaultProfile { defaultProfile = p.uid }
        }
    }
}

extension SyncFields {
    /// It came from a router (RouterSource).
    var isRouters: Bool { self["from"] != nil }

    func without(_ keys: Set<String>) -> SyncFields { filter { !keys.contains($0.key) } }

    /// A policy's settings that its exit replaces (Policy.withoutOlder).
    static let older: Set<String> = ["action", "tunnels", "kill_switch", "router_policy", "router_policies", "leak", "via", "via_fallback",
                                     "at_routers", "other_routers", "expected_country", "selection", "missing"]

    /// The keys of the routers a policy names.
    var routersNamed: [String] {
        let places = self["at_routers"]?.fields ?? [:]
        let through = ([self, self["other_routers"]?.fields ?? [:]] + places.values.compactMap(\.fields)).compactMap { $0.text("via") }
        return places.keys.sorted() + through + [text("router")].compactMap { $0 }
    }

    /// The document's tunnels that this device lacks.
    var missingTunnels: [String] {
        guard case .array(let list)? = self["missing"] else { return [] }
        return list.compactMap(\.fields).filter { $0.text("kind") == Missing.tunnel && !$0.isElsewhere }.compactMap { $0.text("id") }
    }

    private var isElsewhere: Bool { (try? decoded(Missing.self))?.isElsewhere == true }

    /// It waits for a tunnel in the place of another device's own.
    var waits: Bool {
        guard case .array(let list)? = self["missing"] else { return false }
        return list.compactMap(\.fields).contains(where: \.isElsewhere)
    }
}

/// What of a device's settings a router brought (`from`): it stays out of
/// iCloud, and a round leaves it alone.
struct FromRouters {
    let policies: Set<Int>
    let profiles: Set<Int>
    let lists: Set<String>
    /// The folders of routers' policies, and (an older helper's) those with
    /// policies in them that are all of a router.
    let folders: Set<String>

    init(_ c: ClientConfig) {
        let brought = Set(c.policies.filter { SyncFields(of: $0).isRouters }.map(\.id))
        policies = brought
        profiles = Set(c.profiles.filter { SyncFields(of: $0).isRouters }.map(\.id))
        lists = Set(c.ruleLists.filter { SyncFields(of: $0).isRouters }.map(\.name))
        var with = Set<String>(), own = Set<String>()
        for p in c.policies {
            for f in c.folderChain(p.folder) {
                if brought.contains(p.id) { with.insert(f.name) } else { own.insert(f.name) }
            }
        }
        folders = with.subtracting(own).union(c.folders.filter { $0.from != nil }.map(\.name))
    }
}

extension ClientConfig {
    /// Makes room for folders of these names from other devices: a router's
    /// folder, which is only on this one, gets another name.
    mutating func renameRoutersFolders(but names: Set<String>) {
        for i in folders.indices where folders[i].from != nil && names.contains(folders[i].name) {
            let old = folders[i].name
            var n = 2
            while names.contains("\(old) \(n)") || folders.contains(where: { $0.name == "\(old) \(n)" }) { n += 1 }
            folders[i].name = "\(old) \(n)"
            for j in policies.indices where policies[j].folder == old && policies[j].from != nil { policies[j].folder = folders[i].name }
        }
    }

    /// The same for a router's rule lists, or the policies from other devices
    /// would use the router's list instead of their own.
    mutating func renameRoutersLists(but names: Set<String>) {
        var taken = names.union(ruleLists.map(\.name))
        for i in ruleLists.indices where names.contains(ruleLists[i].name) {
            guard let router = ruleLists[i].from?.router else { continue }
            let old = ruleLists[i].name
            var n = 1
            while !taken.insert(ruleLists[i].name).inserted {
                n += 1
                ruleLists[i].name = "\(old) \(n)"
            }
            for j in policies.indices where policies[j].from?.router == router {
                policies[j].renameLists([old: ruleLists[i].name])
            }
        }
    }

    /// Gives every policy, profile and exit that has none its uid. The second of
    /// two with the same one is a copy, so a new one.
    public mutating func fillUIDs(_ new: () -> String = { UUID().uuidString.lowercased() }) {
        func whole(_ uids: [String?]) -> Bool { !uids.contains { $0?.isEmpty ?? true } && Set(uids).count == uids.count }
        if whole(policies.map(\.uid)), whole(profiles.map(\.uid)), whole(exits.map(\.uid)) { return }
        let brought = FromRouters(self)
        var seen = Set<String>()
        for i in policies.indices where !brought.policies.contains(policies[i].id) {
            if let u = policies[i].uid, !u.isEmpty, seen.insert(u).inserted { continue }
            policies[i].uid = new()
        }
        seen = []
        for i in profiles.indices where !brought.profiles.contains(profiles[i].id) {
            if let u = profiles[i].uid, !u.isEmpty, seen.insert(u).inserted { continue }
            profiles[i].uid = new()
        }
        seen = []
        for i in exits.indices {
            if let u = exits[i].uid, !u.isEmpty, seen.insert(u).inserted { continue }
            exits[i].uid = new()
        }
    }
}

extension ClientConfig {
    /// The tunnels of the person's other devices that policies here name and
    /// this device lacks.
    public var missingTunnels: [Missing] {
        var seen = Set<String>()
        var all: [Missing] = global?.missing ?? []
        for f in folders { all += f.missing ?? [] }
        for p in policies { all += p.missing ?? [] }
        for e in exits { all += e.missing ?? [] }
        return all.filter { m in m.kind == Missing.tunnel && !m.isElsewhere && m.id.map { seen.insert($0).inserted } == true }
    }

    /// After an edit made here to `old`: what a policy lacked goes when the
    /// edit settled it. One that is left without any way stays blocked.
    public mutating func tidyMissing(since old: ClientConfig) {
        /// Chosen now, whatever other devices use there.
        func chosen(_ tunnels: [String]?, _ list: inout [Missing]?) {
            guard tunnels?.isEmpty == false, list?.contains(where: \.isElsewhere) == true else { return }
            list?.removeAll(where: \.isElsewhere)
            if list?.isEmpty == true { list = nil }
        }
        for i in policies.indices { chosen(policies[i].tunnels, &policies[i].missing) }
        for i in folders.indices { chosen(folders[i].tunnels, &folders[i].missing) }
        if global != nil { chosen(global?.tunnels, &global!.missing) }
        for i in policies.indices {
            guard let was = old.policies.first(where: { $0.id == policies[i].id }),
                  !(old.effective(was).missing ?? []).isEmpty else { continue }
            let p = policies[i], gone = was.routersNamed.subtracting(p.routersNamed)
            let left = (p.missing ?? []).filter { m in
                m.kind != Missing.choice && !(m.kind == Missing.router && m.id.map(gone.contains) == true)
            }
            policies[i].missing = left.isEmpty ? nil : left
            let uses = effective(policies[i])
            if (uses.missing ?? []).isEmpty, uses.tunnels.isEmpty && lacksWay(p) || staysBlocked(p, after: was) {
                policies[i].missing = [Missing(kind: Missing.choice)]
            }
        }
    }

    /// Without a tunnel it has nowhere to send its traffic, or would send it
    /// out directly though nobody chose that.
    func lacksWay(_ p: Policy) -> Bool {
        p.awayAction == .tunnel ? mode != Mode.connected || !routerCarries(p) : handsToNoTunnel(p)
    }

    /// The policies whose traffic can go through a tunnel, their own or an
    /// inherited one.
    public func policies(through tunnelID: String) -> [String] {
        policies.filter { effective($0).tunnels.contains(tunnelID) }.map(\.name)
    }
}

extension Policy {
    fileprivate var routersNamed: Set<String> {
        let places = [Place(action: awayAction, via: via), otherRouters ?? Place()] + (atRouters ?? [:]).values
        return Set(places.compactMap(\.via)).union((atRouters ?? [:]).keys)
    }
}
