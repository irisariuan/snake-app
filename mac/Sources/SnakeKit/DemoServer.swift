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
        c.devices = [
            ServerDevice(name: "Phone", pin: "sha256:sample-phone", mambaKey: "(sample)", address: "10.98.0.2"),
            ServerDevice(name: "Work Laptop", pin: "sha256:sample-laptop", mambaKey: "(sample)", address: "10.98.0.3"),
        ]
        c.gateway.on = true
        c.gateway.devices = [GatewayDevice(name: "Living Room TV", address: "192.168.50.31")]
        c.openVPN.on = true
        c.openVPN.clients = [OpenVPNClient(name: "Old Tablet", cn: "c0123456789abcdef", address: "10.99.0.2")]
        return c
    }

    public func server() async throws -> ServerView {
        let c = serverConfig
        var v = ServerView(config: c)
        v.status.on = c.on
        v.status.running = c.on
        if c.on {
            if c.host.isEmpty {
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
        v.serving.awake = c.servesAny && !c.allowSleep
        return v
    }

    public func setServer(_ config: ServerConfig) async throws -> ServerView {
        try await Task.sleep(for: .milliseconds(300))
        var c = config
        if c.on, c.cert.isEmpty { c.cert = "(sample)" }
        // As the helper does: a save never changes the OpenVPN clients.
        c.openVPN.clients = serverConfig.openVPN.clients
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
        p.addresses = ["192.168.50.12:7445"]
        p.qr = Snakey.pairPrefix + "192.168.50.12:7445"
        p.nearby = true
        pairing = p
        return p
    }

    /// The device comes at the third look (at once with
    /// SNAKE_TEST_EDIT=server-icons) and always agrees.
    public func serverPairStatus() async throws -> ServerPairing {
        guard var p = pairing else { throw HelperError.refused("no pairing in progress: start again") }
        pairingAsked += 1
        let atOnce = ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "server-icons"
        let waits = ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "server-pair"
        if p.state == .waiting, !waits, atOnce || pairingAsked >= 3 {
            p.state = .icons
            p.icons = [0, 9, 21, 28, 37, 48, 62].map { .init(n: $0, name: PairingIcon.all[$0].name) }
            p.from = "192.168.50.40"
        } else if p.state == .other {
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
        if !match { p.error = "the icons differed, so nothing was paired" }
        pairing = p
        return p
    }

    public func serverPairCancel(id: String) async throws {
        if pairing?.id == id { pairing?.state = .canceled }
    }

    public func addOpenVPNClient(name: String, host: String) async throws -> OpenVPNProfile {
        try await Task.sleep(for: .milliseconds(300))
        if serverConfig.nameTaken(name) { throw HelperError.refused("a device is already called \"\(name)\"") }
        let n = serverConfig.openVPN.clients.count
        serverConfig.openVPN.clients.append(OpenVPNClient(name: name, cn: "csample\(n)\(UUID().uuidString.lowercased().prefix(8))", address: "10.99.0.\(n + 2)"))
        return OpenVPNProfile(name: name, profile: "# Sample profile\nclient\nremote \(host) 1194 udp\n")
    }

    public func removeOpenVPNClient(name: String) async throws -> ServerView {
        serverConfig.openVPN.clients.removeAll { $0.name == name }
        return try await server()
    }
}
