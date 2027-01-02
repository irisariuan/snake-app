import Foundation

// The helper's JSON, as snake-core writes it (config/config.go,
// daemon/daemon.go, engine/engine.go, decide/decide.go). Go writes an
// empty list as null, so every list here reads null as empty.

/// A list that reads a missing or null value as empty.
@propertyWrapper
public struct NullAsEmpty<Element: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public var wrappedValue: [Element]

    public init(wrappedValue: [Element] = []) { self.wrappedValue = wrappedValue }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        wrappedValue = c.decodeNil() ? [] : try c.decode([Element].self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    public func decode<E>(_ type: NullAsEmpty<E>.Type, forKey key: Key) throws -> NullAsEmpty<E> {
        try decodeIfPresent(type, forKey: key) ?? NullAsEmpty()
    }
}

/// A switch that is off where the settings do not say.
@propertyWrapper
public struct MissingAsOff: Codable, Equatable, Sendable {
    public var wrappedValue: Bool

    public init(wrappedValue: Bool = false) { self.wrappedValue = wrappedValue }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        wrappedValue = c.decodeNil() ? false : try c.decode(Bool.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    public func decode(_ type: MissingAsOff.Type, forKey key: Key) throws -> MissingAsOff {
        try decodeIfPresent(type, forKey: key) ?? MissingAsOff()
    }
}

public enum Mode {
    public static let isolated = "isolated"
    public static let connected = "connected"
}

public enum Action: String, CaseIterable, Identifiable, Sendable {
    case tunnel, direct, block
    public var id: String { rawValue }
}

public enum TunnelType {
    public static let wireGuard = "wireguard"
    public static let openVPN = "openvpn"
    public static let snakey = "snakey"
}

public struct Tunnel: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var type: String
    public var enabled: Bool
    public var conf: String
    public var username: String?
    public var password: String?
    /// Connects straight to the furthest snakey server behind this one
    /// that allows it (nil: off).
    public var fastHop: Bool?

    enum CodingKeys: String, CodingKey {
        case id, name, type, enabled, conf, username, password
        case fastHop = "fast_hop"
    }

    public init(id: String, name: String, type: String, enabled: Bool = true, conf: String,
                username: String? = nil, password: String? = nil) {
        self.id = id
        self.name = name
        self.type = type
        self.enabled = enabled
        self.conf = conf
        self.username = username
        self.password = password
    }
}

public struct Policy: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    public var enabled: Bool
    /// tunnel (also when missing), direct or block.
    public var action: String?
    @NullAsEmpty public var tunnels: [String] = []
    public var killSwitch: Bool?
    /// Connected mode: the name of the router's policy this traffic
    /// follows on the home network.
    public var routerPolicy: String?
    /// Connected mode, per group of saved routers: group -> router policy.
    /// An empty name lets that group's routers route this traffic by
    /// themselves. Groups not listed use routerPolicy.
    public var groupPolicies: [String: String]?
    @NullAsEmpty public var apps: [String] = []
    @NullAsEmpty public var excludeApps: [String] = []
    @NullAsEmpty public var domains: [String] = []
    @NullAsEmpty public var asns: [Int] = []
    @NullAsEmpty public var cidrs: [String] = []
    @NullAsEmpty public var lists: [String] = []
    /// Leak protection, like the router's policy options.
    public var leak: Leak?
    /// The saved router's key when the action away is "via".
    public var via: String?
    /// "tunnels" (nil too) or "block": what "via" does while the
    /// router's tunnel does not work.
    public var viaFallback: String?
    /// What the policy does on a saved router's network, by the router's key.
    public var atRouters: [String: Place]?
    /// What it does at saved routers not in atRouters.
    public var otherRouters: Place?
    /// Every destination of its apps but the networks the device is on. The
    /// policy's own rules are not used meanwhile.
    public var allTraffic: Bool?
    /// With allTraffic, its rules are used all the same, but only to block
    /// and to leave out.
    public var allTrafficRules: Bool?
    /// The router it is followed from (Follow.swift); nil: the person's own.
    public var from: Origin?
    /// Its folder in the list.
    public var folder: String?
    /// The country (two letters) its connections must come out in: a tunnel
    /// known to come out elsewhere is not used. Nil: any.
    public var country: String?
    /// How it chooses among its tunnels: nil in their order, "latency" the
    /// one that answers fastest, "speed" the one with the fastest downloads,
    /// "balanced" by both.
    public var selection: String?

    /// What an app sees of a connection this policy blocks: nil refused at
    /// once, "pretend" opened and never answered.
    public var dropMode: String?
    /// Its identity on all of the person's devices (`id` is a number of this
    /// one); nil: it has none yet.
    public var uid: String?
    /// What it uses on another device and this one lacks: its traffic is
    /// refused rather than sent out directly.
    public var missing: [Missing]?
    /// The rules of its MITM tab: what Snake opens of the connections it
    /// takes while HTTPS interception is on.
    @NullAsEmpty public var mitm: [String] = []
    /// Its content rules, which that tab has too (interception of its own).
    @NullAsEmpty public var content: [ContentRule] = []
    /// The MITM rule lists it uses, by name (MITMLists.swift).
    @NullAsEmpty public var mitmLists: [String] = []
    /// Snake also opens the sites of its other rules that need interception
    /// (NeededSite). Sent also when off: without it the helper keeps the one
    /// it has.
    @MissingAsOff public var mitmAuto: Bool = false
    /// All of these came from another device: not used until the person says so.
    public var mitmHeld: Bool?
    /// What is used meanwhile (MITMAgreed.swift). When it is missing while they
    /// wait, the helper keeps what it has; an empty one takes that away.
    public var mitmAgreed: MITMAgreed?
    /// The exit it has where a profile says no other (Exits.swift).
    public var exit: String?
    /// Kept on this device (Sync/OnlyHere.swift).
    public var onlyHere: Bool?
    /// Its lines that are kept so, while the rest is on all devices.
    public var rulesHere: RulesHere?

    /// Blocked connections stay silent (dropMode).
    public var pretends: Bool {
        get { dropMode == "pretend" }
        set { dropMode = newValue ? "pretend" : nil }
    }

    /// selection as a picker's value: "" for the order of the tunnels.
    public var useFirst: String {
        get { selection == "priority" ? "" : selection ?? "" }
        set { if newValue != useFirst { selection = newValue.isEmpty ? nil : newValue } }
    }

    /// It goes by the order of its tunnels, not by what they measure.
    public var ordered: Bool { useFirst.isEmpty }

    enum CodingKeys: String, CodingKey {
        case id, name, enabled, action, tunnels, selection
        case killSwitch = "kill_switch"
        case routerPolicy = "router_policy"
        case groupPolicies = "router_policies"
        case apps
        case excludeApps = "exclude_apps"
        case domains, asns, cidrs, lists, leak, via
        case viaFallback = "via_fallback"
        case atRouters = "at_routers"
        case otherRouters = "other_routers"
        case allTraffic = "all_traffic"
        case allTrafficRules = "all_traffic_rules"
        case from, folder
        case country = "expected_country"
        case dropMode = "drop_mode"
        case uid, missing, mitm, content, exit
        case mitmLists = "mitm_lists"
        case mitmAuto = "mitm_auto"
        case mitmHeld = "mitm_held"
        case mitmAgreed = "mitm_agreed"
        case onlyHere = "only_here"
        case rulesHere = "rules_here"
    }

    public init(id: Int, name: String, enabled: Bool = true) {
        self.id = id
        self.name = name
        self.enabled = enabled
    }

    public var kind: Action {
        get { Action(rawValue: action ?? "") ?? .tunnel }
        set { action = newValue == .tunnel ? nil : newValue.rawValue }
    }
}

