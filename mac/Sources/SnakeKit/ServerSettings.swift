import Foundation

/// The server's settings as a form edits them: numbers and lists are
/// text while they are typed. `apply` changes only what the form shows,
/// so devices added meanwhile stay.
public struct ServerSettings: Equatable, Sendable {
    public var host: String
    public var mamba: Bool
    public var mambaPort: String
    public var cobra: Bool
    public var cobraPort: String
    public var krait: Bool
    /// The meeting point's address, https://…
    public var kraitMeet: String
    /// STUN servers, as host:port (none: the default).
    public var kraitSTUN: String
    public var viper: Bool
    public var boa: Bool
    /// Viper's UDP and Boa's TCP port.
    public var port: String
    public var passthrough: Bool
    public var bbr: Bool
    public var address: String
    /// Networks, one per line or separated by commas (none: everything).
    public var routes: String
    public var mtu: String
    public var gatewayInterface: String
    public var openVPNPort: String
    public var openVPNTCP: Bool
    public var openVPNNetwork: String
    public var wireGuardPort: String
    public var wireGuardNetwork: String
    /// The servers that use their ports now.
    private let on: Set<Server>
    private enum Server { case snakey, openVPN, wireGuard }

    public init(_ c: ServerConfig) {
        host = c.host
        // A server that was never switched on shows what it would start with.
        mamba = c.mambaPort != 0 || c.isNew
        mambaPort = String(c.mambaPort != 0 ? c.mambaPort : ServerConfig.defaultMambaPort)
        cobra = c.cobraPort != 0
        cobraPort = String(c.cobraPort != 0 ? c.cobraPort : ServerConfig.defaultCobraPort)
        krait = c.krait
        kraitMeet = c.kraitMeet
        kraitSTUN = c.kraitSTUN.joined(separator: ", ")
        viper = !c.noViper
        boa = c.ws
        port = String(c.port != 0 ? c.port : ServerConfig.defaultPort)
        passthrough = c.passthrough
        bbr = c.congestion == "bbr"
        address = c.address
        routes = c.routes.joined(separator: ", ")
        mtu = c.mtu == 0 ? "" : String(c.mtu)
        gatewayInterface = c.gateway.interface
        openVPNPort = String(c.openVPN.port != 0 ? c.openVPN.port : ServerOpenVPN.defaultPort)
        openVPNTCP = c.openVPN.tcp
        openVPNNetwork = c.openVPN.network
        wireGuardPort = String(c.wireGuard.port != 0 ? c.wireGuard.port : ServerWireGuard.defaultPort)
        wireGuardNetwork = c.wireGuard.network
        var on: Set<Server> = []
        if c.on { on.insert(.snakey) }
        if c.openVPN.on { on.insert(.openVPN) }
        if c.wireGuard.on { on.insert(.wireGuard) }
        self.on = on
    }

    public func apply(to c: inout ServerConfig) {
        c.host = Self.tidy(host)
        c.mambaPort = mamba ? Self.number(mambaPort) ?? 0 : 0
        c.cobraPort = cobra ? Self.number(cobraPort) ?? 0 : 0
        c.krait = krait
        c.kraitMeet = Self.tidy(kraitMeet)
        c.kraitSTUN = Self.list(kraitSTUN)
        c.noViper = !viper
        c.ws = boa
        c.port = Self.number(port) ?? ServerConfig.defaultPort
        c.passthrough = passthrough
        c.congestion = bbr ? "bbr" : (c.congestion == "bbr" ? "" : c.congestion)
        c.address = Self.tidy(address)
        c.routes = routeList
        c.mtu = Self.number(mtu) ?? 0
        c.gateway.interface = Self.tidy(gatewayInterface)
        let ovpn = Self.number(openVPNPort) ?? 0
        c.openVPN.port = ovpn == ServerOpenVPN.defaultPort && c.openVPN.port == 0 ? 0 : ovpn
        c.openVPN.tcp = openVPNTCP
        c.openVPN.network = Self.tidy(openVPNNetwork)
        let wg = Self.number(wireGuardPort) ?? 0
        c.wireGuard.port = wg == ServerWireGuard.defaultPort && c.wireGuard.port == 0 ? 0 : wg
        c.wireGuard.network = Self.tidy(wireGuardNetwork)
    }

