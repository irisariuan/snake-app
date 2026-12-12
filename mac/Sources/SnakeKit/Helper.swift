import Foundation

/// What the app needs from the routing helper.
public protocol HelperAPI: Sendable {
    func status() async throws -> HelperStatus
    func config() async throws -> ClientConfig
    /// Checks, saves and applies a configuration.
    func setConfig(_ config: ClientConfig) async throws -> HelperStatus
    /// The newest decided connections, oldest first.
    func records() async throws -> [FlowRecord]
    /// Asks which policy a connection would follow.
    func test(appPath: String, name: String, address: String) async throws -> Verdict
    /// Connected mode: looks at the network again now.
    func checkHome() async throws -> HelperStatus
    /// Makes this device's key for a snakey server from its invite.
    /// Nothing is saved: the caller adds a tunnel with the result.
    func importSnakey(invite: String, deviceName: String) async throws -> SnakeyImport
    /// Starts routing (the app opened). Nothing happens when it already routes.
    func startRouting() async throws -> HelperStatus
    /// Stops routing while the helper keeps running (the app quits):
    /// no routes, no tunnels, until startRouting.
    func stopRouting() async throws -> HelperStatus
}

extension HelperAPI {
    /// Where routing cannot be stopped apart from the helper (the
    /// iPhone's VPN is turned on and off as a whole), these answer the
    /// status unchanged.
    public func startRouting() async throws -> HelperStatus { try await status() }
    public func stopRouting() async throws -> HelperStatus { try await status() }
}

/// The helper's local API on its unix socket.
public struct HelperClient: HelperAPI {
    public static let defaultSocket = "/var/run/snake.sock"

    public var socketPath: String

    public init(socketPath: String = HelperClient.defaultSocket) {
        self.socketPath = socketPath
    }

    public func status() async throws -> HelperStatus {
        try await call("GET", "/v1/status")
    }

    public func config() async throws -> ClientConfig {
        try await call("GET", "/v1/config")
    }

    public func setConfig(_ config: ClientConfig) async throws -> HelperStatus {
        // The helper answers once the tunnels have started, which can take
        // as long as its slowest tunnel (up to 30 s for OpenVPN), so a save
        // waits longer than the other calls.
        try await call("PUT", "/v1/config", body: JSONEncoder().encode(config), timeout: HelperClient.saveTimeout)
    }

    /// Seconds a save may take before the app gives up on the answer.
    public static let saveTimeout = 90

    public func records() async throws -> [FlowRecord] {
        let list: [FlowRecord]? = try await call("GET", "/v1/records")
        return list ?? []
    }

    public func test(appPath: String, name: String, address: String) async throws -> Verdict {
        let q = ["app": appPath, "name": name, "dst": address]
        return try await call("POST", "/v1/test", body: JSONEncoder().encode(q))
    }

    public func checkHome() async throws -> HelperStatus {
        try await call("POST", "/v1/home/check")
    }

    public func importSnakey(invite: String, deviceName: String) async throws -> SnakeyImport {
        let q = ["invite": invite, "name": deviceName]
        return try await call("POST", "/v1/snakey/import", body: JSONEncoder().encode(q))
    }

    public func startRouting() async throws -> HelperStatus {
        try await call("POST", "/v1/start")
    }

    public func stopRouting() async throws -> HelperStatus {
        try await call("POST", "/v1/stop", timeout: 5)
    }

    private func call<T: Decodable & Sendable>(_ method: String, _ target: String, body: Data? = nil,
                                               timeout: Int = 15) async throws -> T {
        let path = socketPath
        // The socket calls block, so they stay off the caller's thread.
        let reply = try await Task.detached {
            try UnixHTTP.request(socketPath: path, method: method, target: target, body: body, timeout: timeout)
        }.value
        guard (200..<300).contains(reply.status) else {
            let said = try? JSONDecoder().decode([String: String].self, from: reply.body)
            throw HelperError.refused(said?["error"] ?? "The helper answered \(reply.status).")
        }
        do {
            return try GoTime.decoder().decode(T.self, from: reply.body)
        } catch {
            throw HelperError.badReply("\(error)")
        }
    }
}