/// A tunnel or saved router that a policy, folder or the Default page brought
/// from another device uses, and this device lacks (snake-core config.Missing).
public struct Missing: Codable, Equatable, Hashable, Sendable {
    public static let tunnel = "tunnel", router = "router"
    /// The policy names no way that this device can use.
    public static let choice = "choice"

    public var kind: String
    /// Of a tunnel: its id among the synced ones (SyncDoc.tunnels); of a
    /// router: its key.
    public var id: String?
    public var name: String?
    public var type: String?

    public init(kind: String, id: String? = nil, name: String? = nil, type: String? = nil) {
        self.kind = kind
        self.id = id
        self.name = name
        self.type = type
    }
}

/// What a policy does at one place (away, at a saved router).
public enum PlaceAction: String, CaseIterable, Identifiable, Sendable {
    /// The policy's own tunnels, in order.
    case tunnel
    /// Handed to a saved router, which routes it by its own rules.
    case via
    case direct
    case block
    /// At a router: that router's policy carries it.
    case routerPolicy = "router_policy"
    /// At a router: out as it is, the router's own rules apply.
    case routerDecides = "router_decides"
    public var id: String { rawValue }
}

/// A policy's choice for one place.
public struct Place: Codable, Equatable, Hashable, Sendable {
    /// PlaceAction raw value; nil at a router: as "other routers" says.
    public var action: String?
    /// The saved router's key for "via".
    public var via: String?
    /// The router's policy for "router_policy".
    public var routerPolicy: String?
    /// The tunnel picked in that policy, by its id at the router; nil: the
    /// one the router's policy uses.
    public var routerTunnel: String?

    enum CodingKeys: String, CodingKey {
        case action, via
        case routerPolicy = "router_policy"
        case routerTunnel = "router_tunnel"
    }

    public init(action: PlaceAction? = nil, via: String? = nil, routerPolicy: String? = nil, routerTunnel: String? = nil) {
        self.action = action?.rawValue
        self.via = via
        self.routerPolicy = routerPolicy
        self.routerTunnel = routerTunnel
    }

    /// Uses one of the router's policies; the tunnel was picked in one
    /// policy and means nothing in another.
    public mutating func choose(routerPolicy name: String?) {
        if name != routerPolicy { routerTunnel = nil }
        routerPolicy = name
    }

    public var kind: PlaceAction? { action.flatMap(PlaceAction.init(rawValue:)) }
}

