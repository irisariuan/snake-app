import Foundation

/// One call of the core's API (the same paths and JSON as the Mac
/// helper's socket: GET /v1/status, PUT /v1/config, ...). The app sends
/// it to the tunnel extension as a provider message.
public struct CoreRequest: Codable, Equatable, Sendable {
    public var method: String
    public var path: String
    public var body: Data?

    public init(method: String, path: String, body: Data? = nil) {
        self.method = method
        self.path = path
        self.body = body
    }

    public func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }

    public static func decode(_ data: Data) -> CoreRequest? {
        try? JSONDecoder().decode(CoreRequest.self, from: data)
    }
}

/// The core's answer: an HTTP-style status and a JSON body.
public struct CoreReply: Codable, Equatable, Sendable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }

    /// An error answer in the core's own shape: {"error": "..."}.
    public static func failure(_ status: Int, _ message: String) -> CoreReply {
        let body = (try? JSONEncoder().encode(["error": message])) ?? Data()
        return CoreReply(status: status, body: body)
    }

    public func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }

    public static func decode(_ data: Data) -> CoreReply? {
        try? JSONDecoder().decode(CoreReply.self, from: data)
    }
}

/// Something that carries a call to a core: the tunnel extension while
/// the VPN is on, the core inside the app while it is off.
public protocol CoreTransport: Sendable {
    func call(_ request: CoreRequest, timeout: Int) async throws -> CoreReply
}

/// The helper API of SnakeKit on top of a transport, so the iPhone app
/// uses the same calls and types as the Mac app.
public struct TransportHelper: HelperAPI {
    public var transport: any CoreTransport

    public init(transport: any CoreTransport) { self.transport = transport }

    public func status() async throws -> HelperStatus { try await call("GET", "/v1/status") }

    public func config() async throws -> ClientConfig { try await call("GET", "/v1/config") }

    public func setConfig(_ config: ClientConfig) async throws -> HelperStatus {
        try await call("PUT", "/v1/config", body: JSONEncoder().encode(config), timeout: HelperClient.saveTimeout)
    }

    public func records() async throws -> [FlowRecord] {
        let list: [FlowRecord]? = try await call("GET", "/v1/records")
        return list ?? []
    }

    public func test(appPath: String, name: String, address: String) async throws -> Verdict {
        let q = ["app": appPath, "name": name, "dst": address]
        return try await call("POST", "/v1/test", body: JSONEncoder().encode(q))
    }

    public func checkHome() async throws -> HelperStatus { try await call("POST", "/v1/home/check") }

    public func importSnakey(invite: String, deviceName: String) async throws -> SnakeyImport {
        let q = ["invite": invite, "name": deviceName]
        return try await call("POST", "/v1/snakey/import", body: JSONEncoder().encode(q))
    }

    /// Servers waiting to pair: found by the app with Bonjour, not by the
    /// core (iOS allows multicast only with Apple's multicast
    /// entitlement; see PairBrowse).
    public func pairNearby() async throws -> [PairServer] {
        try await PairBrowse.find()
    }

    public func pairJoin(where: String, deviceName: String) async throws -> PairJoin {
        let q = ["where": `where`, "name": deviceName]
        // Finding and greeting the server can take a few seconds.
        return try await call("POST", "/v1/snakey/pair/join", body: JSONEncoder().encode(q), timeout: 30)
    }

    public func pairAnswer(id: String, match: Bool) async throws -> PairResult {
        let path = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id
        // The server's owner may take a while to tap their answer.
        return try await call("POST", "/v1/snakey/pair/join/\(path)/answer",
                              body: JSONEncoder().encode(["match": match]), timeout: 600)
    }

    public func pause(minutes: Int) async throws -> HelperStatus {
        try await call("POST", "/v1/pause", body: JSONEncoder().encode(["minutes": minutes]))
    }

    public func resume() async throws -> HelperStatus { try await call("POST", "/v1/resume") }

    public func restartTunnel(id: String) async throws -> HelperStatus {
        let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? id
        return try await call("POST", "/v1/tunnels/\(escaped)/restart")
    }

    public func copies() async throws -> RouterCopies { try await call("GET", "/v1/home/copies") }

    public func copyPolicies(names: [String]) async throws -> [Policy] {
        struct Answer: Decodable, Sendable { var policies: [Policy] }
        let a: Answer = try await call("POST", "/v1/home/copies", body: JSONEncoder().encode(["names": names]))
        return a.policies
    }

    public func checkRules(_ text: String, mode: RuleCheck.Mode, cursor: Int?) async throws -> RuleCheck {
        struct Q: Encodable { var text: String; var mode: String; var cursor: Int? }
        do {
            return try await call("POST", "/v1/rules/check",
                                  body: JSONEncoder().encode(Q(text: text, mode: mode.rawValue, cursor: cursor)), timeout: 5)
        } catch HelperError.refused(let why) where why.contains("404") || why.lowercased().contains("not found") {
            // A core from before the rule check: check here.
            return RuleCheck.local(text, mode: mode, cursor: cursor)
        }
    }

    private func call<T: Decodable & Sendable>(_ method: String, _ path: String, body: Data? = nil,
                                               timeout: Int = 15) async throws -> T {
        let reply = try await transport.call(CoreRequest(method: method, path: path, body: body), timeout: timeout)
        guard (200..<300).contains(reply.status) else {
            let said = try? JSONDecoder().decode([String: String].self, from: reply.body)
            throw HelperError.refused(said?["error"] ?? "The core answered \(reply.status).")
        }
        do {
            return try GoTime.decoder().decode(T.self, from: reply.body)
        } catch {
            throw HelperError.badReply("\(error)")
        }
    }
}
