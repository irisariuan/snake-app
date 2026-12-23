import Foundation

// This computer as a server for other devices, as a router is: a snakey
// server (devices connect to it), gateway mode (devices without an app
// use it as their router), an OpenVPN and a WireGuard server. The helper
// runs them and keeps them in a file of their own (snake-core
// daemon/server.go):
//
//     GET /v1/server   what is set up, without private keys, and how it goes
//     PUT /v1/server   a new setup; keys left out are kept

/// The setup of the server (snake-core config.Server). Every field the
/// helper sends is here, because a save replaces the whole setup: a
/// field left out would be switched off.
public struct ServerConfig: Codable, Equatable, Sendable {
    public var on = false
    /// The name or address devices dial.
    public var host = ""
    /// The server's certificate (public). Sent back as it came, so the
    /// helper keeps the key that goes with it.
    public var cert = ""
    /// Viper's UDP port, and Boa's TCP port.
    public var port = 0
    public var noViper = false
    /// Boa.
    public var ws = false
    public var wsPath = ""
    /// 0: that protocol is off.
    public var mambaPort = 0
    public var cobraPort = 0
    /// Krait: devices and this computer find each other through the
    /// meeting point (an https address); no port has to be open.
    public var krait = false
    public var kraitMeet = ""
    /// Servers that tell this computer its public address (none: the default).
    public var kraitSTUN: [String] = []
    public var passthrough = false
    public var congestion = ""
    public var mtu = 0
    /// The server's address in the tunnel network ("": the default).
    public var address = ""
    /// What devices send through the server (none: everything).
    public var routes: [String] = []
    public var devices: [ServerDevice] = []
    public var gateway = ServerGateway()
    public var openVPN = ServerOpenVPN()
    public var wireGuard = ServerWireGuard()
    /// The computer may sleep while it serves.
    public var allowSleep = false

    enum CodingKeys: String, CodingKey {
        case on, host, cert, port, ws, krait, passthrough, congestion, mtu, address, routes, devices, gateway
        case noViper = "no_viper"
        case wsPath = "ws_path"
        case mambaPort = "mamba_port"
        case cobraPort = "cobra_port"
        case kraitMeet = "krait_meet"
        case kraitSTUN = "krait_stun"
        case openVPN = "openvpn"
        case wireGuard = "wireguard"
        case allowSleep = "allow_sleep"
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = try c.value(.on, or: false)
        host = try c.value(.host, or: "")
        cert = try c.value(.cert, or: "")
        port = try c.value(.port, or: 0)
        noViper = try c.value(.noViper, or: false)
        ws = try c.value(.ws, or: false)
        wsPath = try c.value(.wsPath, or: "")
        mambaPort = try c.value(.mambaPort, or: 0)
        cobraPort = try c.value(.cobraPort, or: 0)
        krait = try c.value(.krait, or: false)
        kraitMeet = try c.value(.kraitMeet, or: "")
        kraitSTUN = try c.value(.kraitSTUN, or: [])
        passthrough = try c.value(.passthrough, or: false)
        congestion = try c.value(.congestion, or: "")
        mtu = try c.value(.mtu, or: 0)
        address = try c.value(.address, or: "")
        routes = try c.value(.routes, or: [])
        devices = try c.value(.devices, or: [])
        gateway = try c.value(.gateway, or: ServerGateway())
        openVPN = try c.value(.openVPN, or: ServerOpenVPN())
        wireGuard = try c.value(.wireGuard, or: ServerWireGuard())
        allowSleep = try c.value(.allowSleep, or: false)
    }

    /// Never switched on and no port chosen: the helper then starts it
    /// with its default ports (Viper and Mamba).
    public var isNew: Bool {
        cert.isEmpty && port == 0 && mambaPort == 0 && cobraPort == 0 && !krait && !noViper
    }

    /// Something is switched on.
    public var servesAny: Bool { on || gateway.on || openVPN.on || wireGuard.on }

    /// Every name a device rule (device:NAME) can mean. They are one
    /// set: two devices may not share a name.
    public var deviceNames: [String] {
        devices.map(\.name) + gateway.devices.map(\.name) + openVPN.clients.map(\.name) + wireGuard.clients.map(\.name)
    }