/// What the global settings and a folder give the policies under them,
/// field by field, unless the level below sets it.
public struct PolicySettings: Codable, Equatable, Sendable {
    public var tunnels: [String]?
    public var killSwitch: Bool?
    public var leak: Leak?
    /// The tunnels of these settings that this device lacks.
    public var missing: [Missing]?

    enum CodingKeys: String, CodingKey {
        case tunnels
        case killSwitch = "kill_switch"
        case leak, missing
    }

    public init() {}

    public var isEmpty: Bool {
        (tunnels ?? []).isEmpty && killSwitch == nil && (leak?.isEmpty ?? true) && (missing ?? []).isEmpty
    }
}

/// A folder of policies, with settings its policies inherit.
public struct Folder: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    public var off: Bool?
    /// The folder this one is in (nil: the top level). Settings come from
    /// the innermost folder out; a folder that is off turns off all in it.
    public var parent: String?
    /// For a folder with no policies in it (at any depth): how many
    /// policies come before it in the list, which places it.
    public var at: Int?
    public var tunnels: [String]?
    public var killSwitch: Bool?
    public var leak: Leak?
    public var missing: [Missing]?
    /// The folder of the policies that follow a router: it holds those and
    /// nothing else (Follow.swift).
    public var from: Origin?
    /// Kept on this device, with all in it (Sync/OnlyHere.swift).
    public var onlyHere: Bool?

    enum CodingKeys: String, CodingKey {
        case name, off, parent, at, tunnels, from
        case onlyHere = "only_here"
        case killSwitch = "kill_switch"
        case leak, missing
    }

    public init(name: String) { self.name = name }

    public var id: String { name }

    public var settings: PolicySettings {
        get {
            var s = PolicySettings()
            s.tunnels = tunnels
            s.killSwitch = killSwitch
            s.leak = leak
            s.missing = missing
            return s
        }
        set {
            tunnels = (newValue.tunnels ?? []).isEmpty ? nil : newValue.tunnels
            killSwitch = newValue.killSwitch
            leak = (newValue.leak?.isEmpty ?? true) ? nil : newValue.leak
            missing = (newValue.missing ?? []).isEmpty ? nil : newValue.missing
        }
    }
}

/// Leak protection of a policy: it covers the policy's apps (every app
/// when the policy names none) while the policy uses a tunnel.
public struct Leak: Codable, Equatable, Sendable {
    /// Resolver asked through the tunnel instead of the one the tunnel's server announced.
    public var dnsServer: String?
    /// How that one is asked: "dot" (over TLS), "doh" (over HTTPS), nil
    /// unencrypted; the name on its certificate and the path of DNS over
    /// HTTPS, nil the usual ones. They go with dnsServer (DNSChoice).
    public var dnsProtocol: String?
    public var dnsTLSName: String?
    public var dnsDoHPath: String?
    public var blockDoT: Bool?
    public var blockDoH: Bool?
    /// blockDoT / blockDoH was chosen for this policy or folder, so it wins
    /// over the device-wide mode too (ClientConfig.dotMode, dohMode).
    /// Without it "block for all" and "allow for all" win over the value.
    public var ownDoT: Bool?
    public var ownDoH: Bool?
    /// Whether Firefox and iCloud Private Relay are asked to use plain DNS,
    /// for this policy's lookups. nil: as the level above.
    public var dohCanary: Bool?
    public var blockQUIC: Bool?
    /// Calls (WebRTC) an app begins while it is connected to the policy's
    /// sites go the policy's way.
    public var webRTC: Bool?
    /// nil: IPv6 through the tunnel where it can carry it; "block": refused.
    public var ipv6: String?

    enum CodingKeys: String, CodingKey {
        case dnsServer = "dns_server"
        case dnsProtocol = "dns_protocol"
        case dnsTLSName = "dns_tls_name"
        case dnsDoHPath = "dns_doh_path"
        case blockDoT = "block_dot"
        case blockDoH = "block_doh"
        case ownDoT = "own_dot"
        case ownDoH = "own_doh"
        case dohCanary = "doh_canary"
        case blockQUIC = "block_quic"
        case webRTC = "webrtc"
        case ipv6
    }

    public init() {}

    public var isEmpty: Bool { self == Leak() }
}

/// A named set of rules that policies can use (RuleLists.swift).
public struct RuleList: Codable, Equatable, Sendable {
    public var name: String
    public var description: String?
    public var source: String?
    @NullAsEmpty public var domains: [String] = []
    @NullAsEmpty public var asns: [Int] = []
    @NullAsEmpty public var cidrs: [String] = []
    /// The router it is followed from (Follow.swift).
    public var from: Origin?
    /// Kept on this device (Sync/OnlyHere.swift).
    public var onlyHere: Bool?

    enum CodingKeys: String, CodingKey {
        case name, description, source, domains, asns, cidrs, from
        case onlyHere = "only_here"
    }

    public init(name: String) { self.name = name }
}

