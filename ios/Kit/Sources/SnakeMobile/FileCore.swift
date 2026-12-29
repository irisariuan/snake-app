import Foundation

/// A stand-in for the core when the app was built without it: it keeps
/// the configuration file, so the app can be used and edited, and says
/// that nothing runs. It does not check a configuration the way the
/// core does.
public struct FileCore: CoreTransport {
    public var directory: URL

    public init(directory: URL) { self.directory = directory }

    var file: URL { directory.appendingPathComponent("client.json") }

    func load() -> ClientConfig {
        guard let data = try? Data(contentsOf: file),
              let c = try? JSONDecoder().decode(ClientConfig.self, from: data) else { return ClientConfig() }
        return c
    }

    public func call(_ request: CoreRequest, timeout: Int) async throws -> CoreReply {
        switch (request.method, request.path) {
        case ("GET", "/v1/config"):
            return CoreReply(status: 200, body: try JSONEncoder().encode(load()))
        case ("PUT", "/v1/config"):
            guard let body = request.body, var c = try? JSONDecoder().decode(ClientConfig.self, from: body) else {
                return .failure(400, "not a configuration")
            }
            // Words about the app that sent it, which the core does not keep.
            c.forgetSender()
            try JSONEncoder().encode(c).write(to: file, options: [.atomic])
            return CoreReply(status: 200, body: FileCore.status(c))
        case ("GET", "/v1/status"), ("POST", "/v1/home/check"):
            return CoreReply(status: 200, body: FileCore.status(load()))
        case ("GET", "/v1/records"):
            return CoreReply(status: 200, body: Data("[]".utf8))
        default:
            return .failure(501, "This build of the app has no routing core.")
        }
    }

    /// The status of a core that does not run, in the core's JSON.
    static func status(_ c: ClientConfig) -> Data {
        let tunnels: [[String: Any]] = c.tunnels.map {
            ["id": $0.id, "name": $0.name, "type": $0.type, "running": false, "rx": 0, "tx": 0]
        }
        let zero: [String: Any] = ["Direct": 0, "Tunnel": 0, "Blocked": 0, "Failed": 0, "DNS": 0]
        let s: [String: Any] = [
            "version": "none", "mode": c.mode, "interface": "", "tunnels": tunnels, "openvpn": false,
            "home": ["state": c.mode == Mode.connected ? HomeStatus.away : HomeStatus.off, "policies": [Any]()],
            "stats": zero,
        ]
        return (try? JSONSerialization.data(withJSONObject: s)) ?? Data("{}".utf8)
    }
}
