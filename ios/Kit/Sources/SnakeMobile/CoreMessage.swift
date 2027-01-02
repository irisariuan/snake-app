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

    /// The computer the calls are for, by its id; nil: this device's core.
    private var computer: String?

    public init(transport: any CoreTransport) { self.transport = transport }

    public func status() async throws -> HelperStatus { try await call("GET", "/v1/status") }

    public func config() async throws -> ClientConfig {
        let said = try await answer("GET", "/v1/config")
        do { return try ClientConfig.answer(said) } catch { throw HelperError.badReply("\(error)") }
    }

    public func setConfig(_ config: ClientConfig) async throws -> HelperStatus {
        guard !config.newer else {
            throw HelperError.refused(tr("the settings hold something this version of Snake does not know and would remove; update Snake on this device"))
        }
        return try await call("PUT", config.saveTarget, body: JSONEncoder().encode(config.asSent), timeout: HelperClient.saveTimeout)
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
    /// entitlement; see PairBrowse). A computer looks around itself.
    public func pairNearby() async throws -> [PairServer] {
        if computer != nil { return try await call("GET", "/v1/snakey/pair/nearby") }
        return try await PairBrowse.find()
    }

    public func pairJoin(where: String, deviceName: String) async throws -> PairJoin {
        let q = PairJoinRequest(where: `where`, name: deviceName)
        // Finding and greeting the server can take a few seconds.
        return try await call("POST", "/v1/snakey/pair/join", body: JSONEncoder().encode(q), timeout: 30)
    }

    public func pairAnswer(id: String, _ answer: PairAnswer) async throws -> PairResult {
        let path = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id
        // An older server's owner may take a while to tap their answer.
        return try await call("POST", "/v1/snakey/pair/join/\(path)/answer",
                              body: JSONEncoder().encode(answer), timeout: 600)
    }

    public func pause(minutes: Int) async throws -> HelperStatus {
        try await call("POST", "/v1/pause", body: JSONEncoder().encode(["minutes": minutes]))
    }

    public func resume() async throws -> HelperStatus { try await call("POST", "/v1/resume") }

    public func restartTunnel(id: String) async throws -> HelperStatus {
        let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? id
        return try await call("POST", "/v1/tunnels/\(escaped)/restart")
    }

    public func checkTunnel(id: String) async throws -> TunnelHealth {
        let path = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? id
        do {
            return try await call("POST", "/v1/tunnels/\(path)/check", timeout: 60)
        } catch HelperError.refused(let why) where HelperError.isOlder(why) {
            throw HelperError.refused(TunnelHealth.olderHelper)
        }
    }

    public func path(of what: PathOf) async throws -> NetworkPath {
        do {
            return try await call("GET", what.target, timeout: 30)
        } catch HelperError.refused(let why) where what.isOlder(why) {
            throw HelperError.refused(NetworkPath.olderHelper)
        }
    }

    public func copies() async throws -> RouterCopies { try await call("GET", "/v1/home/copies?icons=1") }

    public func copies(icons: [Int]) async throws -> RouterCopies {
        try await call("POST", "/v1/home/copies/icons", body: JSONEncoder().encode(["icons": icons]))
    }

    public func copyPolicies(names: [String], id: String?) async throws -> [Policy] {
        struct Answer: Decodable, Sendable { var policies: [Policy] }
        let a: Answer = try await call("POST", "/v1/home/copies", body: JSONEncoder().encode(CopyRequest(names: names, id: id)))
        return a.policies
    }

    public func readList(_ text: String) async throws -> RuleListImport {
        do {
            return try await call("POST", "/v1/lists/read", body: JSONEncoder().encode(["text": text]), timeout: 60)
        } catch HelperError.refused(let why) where HelperError.isOlder(why) {
            throw HelperError.refused(RuleList.olderHelper)
        }
    }

    public func listText(_ list: RuleList) async throws -> String {
        struct Answer: Decodable, Sendable { var text: String }
        do {
            let a: Answer = try await call("POST", "/v1/lists/text", body: JSONEncoder().encode(list), timeout: 60)
            return a.text
        } catch HelperError.refused(let why) where HelperError.isOlder(why) {
            throw HelperError.refused(RuleList.olderHelper)
        }
    }

    public func lookup(_ question: LookupQuestion) async throws -> LookupAnswer {
        do {
            return try await call("POST", "/v1/lookup", body: JSONEncoder().encode(question), timeout: 60)
        } catch HelperError.refused(let why) where HelperError.isOlder(why) {
            throw HelperError.refused(LookupAnswer.olderHelper)
        }
    }

    public func logs(after seq: Int64) async throws -> [LogLine] {
        do {
            return try await call("GET", "/v1/logs?after=\(seq)")
        } catch HelperError.refused(let why) where HelperError.isOlder(why) {
            throw HelperError.refused(HelperLog.olderHelper)
        }
    }

    public func checkRules(_ text: String, mode: RuleCheck.Mode, apps: String?, cursor: Int?) async throws -> RuleCheck {
        struct Q: Encodable { var text: String; var mode: String; var apps: String?; var cursor: Int? }
        do {
            return try await call("POST", "/v1/rules/check",
                                  body: JSONEncoder().encode(Q(text: text, mode: mode.rawValue, apps: apps, cursor: cursor)), timeout: 5)
        } catch HelperError.refused(let why) where why.contains("404") || why.lowercased().contains("not found") {
            // A core from before the rule check: check here.
            return RuleCheck.local(text, mode: mode, cursor: cursor)
        }
    }

    /// An older helper does not know the call: the text stays as it is.
    public func colours(_ text: String, type: String) async throws -> CodeColours {
        try await call("POST", "/v1/colours", body: JSONEncoder().encode(["text": text, "type": type]), timeout: 5)
    }

    public func formatRules(_ text: String) async throws -> String {
        struct Answer: Decodable, Sendable { var text: String }
        do {
            let a: Answer = try await call("POST", "/v1/rules/format", body: JSONEncoder().encode(["text": text]), timeout: 60)
            return a.text
        } catch HelperError.refused(let why) where HelperError.isOlder(why) {
            throw HelperError.refused(Hiss.olderHelper)
        }
    }

    public func convertRules(_ rules: RulesToConvert) async throws -> RuleConversion {
        do {
            return try await call("POST", "/v1/rules/convert", body: JSONEncoder().encode(rules), timeout: 60)
        } catch HelperError.refused(let why) where HelperError.isOlder(why) {
            throw HelperError.refused(Hiss.olderHelper)
        }
    }

    public func upgradeRules(_ text: String, tab: String) async throws -> RuleUpgrade {
        do {
            return try await call("POST", "/v1/rules/upgrade", body: JSONEncoder().encode(["text": text, "tab": tab]), timeout: 60)
        } catch HelperError.refused(let why) where HelperError.isOlder(why) {
            throw HelperError.refused(Hiss.olderHelper)
        }
    }

    // MARK: Other computers (SnakeKit Computers.swift). Who may manage
    // this device is not here: a phone only manages.

    public func computers() async throws -> [Computer] {
        let list: [Computer]? = try await call("GET", "/v1/computers")
        return list ?? []
    }

    /// Found by the app, as in `pairNearby`.
    public func computersNearby() async throws -> [PairServer] {
        try await PairBrowse.find(PairBrowse.controlServiceType)
    }

    public func computerPair(where: String, deviceName: String) async throws -> PairJoin {
        try await call("POST", "/v1/computers/pair", body: JSONEncoder().encode(PairJoinRequest(where: `where`, name: deviceName)), timeout: 30)
    }

    public func computerPairAnswer(id: String, _ answer: PairAnswer) async throws -> ComputerPaired {
        try await call("POST", "/v1/computers/pair/\(pathSegment(id))/answer", body: JSONEncoder().encode(answer), timeout: 600)
    }

    public func changeComputer(_ id: String, name: String, addr: String) async throws -> [Computer] {
        let _: Computer = try await call("PUT", "/v1/computers/\(pathSegment(id))", body: JSONEncoder().encode(["name": name, "addr": addr]))
        return try await computers()
    }

    public func removeComputer(_ id: String) async throws -> [Computer] {
        let list: [Computer]? = try await call("DELETE", "/v1/computers/\(pathSegment(id))")
        return list ?? []
    }

    public func remote(_ id: String) -> (any HelperAPI)? {
        var there = self
        there.computer = id
        return there
    }

    public func policies() async throws -> [PolicySwitch] {
        let list: [PolicySwitch]? = try await call("GET", "/v1/policies")
        return list ?? []
    }

    public func setPolicy(_ id: Int, on: Bool) async throws -> [PolicySwitch] {
        let list: [PolicySwitch]? = try await call("POST", "/v1/policies/\(id)", body: JSONEncoder().encode(["on": on]), timeout: HelperClient.saveTimeout)
        return list ?? []
    }

    // A managed computer's server (SnakeKit Server.swift).

    public func server() async throws -> ServerView { try await call("GET", "/v1/server") }

    public func setServer(_ config: ServerConfig, revision: String?) async throws -> ServerView {
        try await call("PUT", HelperClient.serverTarget(revision), body: JSONEncoder().encode(config), timeout: HelperClient.saveTimeout)
    }

    public func serverPairStart(name: String) async throws -> ServerPairing {
        try await call("POST", "/v1/server/pair", body: JSONEncoder().encode(PairWaitRequest(name: name)))
    }

    public func serverPairStatus() async throws -> ServerPairing { try await call("GET", "/v1/server/pair") }

    public func serverPairAnswer(id: String, match: Bool) async throws -> ServerPairing {
        try await call("POST", "/v1/server/pair/\(pathSegment(id))/answer", body: JSONEncoder().encode(["match": match]))
    }

    public func serverPairCancel(id: String) async throws {
        let _: ServerPairing = try await call("POST", "/v1/server/pair/\(pathSegment(id))/cancel")
    }

    public func removeVPNClient(_ vpn: ServerVPN, name: String) async throws -> ServerView {
        try await call("DELETE", "/v1/server/\(vpn.rawValue)/clients/\(pathSegment(name))", timeout: HelperClient.saveTimeout)
    }

    public func addVPNClient(_ vpn: ServerVPN, name: String, host: String) async throws -> VPNProfile {
        // The profile is handed out once, so its answer is waited for
        // as long as a save's.
        var made: VPNProfile = try await call("POST", "/v1/server/\(vpn.rawValue)/clients",
                                              body: JSONEncoder().encode(["name": name, "host": host]), timeout: HelperClient.saveTimeout)
        made.vpn = vpn
        return made
    }

    public func interceptionCall(_ method: String, _ path: String, body: Data?) async throws -> Data {
        try await answer(method, path, body: body, timeout: 15)
    }

    public func followCall(_ method: String, _ path: String, body: Data?) async throws -> Data {
        // It may ask the router, and start with what that answers.
        try await answer(method, path, body: body, timeout: HelperClient.saveTimeout)
    }

    public func extensionCall(_ method: String, _ path: String, body: Data?) async throws -> Data {
        try await answer(method, path, body: body, timeout: 15)
    }

    private func call<T: Decodable & Sendable>(_ method: String, _ path: String, body: Data? = nil,
                                               timeout: Int = 15) async throws -> T {
        let said = try await answer(method, path, body: body, timeout: timeout)
        do {
            return try GoTime.decoder().decode(T.self, from: said)
        } catch {
            throw HelperError.badReply("\(error)")
        }
    }

    private func answer(_ method: String, _ path: String, body: Data? = nil, timeout: Int = 15) async throws -> Data {
        let (path, timeout) = HelperClient.route(path, timeout: timeout, computer: computer)
        let reply = try await transport.call(CoreRequest(method: method, path: path, body: body), timeout: timeout)
        guard (200..<300).contains(reply.status) else {
            let said = try? JSONDecoder().decode(HelperSaid.self, from: reply.body)
            throw HelperError.refused(said?.error ?? tr("The core answered \(reply.status)."))
        }
        return reply.body
    }
}