/// A saved router of connected mode: its public key, which is what
/// makes a network one of "my routers", its one group and free tags.
public struct RouterLink: Codable, Equatable, Identifiable, Sendable {
    public var key: String
    public var name: String?
    public var port: Int?
    /// The router's one group (Home, Office). Policies can choose a router
    /// policy per group.
    public var group: String?
    /// Labels for finding routers; they change no routing.
    @NullAsEmpty public var tags: [String] = []
    /// Per policy of this Mac (its id as text): the policy of this router
    /// that carries it on this router's network. Missing or empty: the
    /// router routes it by itself.
    public var policies: [String: String]?
    /// The names of the policies this router offered when last seen.
    public var offered: [String]?
    /// This Mac's tunnel that ends at the router, for policies that hand
    /// their traffic to it away from its network.
    public var tunnel: String?

    public var id: String { key }

    public init(key: String, name: String? = nil, port: Int? = nil, group: String? = nil, tags: [String] = []) {
        self.key = key
        self.name = name
        self.port = port
        self.group = group
        self.tags = tags
    }
}

/// A policy the router offers to devices.
public struct RouterPolicy: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    public var tag: Int
    @NullAsEmpty public var tunnels: [String] = []
    /// Only some devices may use it.
    public var restricted: Bool?
    /// The tunnel it uses right now, by id.
    public var active: String?
    /// The tunnels a device may pick for its own connections (none from
    /// an older router or helper).
    @NullAsEmpty public var choices: [RouterChoice] = []

    public func choice(_ tunnel: String?) -> RouterChoice? { choices.first { $0.tunnel == tunnel } }

    /// The tunnel it uses right now, as shown, when the router names it: it
    /// names only the tunnels a device may pick.
    public var activeLabel: String? { active.flatMap(choice)?.label }
}

/// A tunnel of a router's policy that a device may pick.
public struct RouterChoice: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var tunnel: String
    public var name: String?
    /// The tunnel that carries this pick right now: another one while the
    /// picked one cannot be used.
    public var active: String?

    public var label: String { Tunnel.routerLabel(id: tunnel, name: name) }
    public var usable: Bool { active == tunnel }
}

/// The state of connected mode, as the helper reports it.
public struct HomeStatus: Codable, Equatable, Sendable {
    public static let off = "off"
    public static let away = "away"
    public static let found = "found"
    public static let home = "home"

    /// off (isolated mode), away, found (a snake router is here but it
    /// is not the saved one) or home.
    public var state: String
    public var router: String?
    public var key: String?
    public var fingerprint: String?
    public var version: String?
    @NullAsEmpty public var policies: [RouterPolicy] = []

    /// The policy a place uses, as the router at hand offers it; nil when
    /// this is not that router's network. An empty key: any saved router.
    public func offered(_ place: Place, at key: String) -> RouterPolicy? {
        guard state == HomeStatus.home, key.isEmpty || key == self.key, let name = place.routerPolicy else { return nil }
        return policies.first { $0.name == name }
    }

    /// "tag", "register" or nil when neither works.
    public var marking: String?
    /// Router policies the configuration names that the router does not offer.
    @NullAsEmpty public var missing: [String] = []
    public var error: String?
    /// Whether the helper has looked at the network since it began to
    /// route (nil: an older helper). Until then "away" is only a guess.
    public var checked: Looked?

    /// The helper's time of its last look, read only as whether there was
    /// one: the time changes with every look, and the app would draw
    /// everything again each time.
    public struct Looked: Codable, Equatable, Sendable {
        public var ever: Bool

        public init(from decoder: Decoder) throws {
            // Go's zero time: no look yet.
            ever = try !decoder.singleValueContainer().decode(String.self).hasPrefix("0001-")
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            try c.encode(ever ? "1970-01-01T00:00:00Z" : "0001-01-01T00:00:00Z")
        }
    }

    /// The saved router's name and group, when the router here is saved.
    public var name: String?
    public var group: String?
}