    /// The clients of one of the servers for VPN apps.
    public func clients(of vpn: ServerVPN) -> [VPNClient] {
        switch vpn {
        case .openVPN: openVPN.clients.map { VPNClient(vpn: vpn, key: $0.cn, name: $0.name, address: $0.address) }
        case .wireGuard: wireGuard.clients.map { VPNClient(vpn: vpn, key: $0.publicKey, name: $0.name, address: $0.address) }
        }
    }

    public mutating func remove(_ client: VPNClient) {
        switch client.vpn {
        case .openVPN: openVPN.clients.removeAll { $0.cn == client.key }
        case .wireGuard: wireGuard.clients.removeAll { $0.publicKey == client.key }
        }
    }

    /// Whether a device has this name already (capitals do not count).
    public func nameTaken(_ name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return deviceNames.contains { $0.lowercased() == n }
    }

    /// What to do on the router at home, for the footer of the page.
    public func portsNote(here: String) -> String {
        let ports = protocols.compactMap(\.portText)
        if ports.isEmpty { return tr("Krait needs no port on your router. Devices find \(here) through the meeting point, then connect to it directly.") }
        let list = ports.joined(separator: ", ")
        return krait
            ? tr("To connect from outside your home, forward these ports to \(here) on your router: \(list). Krait works without that.")
            : tr("To connect from outside your home, forward these ports to \(here) on your router: \(list).")
    }

    /// The protocols that are on, with their ports.
    public var protocols: [ServerProtocol] {
        let port = port == 0 ? Self.defaultPort : port
        var all: [ServerProtocol] = []
        let mamba = isNew ? Self.defaultMambaPort : mambaPort
        if mamba != 0 { all.append(.init(kind: .mamba, port: mamba)) }
        if krait { all.append(.init(kind: .krait, port: nil)) }
        if cobraPort != 0 { all.append(.init(kind: .cobra, port: cobraPort)) }
        if !noViper { all.append(.init(kind: .quic, port: port)) }
        if ws { all.append(.init(kind: .ws, port: port)) }
        return all
    }

    public static let defaultPort = 4443
    public static let defaultMambaPort = 7443
    public static let defaultCobraPort = 7443
    public static let defaultAddress = "10.98.0.1/24"
    /// Where the server waits for a device to pair (TCP).
    public static let pairPort = 7445
}

/// A protocol the server offers.
public struct ServerProtocol: Equatable, Identifiable, Sendable {
    public var kind: SnakeyProtocol
    /// nil: no port that devices must reach (Krait).
    public var port: Int?
    public var id: String { kind.rawValue }
    public var isUDP: Bool { kind == .mamba || kind == .quic }
    /// "UDP 7443", as in a router's port forwarding.
    public var portText: String? { port.map { (isUDP ? "UDP " : "TCP ") + String($0) } }
}

/// A device the snakey server lets in.
public struct ServerDevice: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    /// The device's key pin, which is what tells it apart.
    public var pin: String
    public var mambaKey: String
    /// Its address in the tunnel network (given by the helper).
    public var address: String
    public var id: String { pin }

    enum CodingKeys: String, CodingKey {
        case name, pin, address
        case mambaKey = "mamba_key"
    }

    public init(name: String, pin: String, mambaKey: String = "", address: String = "") {
        self.name = name
        self.pin = pin
        self.mambaKey = mambaKey
        self.address = address
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.value(.name, or: "")
        pin = try c.value(.pin, or: "")
        mambaKey = try c.value(.mambaKey, or: "")
        address = try c.value(.address, or: "")
    }
}

/// Gateway mode: devices without an app set this computer as their
/// router.
public struct ServerGateway: Codable, Equatable, Sendable {
    public var on = false
    /// The interface the devices are on ("": the real network's).
    public var interface = ""
    public var devices: [GatewayDevice] = []
    /// The network it was switched on at. The helper sets it; kept here
    /// only to show it.
    public var home: GatewayHome?

    enum CodingKeys: String, CodingKey { case on, interface, devices, home }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = try c.value(.on, or: false)
        interface = try c.value(.interface, or: "")
        devices = try c.value(.devices, or: [])
        home = try c.decodeIfPresent(GatewayHome.self, forKey: .home)
    }
}