    var routeList: [String] { Self.list(routes) }

    private static func list(_ text: String) -> [String] {
        text.split { $0 == "," || $0.isWhitespace }.map(String.init)
    }

    /// What is wrong with the form, or nil. The helper checks the rest
    /// (addresses that overlap a network, for example).
    public var problem: String? {
        if let p = Self.hostProblem(host) { return p }
        guard mamba || krait || cobra || viper || boa else { return tr("Turn on at least one protocol.") }
        if krait, let p = Self.meetProblem(kraitMeet) { return p }
        // Two programs cannot listen on one port of the same kind. A
        // server that is off does not hold its ports against another.
        typealias Used = [Int: [(name: String, by: Server)]]
        var udp: Used = [:]
        var tcp: Used = [ServerConfig.pairPort: [(tr("Pairing"), .snakey)]]
        func take(_ name: String, _ text: String, _ used: inout Used, _ kind: String, for server: Server = .snakey) -> String? {
            guard let n = Self.number(text), (1...65535).contains(n) else {
                return tr("\(name) needs a port from 1 to 65535.")
            }
            if let other = used[n]?.first(where: { $0.by == server || on.isSuperset(of: [$0.by, server]) }) {
                return tr("\(other.name) already uses \(kind) port \(n). Give \(name) another.")
            }
            used[n, default: []].append((name, server))
            return nil
        }
        if mamba, let p = take("Mamba", mambaPort, &udp, "UDP") { return p }
        if viper, let p = take("Viper", port, &udp, "UDP") { return p }
        if boa, let p = take("Boa", port, &tcp, "TCP") { return p }
        if cobra, let p = take("Cobra", cobraPort, &tcp, "TCP") { return p }
        if openVPNTCP {
            if let p = take("OpenVPN", openVPNPort, &tcp, "TCP", for: .openVPN) { return p }
        } else if let p = take("OpenVPN", openVPNPort, &udp, "UDP", for: .openVPN) {
            return p
        }
        if let p = take("WireGuard", wireGuardPort, &udp, "UDP", for: .wireGuard) { return p }
        if !Self.tidy(mtu).isEmpty, !(576...1372).contains(Self.number(mtu) ?? 0) {
            return tr("The packet size (MTU) goes from 576 to 1372. Leave it empty for the default.")
        }
        return nil
    }

    /// A host as the helper takes it: a name or an address, no port.
    public static func hostProblem(_ text: String) -> String? {
        let h = tidy(text)
        if h.contains(where: { $0 == "/" || $0.isWhitespace }) || h.hasPrefix("[") || h.filter({ $0 == ":" }).count == 1 {
            return tr("Write the address without https:// and without a port.")
        }
        return nil
    }

    /// The meeting point's address. The helper checks it further, and
    /// takes http:// for one on the home network.
    static func meetProblem(_ text: String) -> String? {
        let url = tidy(text)
        if url.isEmpty { return tr("Krait needs a meeting point. Enter its address, such as https://meet.example.org.") }
        guard !url.contains(where: \.isWhitespace), let u = URLComponents(string: url),
              ["https", "http"].contains(u.scheme?.lowercased()), u.host?.isEmpty == false else {
            return tr("Write the meeting point’s whole address, such as https://meet.example.org.")
        }
        return nil
    }

    static func tidy(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func number(_ text: String) -> Int? {
        let t = tidy(text)
        // Int reads "+5" and "-5" too.
        guard !t.isEmpty, t.allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
        return Int(t)
    }
}