public struct ClientConfig: Codable, Equatable, Sendable {
    public var version: Int
    public var mode: String
    @NullAsEmpty public var tunnels: [Tunnel] = []
    @NullAsEmpty public var policies: [Policy] = []
    @NullAsEmpty public var ruleLists: [RuleList] = []
    /// Always sent, also empty, as the extensions below.
    @NullAsEmpty public var mitmLists: [MITMList] = []
    /// Always sent, also empty: a helper keeps them when an app leaves them out.
    @NullAsEmpty public var extensions: [ExtensionCode] = []
    /// The saved routers of connected mode.
    @NullAsEmpty public var routers: [RouterLink] = []
    /// Where to look for a router that is not saved yet (nil: 8444).
    public var routerPort: Int?
    /// The one saved router of older versions; see moveOldRouter.
    public var router: RouterLink?
    /// Device-wide DNS over TLS / known DNS over HTTPS (EncryptedDNS.Mode
    /// raw values; nil: each policy decides).
    public var blockDoT: String?
    public var blockDoH: String?
    /// Canary names answered "no such name" (nil: on).
    public var dohCanary: Bool?
    /// The lists the two settings above go by (nil: the built-in ones).
    public var dnsLists: DNSLists?
    /// Connections whose address was not looked up here go by the server
    /// name they begin with (nil: off).
    public var sniffSNI: Bool?
    /// HTTPS interception (nil: never set; see `intercepts`).
    public var mitm: Interception?
    /// The helper's own mark, set while there are rules for sites
    /// (Policy.mitm): their values are written with
    /// quotation marks. Only kept here, as every setting it knows must be
    /// (see `newer`).
    public var quotedSites: Bool?
    /// The same for "*" and "**" in them, which once meant one thing.
    public var namedStars: Bool?
    /// The tunnel (id) that asks lookups no policy takes; nil: directly.
    public var otherDNS: String?
    /// Settings the folders and policies inherit.
    public var global: PolicySettings?
    @NullAsEmpty public var folders: [Folder] = []
    /// Named sets of the policies above (none: every policy runs).
    @NullAsEmpty public var profiles: [Profile] = []
    /// The profile (id) that runs away from routers linked to a profile.
    public var defaultProfile: Int?
    /// The profile (id) picked by hand; nil switches by router.
    public var profilePick: Int?
    /// true: a policy's on/off belongs to each profile (Profile.policies
    /// is the set that is on in it). nil: an older app's configuration,
    /// see adoptProfileSwitches().
    public var profileSwitches: Bool?
    /// Where policies send what they catch (Exits.swift).
    @NullAsEmpty public var exits: [Exit] = []
    /// true: every policy has an exit. The helper makes them of the older
    /// settings when this is saved the first time.
    public var useExits: Bool?
    /// Sent with a save, never read (asSent).
    var exitsKnown: Bool?
    /// The same for what is only on this device.
    var onlyHereKnown: Bool?
    /// What changed here was said in the settings from before exits, as iCloud
    /// has them (asSent). Not part of the settings.
    public var olderWords = false
    /// The sync put these together from several devices, and nobody is there to correct
    /// them (`?synced=1`). Not part of the settings.
    public var synced = false
    /// Which of the helper's settings these are, or were made from (nil:
    /// it does not say). Not part of the settings themselves.
    public var revision: String?
    /// Read from a helper that knows settings this app does not: saving
    /// these would remove them.
    public var newer = false

    enum CodingKeys: String, CodingKey {
        case version, mode, tunnels, policies
        case ruleLists = "rule_lists"
        case mitmLists = "mitm_lists"
        case extensions, routers
        case routerPort = "router_port"
        case router
        case blockDoT = "block_dot"
        case blockDoH = "block_doh"
        case dohCanary = "doh_canary"
        case dnsLists = "dns_lists"
        case sniffSNI = "sniff_sni"
        case mitm
        case quotedSites = "quoted_sites"
        case namedStars = "named_stars"
        case otherDNS = "other_dns"
        case global, folders, profiles
        case defaultProfile = "default_profile"
        case profilePick = "profile_pick"
        case profileSwitches = "profile_switches"
        case exits
        case useExits = "use_exits"
        case exitsKnown = "exits_known"
        case onlyHereKnown = "only_here_known"
    }

    public init() {
        version = 1
        mode = Mode.isolated
    }
}

public struct TunnelStatus: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var type: String
    public var running: Bool
    public var error: String?
    /// The snake a connected snakey tunnel uses: Mamba, Viper or Boa.
    public var `protocol`: String?
    public var lastHandshake: Date?
    public var rx: UInt64
    public var tx: UInt64
    /// What the checks found (nil: none yet, or an older helper).
    public var health: TunnelHealth?

    enum CodingKeys: String, CodingKey {
        case id, name, type, running, error, `protocol`
        case lastHandshake = "last_handshake"
        case rx, tx, health
    }

    /// Restarting: closed and opening again (POST /v1/tunnels/{id}/restart).
    public var isRestarting: Bool { error == "restarting" }
}

public struct Totals: Codable, Equatable, Sendable {
    public var direct: UInt64 = 0
    public var tunnel: UInt64 = 0
    public var blocked: UInt64 = 0
    public var failed: UInt64 = 0
    public var dns: UInt64 = 0
    /// Of the connections above, those that came through macOS's network
    /// extension (nil: an older helper, which cannot take them).
    public var fromExtension: UInt64?

    // The Go struct has no JSON names, so the field names are used.
    enum CodingKeys: String, CodingKey {
        case direct = "Direct"
        case tunnel = "Tunnel"
        case blocked = "Blocked"
        case failed = "Failed"
        case dns = "DNS"
        case fromExtension = "Extension"
    }

    public init() {}
}