public struct GatewayHome: Codable, Equatable, Sendable {
    public var network: String
    public var router: String
    public var mac: String?
}

/// A name for a device of gateway mode, by its address.
public struct GatewayDevice: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    public var address: String
    public var id: String { address }

    public init(name: String, address: String) {
        self.name = name
        self.address = address
    }
}

/// The servers for devices that have a VPN app but not Snake.
public enum ServerVPN: String, Sendable {
    /// As in the helper's paths.
    case openVPN = "openvpn"
    case wireGuard = "wireguard"

    public var name: String { self == .openVPN ? "OpenVPN" : "WireGuard" }
    /// Of its profiles.
    public var fileExtension: String { self == .openVPN ? "ovpn" : "conf" }
}

/// A client of one of those servers, as the Server page lists it.
public struct VPNClient: Equatable, Identifiable, Sendable {
    public var vpn: ServerVPN
    /// What tells it apart: its certificate's name, or its public key.
    public var key: String
    public var name: String
    public var address: String
    public var id: String { key }

    public init(vpn: ServerVPN, key: String, name: String, address: String = "") {
        self.vpn = vpn
        self.key = key
        self.name = name
        self.address = address
    }
}

/// The OpenVPN server.
public struct ServerOpenVPN: Codable, Equatable, Sendable {
    public var on = false
    /// 0: 1194.
    public var port = 0
    public var tcp = false
    /// The clients' network ("": the default).
    public var network = ""
    /// Public certificates, sent back as they came (see ServerConfig.cert).
    public var ca = ""
    public var cert = ""
    /// Changed only by adding and removing a client, never by a save.
    public var clients: [OpenVPNClient] = []

    enum CodingKeys: String, CodingKey { case on, port, tcp, network, ca, cert, clients }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = try c.value(.on, or: false)
        port = try c.value(.port, or: 0)
        tcp = try c.value(.tcp, or: false)
        network = try c.value(.network, or: "")
        ca = try c.value(.ca, or: "")
        cert = try c.value(.cert, or: "")
        clients = try c.value(.clients, or: [])
    }

    public static let defaultPort = 1194
    public static let defaultNetwork = "10.99.0.0/24"

    /// "UDP 1194".
    public var portText: String { (tcp ? "TCP " : "UDP ") + String(port == 0 ? Self.defaultPort : port) }
}

public struct OpenVPNClient: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    /// Its certificate's name.
    public var cn: String
    public var address: String
    public var id: String { cn }

    public init(name: String, cn: String, address: String) {
        self.name = name
        self.cn = cn
        self.address = address
    }
}

/// The WireGuard server. Its private key never leaves the helper.
public struct ServerWireGuard: Codable, Equatable, Sendable {
    public var on = false
    /// 0: 51820.
    public var port = 0
    /// The clients' network ("": the default).
    public var network = ""
    /// Changed only by adding and removing a client, never by a save.
    public var clients: [WireGuardClient] = []

    enum CodingKeys: String, CodingKey { case on, port, network, clients }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = try c.value(.on, or: false)
        port = try c.value(.port, or: 0)
        network = try c.value(.network, or: "")
        clients = try c.value(.clients, or: [])
    }

    public static let defaultPort = 51820
    public static let defaultNetwork = "10.97.0.0/24"

    /// "UDP 51820".
    public var portText: String { "UDP " + String(port == 0 ? Self.defaultPort : port) }
}

public struct WireGuardClient: Codable, Equatable, Sendable {
    public var name: String
    public var publicKey: String
    public var address: String

    enum CodingKeys: String, CodingKey {
        case name, address
        case publicKey = "public_key"
    }

    public init(name: String, publicKey: String, address: String) {
        self.name = name
        self.publicKey = publicKey
        self.address = address
    }
}

/// What GET /v1/server answers: the setup and how each part goes.
public struct ServerView: Decodable, Equatable, Sendable {
    /// nil: nothing was ever set up.
    public var config: ServerConfig?
    public var status: ServerStatus
    public var gateway: GatewayStatus
    public var openVPN: VPNServerStatus
    /// nil: a helper from before there was a WireGuard server.
    public var wireGuard: VPNServerStatus?
    public var serving: ServingStatus
    /// The setup's file is damaged; the helper refuses changes.
    public var fileError: String?
    /// Which setup config is: a change of it is saved with this. nil: an
    /// older helper, which does not look at it.
    public var revision: String?

