import Foundation

/// The sample server of the stand-in helper.
extension DemoHelper {
    static func sampleServer() -> ServerConfig {
        var c = ServerConfig()
        c.on = true
        c.host = "home.example.org"
        c.cert = "(sample)"
        c.port = ServerConfig.defaultPort
        c.mambaPort = ServerConfig.defaultMambaPort
        c.krait = true
        c.kraitMeet = "https://meet.example.org"
        c.devices = [
            ServerDevice(name: "Phone", pin: "sha256:sample-phone", mambaKey: "(sample)", address: "10.98.0.2"),
            ServerDevice(name: "Work Laptop", pin: "sha256:sample-laptop", mambaKey: "(sample)", address: "10.98.0.3"),
        ]
        c.gateway.on = true
        c.gateway.devices = [GatewayDevice(name: "Living Room TV", address: "192.168.50.31")]
        c.openVPN.on = true
        c.openVPN.clients = [OpenVPNClient(name: "Old Tablet", cn: "c0123456789abcdef", address: "10.99.0.2")]
        c.wireGuard.on = true
        c.wireGuard.clients = [WireGuardClient(name: "E-Reader", publicKey: "(sample)", address: "10.97.0.2")]
        return c
    }

    public func server() async throws -> ServerView {
        let c = serverConfig
        var v = ServerView(config: c)
        v.status.on = c.on
        v.status.running = c.on
        v.status.krait = c.on && c.krait
        if c.on, c.krait {
            v.status.kraitOnline = true
            v.status.kraitRoom = String(repeating: "0a1b2c3d", count: 8)
        }
        if c.on {
            if c.host.isEmpty && !c.krait {
                v.status.inviteError = "no host: enter the name or address devices reach this computer at"
            } else {
                v.status.invite = Snakey.invitePrefix + "c2FtcGxlLWludml0ZQ"
            }
            if let first = c.devices.first {
                v.status.sessions = [ServerSession(device: first.name, transport: "mamba", from: "198.51.100.24:51734")]
            }
        }
        v.gateway.on = c.gateway.on
        v.gateway.running = c.gateway.on
        v.gateway.dns = "198.18.0.2"
        if c.gateway.on {
            v.gateway.interface = "en0"
            v.gateway.address = "192.168.50.12"
            v.gateway.network = "192.168.50.0/24"
        }
        v.openVPN.on = c.openVPN.on
        v.openVPN.running = c.openVPN.on
        v.wireGuard?.on = c.wireGuard.on
        v.wireGuard?.running = c.wireGuard.on
        v.serving.awake = c.servesAny && !c.allowSleep
        return v
    }

    public func setServer(_ config: ServerConfig, revision: String?) async throws -> ServerView {
        try await Task.sleep(for: .milliseconds(300))
        var c = config
        if c.on, c.cert.isEmpty { c.cert = "(sample)" }
        // As the helper does: a save never changes these clients.
        c.openVPN.clients = serverConfig.openVPN.clients
        c.wireGuard.clients = serverConfig.wireGuard.clients
        for i in c.devices.indices where c.devices[i].address.isEmpty {
            c.devices[i].address = "10.98.0.\(i + 2)"
        }
        serverConfig = c
        return try await server()
    }

    public func serverPairStart(name: String) async throws -> ServerPairing {
        guard serverConfig.on else { throw HelperError.refused("switch the snakey server on first") }
        pairingAsked = 0
        var p = ServerPairing(id: "demo-\(UUID().uuidString)", state: .waiting)
        // Always the same icons, so pictures match from run to run.
        p.enter = [PairPick(n: 28, color: 3), PairPick(n: 3, color: 2), PairPick(n: 14, color: 1), PairPick(n: 40, color: 0), PairPick(n: 55, color: 4)]
            .map { .init(n: $0.n, color: $0.color, name: $0.name) }
        p.addresses = ["192.168.50.12:7445"]
        p.qr = Snakey.pairPrefix + "192.168.50.12:7445"
        p.nearby = true
        pairing = p
        return p
    }

    /// The device comes at the sixth look and enters the right icons. With
    /// SNAKE_TEST_EDIT=server-icons an older device comes at once, which
    /// compares them and always agrees; with server-pair none comes.
    public func serverPairStatus() async throws -> ServerPairing {
        guard var p = pairing else { throw HelperError.refused("no pairing in progress: start again") }
        pairingAsked += 1
        let older = ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "server-icons"
        let waits = ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "server-pair"
        if p.state == .waiting, older {
            p.older = .init(from: "192.168.50.40", icons: DemoHelper.pairIcons([0, 9, 21, 28, 37, 48, 62]))
        } else if p.state == .other || (p.state == .waiting && !waits && pairingAsked >= 6) {
            p.state = .done
            p.device = "Tablet"
            serverConfig.devices.append(ServerDevice(name: "Tablet", pin: "sha256:sample-\(p.id)", address: "10.98.0.\(serverConfig.devices.count + 2)"))
        }
        pairing = p
        return p
    }

    public func serverPairAnswer(id: String, match: Bool) async throws -> ServerPairing {
        guard var p = pairing, p.id == id else { throw HelperError.refused("no pairing in progress: start again") }
        p.state = match ? .other : .failed
        p.icons = p.older?.icons ?? []
        p.older = nil
        if !match { p.error = "the icons differed, so nothing was paired" }
        pairing = p
        return p
    }

    public func serverPairCancel(id: String) async throws {
        if pairing?.id == id { pairing?.state = .canceled }
    }

    public func addVPNClient(_ vpn: ServerVPN, name: String, host: String) async throws -> VPNProfile {
        try await Task.sleep(for: .milliseconds(300))
        if serverConfig.nameTaken(name) { throw HelperError.refused("a device is already called \"\(name)\"") }
        let n = serverConfig.clients(of: vpn).count, key = "csample\(n)\(UUID().uuidString.lowercased().prefix(8))"
        switch vpn {
        case .openVPN: serverConfig.openVPN.clients.append(OpenVPNClient(name: name, cn: key, address: "10.99.0.\(n + 2)"))
        case .wireGuard: serverConfig.wireGuard.clients.append(WireGuardClient(name: name, publicKey: key, address: "10.97.0.\(n + 2)"))
        }
        return Self.sampleProfile(vpn, name: name, host: host)
    }

    public static func sampleProfile(_ vpn: ServerVPN, name: String, host: String) -> VPNProfile {
        let key = String(repeating: "A", count: 43) + "="
        return VPNProfile(vpn: vpn, name: name, profile: vpn == .openVPN
            ? "# Sample profile\nclient\nremote \(host) 1194 udp\n"
            : "[Interface]\nPrivateKey = \(key)\nAddress = 10.97.0.3/32\nDNS = 198.18.0.2\n\n[Peer]\nPublicKey = \(key)\nAllowedIPs = 0.0.0.0/0, ::/0\nEndpoint = \(host):51820\nPersistentKeepalive = 25\n")
    }

    public func removeVPNClient(_ vpn: ServerVPN, name: String) async throws -> ServerView {
        for c in serverConfig.clients(of: vpn) where c.name == name { serverConfig.remove(c) }
        return try await server()
    }
}