public struct HelperStatus: Codable, Equatable, Sendable {
    public var version: String
    /// SHA-256 of the helper's program file (nil: an older helper that does not say).
    public var build: String?
    public var mode: String
    public var interface: String
    @NullAsEmpty public var tunnels: [TunnelStatus] = []
    /// Whether this helper was built with OpenVPN inside (nil: an older helper that does not say).
    public var openvpn: Bool?
    /// Whether this helper can make and run snakey tunnels (nil: an older helper that does not say).
    public var snakey: Bool?
    /// Connected mode (nil: an older helper without it).
    public var home: HomeStatus?
    /// The names of the policies each saved router offers, by its key, as
    /// last seen; a router not seen yet is absent (nil: none was, or an
    /// older helper).
    public var routerPolicies: [String: [String]]?
    /// The helper runs but routes nothing: Snake was quit (nil: routing, or an older helper).
    public var stopped: Bool?
    /// The device has no network: the tunnels wait for one (nil: it has one, or an older helper).
    public var offline: Bool?
    /// The running pause (nil: not paused, or an older helper).
    public var paused: PauseStatus?
    /// The profile running now (nil: every policy runs, or an older helper).
    public var profile: ProfileStatus?
    /// How each policy's connections go right now (nil: an older helper).
    public var policies: [PolicyWay]?
    public var stats: Totals
    @NullAsEmpty public var unsupported: [String] = []
    /// The revision of the settings the helper has now (nil: it routes
    /// nothing, or it is older and lets others change only its server).
    public var configRevision: String?
    /// In the answer to a save: the revision that save made.
    public var revision: String?
    /// The settings it knows that older ones drop without a word.
    public var features: [String]?
    /// The routers it follows, or asked to (Follow.swift).
    public var follows: [FollowStatus]?
    /// It is a router, which another device may only watch and whose
    /// policies it may switch (nil: a computer).
    public var router: Bool?
    public var isRouter: Bool { router == true }
    /// How the extensions do (nil: none, an older helper, or another computer's).
    public var extensions: [ExtensionStatus]?

    enum CodingKeys: String, CodingKey {
        case version, build, router, mode, interface, tunnels, openvpn, snakey, home, stopped, offline, paused, profile, policies, stats, unsupported, features, follows, extensions
        case routerPolicies = "router_policies"
        case configRevision = "config_revision"
        case revision
    }
}

/// How one policy's connections go right now (snake-core daemon.PolicyWay).
/// The helper words `text` in the one set of phrases every app shows, so
/// the Mac, iPhone, Android and Windows apps say the same:
/// "Connected to tunnel “Home WG”", "Connected through router “Home” to
/// “Snakey Tunnel”", "Connected straight to the server of “Snakey
/// Tunnel”", "Connecting to tunnel “Home WG”", "Not tunnelled",
/// "Blocked", "Paused", "Off" (the last three with ": why" when it helps).
public struct PolicyWay: Codable, Equatable, Sendable {
    public var id: Int
    /// tunnel, router, server, connecting, direct, block, paused or off.
    public var state: String
    public var tunnel: String?
    public var router: String?
    public var routerPolicy: String?
    public var text: String
    /// What goes wrong with its traffic: direct, blocked or backup (nil:
    /// nothing, or an older helper; see ProblemWatch).
    public var problem: String?

    enum CodingKeys: String, CodingKey {
        case id, state, tunnel, router, text, problem
        case routerPolicy = "router_policy"
    }

    public init(id: Int, state: String, text: String) {
        self.id = id
        self.state = state
        self.text = text
    }
}

public extension HelperStatus {
    /// The live way of a policy, when the helper says.
    func way(of id: Int) -> PolicyWay? { policies?.first { $0.id == id } }

    /// The names of the policies a saved router offers: live on its
    /// network, else as last seen. nil: never seen, so not known.
    func offered(by router: RouterLink) -> [String]? {
        if let home, home.key == router.key { return home.policies.map(\.name) }
        return routerPolicies?[router.key] ?? router.offered
    }

    /// The names any of these saved routers offers, each once.
    func offered(byAnyOf routers: [RouterLink]) -> [String] {
        var names: [String] = []
        for r in routers {
            for n in offered(by: r) ?? [] where !names.contains(n) { names.append(n) }
        }
        return names
    }

    /// Whether it keeps and applies a setting (snake-core daemon.features).
    func knows(_ feature: String) -> Bool { features?.contains(feature) == true }
}

/// A named set of policies (snake-core config.Profile). The policy list is
/// shared: a policy can be in several profiles.
public struct Profile: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    /// Keys of saved routers whose network switches to this profile.
    @NullAsEmpty public var routers: [String] = []
    /// Ids of the policies that are on in this profile.
    @NullAsEmpty public var policies: [Int] = []
    /// The router whose policies it has (Follow.swift).
    public var from: Origin?
    /// Its identity on all of the person's devices (Policy.uid).
    public var uid: String?
    /// The exits of policies (by their ids) that have another in this profile.
    public var exits: [String: String]?
    /// The profile of a followed router that this one was split from: the
    /// helper keeps the two alike.
    public var beside: Int?
    /// Kept on this device (Sync/OnlyHere.swift).
    public var onlyHere: Bool?

    enum CodingKeys: String, CodingKey {
        case id, name, routers, policies, from, uid, exits, beside
        case onlyHere = "only_here"
    }

    public init(id: Int, name: String) {
        self.id = id
        self.name = name
    }
}

/// A pause of routing: everything goes out directly until `until`
/// (nil: until resumed). Tunnels stay connected.
public struct PauseStatus: Codable, Equatable, Sendable {
    public var until: Date?

    public init(until: Date? = nil) { self.until = until }

    /// "Paused until 14:05" or "Paused until resumed".
    public var text: String {
        guard let until else { return tr("Paused Until Resumed") }
        return tr("Paused Until \(until.formatted(date: .omitted, time: .shortened))")
    }
}