    enum CodingKeys: String, CodingKey {
        case config, status, gateway, serving, revision
        case openVPN = "openvpn"
        case wireGuard = "wireguard"
        case fileError = "file_error"
    }

    public init(config: ServerConfig? = nil) {
        self.config = config
        status = ServerStatus()
        gateway = GatewayStatus()
        openVPN = VPNServerStatus()
        wireGuard = VPNServerStatus()
        serving = ServingStatus()
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        config = try c.decodeIfPresent(ServerConfig.self, forKey: .config)
        status = try c.value(.status, or: ServerStatus())
        gateway = try c.value(.gateway, or: GatewayStatus())
        openVPN = try c.value(.openVPN, or: VPNServerStatus())
        wireGuard = try c.decodeIfPresent(VPNServerStatus.self, forKey: .wireGuard)
        serving = try c.value(.serving, or: ServingStatus())
        fileError = try c.decodeIfPresent(String.self, forKey: .fileError)
        revision = try c.decodeIfPresent(String.self, forKey: .revision)
    }

    /// How a part goes, in a few words. `on` is the switch on screen,
    /// which can be ahead of the helper's word for a moment.
    public static func state(on: Bool, statusOn: Bool, running: Bool, error: String?) -> String {
        guard on else { return tr("Off") }
        guard statusOn else { return tr("Starting…") }
        if let error, !error.isEmpty { return sentence(error) }
        return running ? tr("On") : tr("Starting…")
    }

    /// The helper writes its reasons in lower case.
    public static func sentence(_ text: String) -> String {
        let text = said(text)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// A device's live connection to the snakey server.
    public func session(of device: ServerDevice) -> ServerSession? {
        status.sessions.last { $0.device == device.name }
    }
}

public struct ServerStatus: Decodable, Equatable, Sendable {
    public var on = false
    public var running = false
    public var error: String?
    /// The line that sets a device up. It holds the server's knock key:
    /// shown only when asked for.
    public var invite: String?
    public var inviteError: String?
    /// Whether Krait is on. nil: the helper is too old to have it.
    public var krait: Bool?
    /// The server's room at the meeting point, which its owner may have to
    /// allow. Kept private: who knows it can see whether the server is on.
    public var kraitRoom: String?
    /// The server is at the meeting point: devices can find it.
    public var kraitOnline = false
    public var sessions: [ServerSession] = []

    /// How Krait goes, beside its name.
    public var kraitText: String { kraitOnline ? tr("Ready, No Port Needed") : tr("Connecting to the Meeting Point…") }

    enum CodingKeys: String, CodingKey {
        case on, running, error, invite, sessions, krait
        case inviteError = "invite_error"
        case kraitRoom = "krait_room"
        case kraitOnline = "krait_online"
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = try c.value(.on, or: false)
        running = try c.value(.running, or: false)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        invite = try c.decodeIfPresent(String.self, forKey: .invite)
        inviteError = try c.decodeIfPresent(String.self, forKey: .inviteError)
        krait = try c.decodeIfPresent(Bool.self, forKey: .krait)
        kraitRoom = try c.decodeIfPresent(String.self, forKey: .kraitRoom)
        kraitOnline = try c.value(.kraitOnline, or: false)
        sessions = try c.value(.sessions, or: [])
    }
}

public struct ServerSession: Decodable, Equatable, Sendable {
    public var device: String
    /// "mamba", "krait", "cobra", "quic" or "ws".
    public var transport: String
    public var from: String?
    public var since: Date?

    /// "Connected over Mamba".
    public var text: String {
        tr("Connected over \(SnakeyProtocol(name: transport)?.name ?? transport)")
    }
}

public struct GatewayStatus: Decodable, Equatable, Sendable {
    public var on = false
    public var running = false
    public var error: String?
    public var interface: String?
    /// What devices set as their router, and as their DNS server.
    public var address: String?
    public var dns: String?
    public var network: String?