/// The running profile and why it runs: "picked", "router" or "default".
public struct ProfileStatus: Codable, Equatable, Sendable {
    public var id: Int
    public var name: String
    public var why: String

    public init(id: Int, name: String, why: String) {
        self.id = id
        self.name = name
        self.why = why
    }

    /// Why, as shown to people.
    public var reason: String {
        switch why {
        case "picked": tr("picked by hand")
        case "router": tr("this network's router is linked to it")
        default: tr("the default profile")
        }
    }
}

public struct AppInfo: Codable, Equatable, Sendable {
    public var pid: Int?
    public var path: String?
    public var id: String?
    /// The programs that started this one, nearest first (executable paths).
    @NullAsEmpty public var parents: [String] = []
    /// The apps this program works for without being started by them:
    /// macOS runs an app's services itself (Safari's network process).
    @NullAsEmpty public var owners: [String] = []
    /// The process IDs of `parents`, in the same order.
    @NullAsEmpty public var parentPIDs: [Int] = []

    enum CodingKeys: String, CodingKey {
        case pid, path, id, parents, owners
        case parentPIDs = "parent_pids"
    }

    /// The app a service works for, when it is not the program itself:
    /// "Safari" for WebKit's network process while Safari uses it.
    public var worksFor: String? {
        let own = displayName
        return owners.map(AppInfo.name(of:)).first { !$0.isEmpty && $0 != own }
    }

    /// The name to list a connection under: the app it was made for.
    public var shownName: String { worksFor ?? displayName }

    /// The second line under the name: "by its helper …" or "started by …".
    public var shownDetail: String? {
        if worksFor != nil { return tr("by its helper \(displayName)") }
        return startedBy.map { tr("started by \($0)") }
    }

    /// "Safari" for /Applications/Safari.app/Contents/MacOS/Safari.
    public var displayName: String {
        guard let path, !path.isEmpty else { return id ?? "" }
        return AppInfo.name(of: path)
    }

    /// The app this program was started from, when it is another one:
    /// the nearest parent that is an app, otherwise the nearest parent.
    /// "iTerm" for curl typed in an iTerm window.
    public var startedBy: String? {
        let own = displayName
        let names = parents.map(AppInfo.name(of:)).filter { !$0.isEmpty && $0 != own }
        let apps = parents.filter { $0.contains(".app/") }.map(AppInfo.name(of:)).filter { $0 != own }
        return apps.first ?? names.first
    }

    static func name(of path: String) -> String {
        let parts = path.split(separator: "/")
        if let bundle = parts.first(where: { $0.hasSuffix(".app") }) {
            return String(bundle.dropLast(4))
        }
        return parts.last.map(String.init) ?? path
    }
}

public struct Verdict: Codable, Equatable, Sendable {
    public var action: String
    public var policy: Int?
    public var policyName: String?
    @NullAsEmpty public var tunnels: [String] = []
    public var killSwitch: Bool?
    public var rule: String?
    public var matched: Bool
    /// The router's policy that carries the connection (action "router").
    public var routerPolicy: String?
    /// The saved router it is handed to, by name.
    public var via: String?
    /// "away", or the name of the saved router the device is at.
    public var place: String?

    enum CodingKeys: String, CodingKey {
        case action, policy
        case policyName = "policy_name"
        case tunnels
        case killSwitch = "kill_switch"
        case rule, matched
        case routerPolicy = "router_policy"
        case via, place
    }

    /// A test's answer in words (the same as on Android and Windows).
    public func describe(tunnelName: (String) -> String) -> String {
        guard matched else { return tr("No policy matches it. It goes out directly.") }
        func given(_ s: String?) -> String? { s.flatMap { $0.isEmpty ? nil : $0 } }
        let by = switch rule {
        case nil, "": ""
        case "app": tr(" (the app itself)")
        case "all": tr(" (all traffic)")
        case let rule?: tr(" (rule \(rule))")
        }
        // The policy and what took the connection: "Policy “Work” (all traffic)".
        let who = (given(policyName).map { tr("Policy “\($0)”") } ?? tr("A policy")) + by
        // For a saved router, the policy's own tunnels can follow the
        // router's: they do not lead to it.
        let names = tunnels.map(tunnelName).joined(separator: tr(", then "))
        let fallback = killSwitch == true ? tr(" When no tunnel works, it is blocked.") : tr(" When no tunnel works, it goes out directly.")
        let what: String = switch (action, given(via)) {
        case ("block", _): tr("\(who) blocks it.")
        case ("direct", _): tr("\(who) sends it out directly.")
        case ("router", _): given(routerPolicy).map { tr("\(who) hands it to the router’s policy “\($0)”.") } ?? tr("\(who) leaves it to the router.")
        case (_, let router?) where tunnels.isEmpty: tr("\(who) is for the router “\(router)”, but has no tunnel to it.")
        case (_, let router?): tr("\(who) is for the router “\(router)” and tries \(names).") + fallback
        case (_, nil) where tunnels.isEmpty: tr("\(who) has no tunnel to send it through.")
        case (_, nil): tr("\(who) sends it through \(names).") + fallback
        }
        let at = given(place).map { $0 == "away" ? "" : "\n" + tr("Decided for the network of “\($0)”.") } ?? ""
        return what + at
    }
}

public struct FlowRecord: Codable, Equatable, Sendable {
    public var time: Date
    public var network: String
    public var app: AppInfo
    public var dst: String
    public var name: String?
    /// The reverse DNS name of an address no lookup named, when a rule
    /// with matchReverseDNS had it looked up.
    public var reverseName: String?
    public var verdict: Verdict
    /// "direct", "block" or the tunnel's id.
    public var via: String
    public var error: String?
    /// A name lookup (DNS) the helper answered, not a connection.
    public var lookup: Bool?
    /// The addresses in a lookup's reply.
    public var answers: [String]?
    /// The app gave up on this attempt before it was answered, usually
    /// because another attempt to the same site connected first.
    public var abandoned: Bool?
    /// How long the helper took to answer the app, in milliseconds.
    public var tookMs: Int?
    /// The connection opened and the app sent something, but nothing
    /// has come back for a while: the far side is silent (a server that
    /// hangs, or a router that pretends to accept what it blocks).
    public var noAnswer: Bool?
    /// The way it went, in the phrases of PolicyWay.text (nil: a lookup,
    /// or an older helper).
    public var way: String?
    /// It went on this device's own session with the server of the
    /// router policy's tunnel, not through the router.
    public var straight: Bool?
    /// Snake opened the connection up on the way (HTTPS interception).
    public var intercepted: Bool?
    /// What the requests in an opened connection name it by (Exchange.conn).
    public var conn: UInt64?

    enum CodingKeys: String, CodingKey {
        case time, network, app, dst, name, verdict, via, error, lookup, answers, abandoned, way, straight, intercepted, conn
        case tookMs = "took_ms"
        case noAnswer = "no_answer"
        case reverseName = "reverse_name"
    }

    /// The reverse DNS name to show: whoever owns the address wrote it.
    public var shownReverseName: String? {
        reverseName.flatMap { $0.isEmpty ? nil : $0.escapingControls }
    }

    public var isLookup: Bool { lookup ?? false }
    public var isAbandoned: Bool { abandoned ?? false }
    public var hasNoAnswer: Bool { noAnswer ?? false }

    /// "120 ms" or "2.3 s"; nil when not known.
    public var tookText: String? {
        guard let ms = tookMs else { return nil }
        return ms < 1000 ? "\(ms) ms" : String(format: "%.1f s", Double(ms) / 1000)
    }
}

/// Go writes times as RFC 3339 with up to nine fraction digits and
/// leaves the fraction out when it is zero.
public enum GoTime {
    public static func parse(_ text: String) -> Date? {
        var base = text
        var fraction = 0.0
        if let dot = text.firstIndex(of: ".") {
            let after = text[text.index(after: dot)...]
            let digits = after.prefix { ("0"..."9").contains($0) }
            fraction = Double("0." + digits) ?? 0
            base = String(text[..<dot]) + after.dropFirst(digits.count)
        }
        // Foundation's formatter takes most of the time a list of
        // connections takes to read, so it only gets what is unusual.
        if let s = seconds(base) { return Date(timeIntervalSince1970: s).addingTimeInterval(fraction) }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: base)?.addingTimeInterval(fraction)
    }

    /// The seconds since 1970 of "2026-12-23T14:05:09Z" or "…+08:00";
    /// nil for a time before 1970 and for anything else.
    private static func seconds(_ text: String) -> Double? {
        let t = Array(text.utf8)
        guard t.count == 20 || t.count == 25 else { return nil }
        func number(_ from: Int, _ length: Int) -> Int? {
            var n = 0
            for b in t[from..<from + length] {
                guard (48...57).contains(b) else { return nil }
                n = n * 10 + Int(b) - 48
            }
            return n
        }
        func has(_ at: Int, _ c: Character) -> Bool { t[at] == c.asciiValue }
        guard has(4, "-"), has(7, "-"), has(10, "T"), has(13, ":"), has(16, ":"),
              let year = number(0, 4), let month = number(5, 2), let day = number(8, 2),
              let hour = number(11, 2), let minute = number(14, 2), let second = number(17, 2),
              year >= 1970, (1...12).contains(month), day >= 1, hour < 24, minute < 60, second < 60 else { return nil }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard day <= lengths[month - 1] else { return nil }
        var offset = 0
        if t.count == 20 {
            guard has(19, "Z") else { return nil }
        } else {
            guard has(19, "+") || has(19, "-"), has(22, ":"), let h = number(20, 2), let m = number(23, 2), h < 24, m < 60 else { return nil }
            offset = (h * 3600 + m * 60) * (has(19, "-") ? -1 : 1)
        }
        let before = year - 1
        let days = before * 365 + before / 4 - before / 100 + before / 400 - 719_162
            + lengths[..<(month - 1)].reduce(0, +) + day - 1
        return Double(days * 86400 + hour * 3600 + minute * 60 + second - offset)
    }

    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            guard let date = parse(s) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a time: \(s)")
            }
            return date
        }
        return d
    }
}