    enum CodingKeys: String, CodingKey { case on, running, error, interface, address, dns, network }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = try c.value(.on, or: false)
        running = try c.value(.running, or: false)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        interface = try c.decodeIfPresent(String.self, forKey: .interface)
        address = try c.decodeIfPresent(String.self, forKey: .address)
        dns = try c.decodeIfPresent(String.self, forKey: .dns)
        network = try c.decodeIfPresent(String.self, forKey: .network)
    }
}

/// The OpenVPN or the WireGuard server.
public struct VPNServerStatus: Decodable, Equatable, Sendable {
    public struct Connected: Decodable, Equatable, Sendable {
        public var name: String
        public var from: String?
    }

    public var on = false
    public var running = false
    public var error: String?
    public var connected: [Connected] = []

    enum CodingKeys: String, CodingKey { case on, running, error, connected }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = try c.value(.on, or: false)
        running = try c.value(.running, or: false)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        connected = try c.value(.connected, or: [])
    }
}

public struct ServingStatus: Decodable, Equatable, Sendable {
    public var awake = false
    public var awakeError: String?
    public var firewallError: String?

    enum CodingKeys: String, CodingKey {
        case awake
        case awakeError = "awake_error"
        case firewallError = "firewall_error"
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        awake = try c.value(.awake, or: false)
        awakeError = try c.decodeIfPresent(String.self, forKey: .awakeError)
        firewallError = try c.decodeIfPresent(String.self, forKey: .firewallError)
    }
}

/// A new client of the OpenVPN or the WireGuard server: its profile holds
/// the client's private key, which the helper does not keep, so it is
/// handed out once.
public struct VPNProfile: Decodable, Equatable, Sendable {
    /// Not in the helper's answer: what was asked for.
    public var vpn = ServerVPN.openVPN
    public var name: String
    public var profile: String

    enum CodingKeys: String, CodingKey { case name, profile }

    public init(vpn: ServerVPN, name: String, profile: String) {
        self.vpn = vpn
        self.name = name
        self.profile = profile
    }

    /// A file name for it: the client's name without what a file name
    /// cannot hold.
    public var fileName: String {
        if vpn == .wireGuard { return tunnelName + ".conf" }
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let safe = name.components(separatedBy: bad).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return (safe.isEmpty ? "client" : safe) + ".ovpn"
    }

    /// The WireGuard apps name the tunnel after the file, and Android's
    /// and wg-quick take only 15 of these characters.
    private var tunnelName: String {
        let good = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_=+.-")
        let ends = CharacterSet(charactersIn: ".-")
        let safe = String(name.unicodeScalars.map { good.contains($0) ? Character($0) : "-" })
        let start = String(safe.drop { $0 == "." || $0 == "-" }.prefix(15)).trimmingCharacters(in: ends)
        return start.isEmpty ? "client" : start
    }

    /// Writes the profile to a file only its owner can read (it holds a
    /// private key), also where a file was there before.
    public func write(to url: URL) throws {
        let files = FileManager.default
        let path = url.path(percentEncoded: false)
        let onlyOwner: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
        if !files.fileExists(atPath: path), !files.createFile(atPath: path, contents: nil, attributes: onlyOwner) {
            throw CocoaError(.fileWriteUnknown)
        }
        // Before the key goes in.
        try files.setAttributes(onlyOwner, ofItemAtPath: path)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.truncate(atOffset: 0)
        try file.write(contentsOf: Data(profile.utf8))
    }
}

/// The server waiting for one device to pair by icons
/// (snake-core snakey/wait.go).
public struct ServerPairing: Decodable, Equatable, Sendable {
    public enum State: String, Decodable, Sendable {
        /// No device yet.
        case waiting
        /// Icons to compare; the person here has not answered (an older
        /// helper: a newer one shows `enter` and stays at waiting).
        case icons
        /// Matched here; the device has not answered.
        case other
        case done, failed, canceled

        public init(from decoder: Decoder) throws {
            // A state this app does not know ends the wait.
            self = State(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .failed
        }

        public var isOver: Bool { self == .done || self == .failed || self == .canceled }
    }

    /// A connected device of an older version, which cannot take the icons
    /// to enter.
    public struct Older: Decodable, Equatable, Sendable {
        public var from: String
        public var icons: [PairJoin.Icon]

        public init(from: String, icons: [PairJoin.Icon]) {
            self.from = from
            self.icons = icons
        }
    }

    public var id: String
    public var state: State
    /// The icons to enter on the device; empty with an older helper.
    public var enter: [PairJoin.Icon] = []
    /// While waiting: the person may compare this device's icons instead.
    public var older: Older?
    /// An older device came that this wait cannot take any more.
    public var olderRefused = false
    /// An older device came that asks for 7 icons. When it connects again,
    /// its icons can be compared.
    public var olderAgain = false
    /// The icons to compare.
    public var icons: [PairJoin.Icon] = []
    public var from: String?
    /// The name the device was added under.
    public var device: String?
    public var error: String?
    /// Where devices reach this computer, and the QR code's text.
    public var addresses: [String] = []
    public var qr: String?
    /// Devices on this network can find the server by themselves.
    public var nearby = false

    enum CodingKeys: String, CodingKey {
        case id, state, enter, older, icons, from, device, error, addresses, qr, nearby
        case olderRefused = "older_refused"
        case olderAgain = "older_again"
    }

    public init(id: String, state: State) {
        self.id = id
        self.state = state
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        state = try c.decode(State.self, forKey: .state)
        enter = try c.value(.enter, or: [])
        older = try c.decodeIfPresent(Older.self, forKey: .older)
        olderRefused = try c.value(.olderRefused, or: false)
        olderAgain = try c.value(.olderAgain, or: false)
        icons = try c.value(.icons, or: [])
        from = try c.decodeIfPresent(String.self, forKey: .from)
        device = try c.decodeIfPresent(String.self, forKey: .device)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        addresses = try c.value(.addresses, or: [])
        qr = try c.decodeIfPresent(String.self, forKey: .qr)
        nearby = try c.value(.nearby, or: false)
    }
}

extension KeyedDecodingContainer {
    /// A value the helper leaves out when it is empty.
    func value<T: Decodable>(_ key: Key, or empty: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? empty
    }
}

extension Snakey {
    /// How a device code starts: what a device that was set up with an
    /// invite shows for the server's owner. Public keys only.
    public static let devicePrefix = "snakey-device:"

    /// The device in a pasted device code (snakey-protocol
    /// cmd/snakey/devicecode.go) or in a pasted pin ("sha256:…"), named
    /// as the code says; nil when the text holds neither.
    public static func device(in text: String) -> ServerDevice? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = t.range(of: devicePrefix) else {
            return isPin(t) ? ServerDevice(name: "", pin: t) : nil
        }
        struct Code: Decodable {
            var v: Int
            var name: String?
            var pin: String
            var mamba_key: String?
        }
        // Line breaks a mail program put in the middle are dropped.
        let body = t[start.upperBound...].filter { !$0.isWhitespace }
        guard let data = Data(base64URL: String(body)),
              let code = try? JSONDecoder().decode(Code.self, from: data),
              code.v == 1, isPin(code.pin) else { return nil }
        return ServerDevice(name: code.name ?? "", pin: code.pin, mambaKey: code.mamba_key ?? "")
    }

    /// The code a device hands to the server's owner (snakey-protocol
    /// cmd/snakey/devicecode.go), read back by `device(in:)`.
    static func deviceCode(name: String, pin: String, mambaKey: String?) -> String? {
        struct Code: Encodable {
            var v = 1
            var name: String?
            var pin: String
            var mamba_key: String?
        }
        guard isPin(pin), let json = try? JSONEncoder().encode(Code(name: name.isEmpty ? nil : name, pin: pin, mamba_key: mambaKey)) else { return nil }
        return devicePrefix + json.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// "sha256:" and 32 bytes as base64 without padding.
    static func isPin(_ text: String) -> Bool {
        guard text.hasPrefix("sha256:") else { return false }
        let body = String(text.dropFirst(7))
        return body.count == 43 && Data(base64Encoded: body + "=")?.count == 32
    }
}

extension Data {
    /// base64url without padding.
    init?(base64URL text: String) {
        var t = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        self.init(base64Encoded: t)
    }
}
