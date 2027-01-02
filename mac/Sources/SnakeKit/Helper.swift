import Foundation

/// What the app needs from the routing helper.
public protocol HelperAPI: ComputersAPI, SyncHomeAPI, HomeLinkAPI {
    func status() async throws -> HelperStatus
    func config() async throws -> ClientConfig
    /// Checks, saves and applies a configuration. One with a revision is
    /// refused when the helper's changed since.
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
    /// Snakey servers on this network that wait for a device to pair.
    func pairNearby() async throws -> [PairServer]
    /// Connects to a waiting server (address or "snakey-pair:" line) and
    /// says whether to enter its icons or to compare them.
    func pairJoin(where: String, deviceName: String) async throws -> PairJoin
    /// The person's answer. When it is right the result holds the tunnel
    /// to add; nothing is saved.
    func pairAnswer(id: String, _ answer: PairAnswer) async throws -> PairResult
    /// Starts routing (the app opened). Nothing happens when it already routes.
    func startRouting() async throws -> HelperStatus
    /// Stops routing while the helper keeps running (the app quits):
    /// no routes, no tunnels, until startRouting.
    func stopRouting() async throws -> HelperStatus
    /// Pauses routing for some minutes (0: until resume): everything goes
    /// out directly, as if Snake were off, kill switches included.
    func pause(minutes: Int) async throws -> HelperStatus
    /// Ends a pause.
    func resume() async throws -> HelperStatus
    /// The policies the saved router of this network lets the device
    /// copy, or how many icons it asks for first (RouterCopies.enter).
    func copies() async throws -> RouterCopies
    /// The same with the icons the router's page shows.
    func copies(icons: [Int]) async throws -> RouterCopies
    /// Those of them by name (none: all) as policies of this device, not
    /// saved. id is RouterCopies.id.
    func copyPolicies(names: [String], id: String?) async throws -> [Policy]
    /// Checks rule text for the rule editor: colours, problems and, with
    /// a cursor (UTF-16 offset), suggestions there. apps is the Apps
    /// box's text when text is the Sites box's: its lines use the tags.
    func checkRules(_ text: String, mode: RuleCheck.Mode, apps: String?, cursor: Int?) async throws -> RuleCheck
    /// The colours of code in an editor. type is as in a Content-Type header.
    func colours(_ text: String, type: String) async throws -> CodeColours
    /// Rules of version 2 in the form that all of them have. Nothing is saved.
    func formatRules(_ text: String) async throws -> String
    /// Rules of version 1 in version 2, to look at. Nothing is saved.
    func convertRules(_ rules: RulesToConvert) async throws -> RuleConversion
    /// Rules of version 2 and those of their MITM tab as one text in version 2.1, to look
    /// at. Nothing is saved.
    func upgradeRules(_ text: String, tab: String) async throws -> RuleUpgrade
    /// Reads the text of a rule list's file. Nothing is saved.
    func readList(_ text: String) async throws -> RuleListImport
    /// A rule list as the text of a .rules file.
    func listText(_ list: RuleList) async throws -> String
    /// Asks DNS about a name, the way the question says and no other.
    func lookup(_ question: LookupQuestion) async throws -> LookupAnswer
    /// What the helper reported after a line of its log (0: all it has).
    func logs(after seq: Int64) async throws -> [LogLine]
    /// A call under /v1/mitm (Interception.swift) or /v1/dns
    /// (DNSLists.swift), and its answer.
    func interceptionCall(_ method: String, _ path: String, body: Data?) async throws -> Data
    /// A call under /v1/follow (Follow.swift), and its answer.
    func followCall(_ method: String, _ path: String, body: Data?) async throws -> Data
    /// A call under /v1/extensions (Extensions.swift), and its answer.
    func extensionCall(_ method: String, _ path: String, body: Data?) async throws -> Data
    /// Closes one tunnel and opens it again with a new session. Answers
    /// at once; the tunnel's error is "restarting" until it is back.
    func restartTunnel(id: String) async throws -> HelperStatus
    /// Checks a running tunnel now: whether anything answers through it,
    /// how fast, and where its connections come out.
    func checkTunnel(id: String) async throws -> TunnelHealth
    /// The servers a policy's or a tunnel's connections pass.
    func path(of what: PathOf) async throws -> NetworkPath
    /// Ends the helper so the system starts it again (the app's Restart).
    /// Answers before it ends; routing and tunnels are down until it is back.
    func restartHelper() async throws
    /// This computer as a server for other devices (Server.swift).
    func server() async throws -> ServerView
    /// Saves and applies the server's setup. A refusal can come after
    /// the setup was saved, when the helper could not start with it.
    /// revision: of the setup it was made from (ServerView); the helper
    /// refuses it when that is no longer the one it has.
    func setServer(_ config: ServerConfig, revision: String?) async throws -> ServerView
    /// Waits for one device to pair by icons; a wait under way ends.
    /// name: what to call the device ("": its own name).
    func serverPairStart(name: String) async throws -> ServerPairing
    func serverPairStatus() async throws -> ServerPairing
    /// The person's answer to the icons of an older device.
    func serverPairAnswer(id: String, match: Bool) async throws -> ServerPairing
    func serverPairCancel(id: String) async throws
    /// Adds a client of the OpenVPN or the WireGuard server. host: what
    /// its app dials ("": the server's).
    func addVPNClient(_ vpn: ServerVPN, name: String, host: String) async throws -> VPNProfile
    /// Its profile is refused from then on.
    func removeVPNClient(_ vpn: ServerVPN, name: String) async throws -> ServerView
}

extension HelperAPI {
    /// Where routing cannot be stopped apart from the helper (the
    /// iPhone's VPN is turned on and off as a whole), these answer the
    /// status unchanged.
    public func startRouting() async throws -> HelperStatus { try await status() }
    public func stopRouting() async throws -> HelperStatus { try await status() }
    public func copies() async throws -> RouterCopies {
        throw HelperError.refused(tr("copying a router's policies is not available here yet"))
    }
    public func copies(icons: [Int]) async throws -> RouterCopies { try await copies() }
    public func pause(minutes: Int) async throws -> HelperStatus {
        throw HelperError.refused(tr("pausing is not available here yet"))
    }
    public func resume() async throws -> HelperStatus {
        throw HelperError.refused(tr("pausing is not available here yet"))
    }
    public func copyPolicies(names: [String], id: String?) async throws -> [Policy] {
        throw HelperError.refused(tr("copying a router's policies is not available here yet"))
    }
    public func checkRules(_ text: String, mode: RuleCheck.Mode, apps: String?, cursor: Int?) async throws -> RuleCheck {
        RuleCheck.local(text, mode: mode, cursor: cursor)
    }
    public func colours(_ text: String, type: String) async throws -> CodeColours { CodeColours() }
    public func formatRules(_ text: String) async throws -> String { throw HelperError.refused(Hiss.olderHelper) }
    public func convertRules(_ rules: RulesToConvert) async throws -> RuleConversion { throw HelperError.refused(Hiss.olderHelper) }
    public func upgradeRules(_ text: String, tab: String) async throws -> RuleUpgrade { throw HelperError.refused(Hiss.olderHelper) }
    public func readList(_ text: String) async throws -> RuleListImport {
        throw HelperError.refused(RuleList.olderHelper)
    }
    public func listText(_ list: RuleList) async throws -> String {
        throw HelperError.refused(RuleList.olderHelper)
    }
    public func lookup(_ question: LookupQuestion) async throws -> LookupAnswer {
        throw HelperError.refused(LookupAnswer.olderHelper)
    }
    public func logs(after seq: Int64) async throws -> [LogLine] {
        throw HelperError.refused(HelperLog.olderHelper)
    }
    public func restartTunnel(id: String) async throws -> HelperStatus {
        throw HelperError.refused(tr("restarting a tunnel is not available here yet"))
    }
    public func checkTunnel(id: String) async throws -> TunnelHealth {
        throw HelperError.refused(TunnelHealth.olderHelper)
    }
    public func path(of what: PathOf) async throws -> NetworkPath {
        throw HelperError.refused(NetworkPath.olderHelper)
    }
    public func restartHelper() async throws {
        throw HelperError.refused(tr("restarting the helper is not available here"))
    }
    public func pairNearby() async throws -> [PairServer] {
        throw HelperError.refused(tr("pairing by icons is not available here yet"))
    }
    public func pairJoin(where: String, deviceName: String) async throws -> PairJoin {
        throw HelperError.refused(tr("pairing by icons is not available here yet"))
    }
    public func pairAnswer(id: String, _ answer: PairAnswer) async throws -> PairResult {
        throw HelperError.refused(tr("pairing by icons is not available here yet"))
    }
    public func server() async throws -> ServerView {
        throw HelperError.refused(tr("serving other devices is not available here"))
    }
    public func setServer(_ config: ServerConfig, revision: String?) async throws -> ServerView {
        throw HelperError.refused(tr("serving other devices is not available here"))
    }
    public func serverPairStart(name: String) async throws -> ServerPairing {
        throw HelperError.refused(tr("serving other devices is not available here"))
    }
    public func serverPairStatus() async throws -> ServerPairing {
        throw HelperError.refused(tr("serving other devices is not available here"))
    }
    public func serverPairAnswer(id: String, match: Bool) async throws -> ServerPairing {
        throw HelperError.refused(tr("serving other devices is not available here"))
    }
    public func serverPairCancel(id: String) async throws {
        throw HelperError.refused(tr("serving other devices is not available here"))
    }
    public func addVPNClient(_ vpn: ServerVPN, name: String, host: String) async throws -> VPNProfile {
        throw HelperError.refused(tr("serving other devices is not available here"))
    }
    public func removeVPNClient(_ vpn: ServerVPN, name: String) async throws -> ServerView {
        throw HelperError.refused(tr("serving other devices is not available here"))
    }
}

/// A router policy as a device may copy it: rules and options, tunnels by
/// name, never devices or keys.
public struct CopyPolicy: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    public var enabled: Bool
    @NullAsEmpty public var tunnels: [String] = []
    public var killSwitch: Bool?
    @NullAsEmpty public var domains: [String] = []
    @NullAsEmpty public var asns: [Int] = []
    @NullAsEmpty public var cidrs: [String] = []

    enum CodingKeys: String, CodingKey {
        case name, enabled, tunnels
        case killSwitch = "kill_switch"
        case domains, asns, cidrs
    }

    public var id: String { name }
}

/// What the router of this network lets the device copy.
public struct RouterCopies: Codable, Equatable, Sendable {
    public var router: String?
    public var key: String
    @NullAsEmpty public var policies: [CopyPolicy] = []
    /// The router asks for this many icons before it gives its policies.
    public var enter: Int?
    /// What was wrong with the icons just entered.
    public var problem: String?
    /// Names policies got with icons: the router gives them once.
    public var id: String?
}

/// Which of the router's policies to copy.
public struct CopyRequest: Codable, Sendable {
    public var names: [String]
    public var id: String?

    public init(names: [String], id: String?) {
        self.names = names
        self.id = id
    }
}

/// The helper's local API on its unix socket.
public struct HelperClient: HelperAPI {
    public static let defaultSocket = "/var/run/snake.sock"

    public var socketPath: String
    /// The computer whose helper is asked, through this one (nil: this one).
    private var computer: String?

    public init(socketPath: String = HelperClient.defaultSocket) {
        self.socketPath = socketPath
    }

    public func remote(_ id: String) -> (any HelperAPI)? {
        var c = self
        c.computer = id
        return c
    }

    public func status() async throws -> HelperStatus {
        try await call("GET", "/v1/status")
    }

    public func config() async throws -> ClientConfig {
        let said = try await reply("GET", "/v1/config")
        do { return try ClientConfig.answer(said) } catch { throw HelperError.badReply("\(error)") }
    }

    public func setConfig(_ config: ClientConfig) async throws -> HelperStatus {
        guard !config.newer else {
            throw HelperError.refused(tr("the settings hold something this version of Snake does not know and would remove; update Snake on this Mac"))
        }
        // The helper answers once the tunnels have started, which can take
        // as long as its slowest tunnel (up to 30 s for OpenVPN), so a save
        // waits longer than the other calls.
        return try await call("PUT", config.saveTarget, body: JSONEncoder().encode(config.asSent), timeout: HelperClient.saveTimeout)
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

    public func pairNearby() async throws -> [PairServer] {
        do {
            return try await call("GET", "/v1/snakey/pair/nearby")
        } catch HelperError.refused(let why) where why.contains("404") {
            throw HelperError.refused(tr("This helper is older and cannot pair by icons; update it on the Helper page."))
        }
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

    public func startRouting() async throws -> HelperStatus {
        try await call("POST", "/v1/start")
    }

    public func stopRouting() async throws -> HelperStatus {
        try await call("POST", "/v1/stop", timeout: 5)
    }

    public func pause(minutes: Int) async throws -> HelperStatus {
        try await call("POST", "/v1/pause", body: JSONEncoder().encode(["minutes": minutes]))
    }

    public func resume() async throws -> HelperStatus {
        try await call("POST", "/v1/resume")
    }

    public func restartHelper() async throws {
        struct Answer: Decodable, Sendable { var restarting: Bool }
        do {
            let _: Answer = try await call("POST", "/v1/restart", timeout: 5)
        } catch HelperError.refused(let why) where why.contains("404") || why.contains("503") || why.lowercased().contains("not found") || why.contains("POST /v1/start") {
            // A helper from before this call (404 while routing, 503 while stopped).
            throw HelperError.refused(tr("This helper is older and cannot restart itself; update it on the Helper page."))
        }
    }

    public func restartTunnel(id: String) async throws -> HelperStatus {
        let path = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? id
        return try await call("POST", "/v1/tunnels/\(path)/restart")
    }

    public func checkTunnel(id: String) async throws -> TunnelHealth {
        let path = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id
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

    public func copies() async throws -> RouterCopies {
        try await call("GET", "/v1/home/copies?icons=1")
    }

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
            // A helper from before the rule check: check here.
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

    public func server() async throws -> ServerView {
        do {
            return try await call("GET", "/v1/server")
        } catch HelperError.refused(let why) where why.contains("404") {
            throw HelperError.refused(tr("This helper is older and cannot be a Snake Server; update it on the Helper page."))
        }
    }

    /// Where a setup made from this revision goes.
    public static func serverTarget(_ revision: String?) -> String {
        "/v1/server" + (revision.map { "?revision=" + pathSegment($0) } ?? "")
    }

    public func setServer(_ config: ServerConfig, revision: String?) async throws -> ServerView {
        // Answered once the servers have started again.
        try await call("PUT", Self.serverTarget(revision), body: JSONEncoder().encode(config), timeout: HelperClient.saveTimeout)
    }

    public func serverPairStart(name: String) async throws -> ServerPairing {
        try await call("POST", "/v1/server/pair", body: JSONEncoder().encode(PairWaitRequest(name: name)))
    }

    public func serverPairStatus() async throws -> ServerPairing {
        try await call("GET", "/v1/server/pair")
    }

    public func serverPairAnswer(id: String, match: Bool) async throws -> ServerPairing {
        try await call("POST", "/v1/server/pair/\(pathSegment(id))/answer", body: JSONEncoder().encode(["match": match]))
    }

    public func serverPairCancel(id: String) async throws {
        let _: ServerPairing = try await call("POST", "/v1/server/pair/\(pathSegment(id))/cancel")
    }

    public func addVPNClient(_ vpn: ServerVPN, name: String, host: String) async throws -> VPNProfile {
        // The profile is handed out once, so its answer is waited for
        // as long as a save's.
        var made: VPNProfile = try await call("POST", "/v1/server/\(vpn.rawValue)/clients",
                                              body: JSONEncoder().encode(["name": name, "host": host]), timeout: HelperClient.saveTimeout)
        made.vpn = vpn
        return made
    }

    public func removeVPNClient(_ vpn: ServerVPN, name: String) async throws -> ServerView {
        try await call("DELETE", "/v1/server/\(vpn.rawValue)/clients/\(pathSegment(name))", timeout: HelperClient.saveTimeout)
    }

    public func computers() async throws -> [Computer] {
        do {
            let list: [Computer]? = try await call("GET", "/v1/computers")
            return list ?? []
        } catch HelperError.refused(let why) where why.contains("404") {
            throw HelperError.refused(tr("This helper is older and cannot manage other computers; update it on the Helper page."))
        }
    }

    public func computersNearby() async throws -> [PairServer] {
        let list: [PairServer]? = try await call("GET", "/v1/computers/nearby")
        return list ?? []
    }

    public func computerPair(where: String, deviceName: String) async throws -> PairJoin {
        // Finding and greeting the computer can take a few seconds.
        try await call("POST", "/v1/computers/pair", body: JSONEncoder().encode(PairJoinRequest(where: `where`, name: deviceName)), timeout: 30)
    }

    public func computerPairAnswer(id: String, _ answer: PairAnswer) async throws -> ComputerPaired {
        // The person at an older computer may take a while to answer.
        try await call("POST", "/v1/computers/pair/\(pathSegment(id))/answer",
                       body: JSONEncoder().encode(answer), timeout: 600)
    }

    public func changeComputer(_ id: String, name: String, addr: String) async throws -> [Computer] {
        let _: Computer = try await call("PUT", "/v1/computers/\(pathSegment(id))", body: JSONEncoder().encode(["name": name, "addr": addr]))
        return try await computers()
    }

    public func removeComputer(_ id: String) async throws -> [Computer] {
        try await call("DELETE", "/v1/computers/\(pathSegment(id))")
    }

    public func policies() async throws -> [PolicySwitch] {
        let list: [PolicySwitch]? = try await call("GET", "/v1/policies")
        return list ?? []
    }

    public func setPolicy(_ id: Int, on: Bool) async throws -> [PolicySwitch] {
        // A policy's tunnel may have to start, as in a save.
        let list: [PolicySwitch]? = try await call("POST", "/v1/policies/\(id)", body: JSONEncoder().encode(["on": on]), timeout: HelperClient.saveTimeout)
        return list ?? []
    }

    public func control() async throws -> ControlView {
        do {
            return try await call("GET", "/v1/control")
        } catch HelperError.refused(let why) where why.contains("404") {
            throw HelperError.refused(tr("This helper is older and cannot be managed from other devices; update it on the Helper page."))
        }
    }

    public func setControl(on: Bool, port: Int) async throws -> ControlView {
        struct Q: Encodable { var on: Bool; var port: Int }
        return try await call("PUT", "/v1/control", body: JSONEncoder().encode(Q(on: on, port: port)))
    }

    public func removeController(_ name: String) async throws -> ControlView {
        try await call("DELETE", "/v1/control/controllers/\(pathSegment(name))")
    }

    public func controlPairStart() async throws -> ServerPairing {
        try await call("POST", "/v1/control/pair", body: JSONEncoder().encode(PairWaitRequest()))
    }

    public func controlPairStatus() async throws -> ServerPairing {
        try await call("GET", "/v1/control/pair")
    }

    public func controlPairAnswer(id: String, match: Bool) async throws -> ServerPairing {
        try await call("POST", "/v1/control/pair/\(pathSegment(id))/answer", body: JSONEncoder().encode(["match": match]))
    }

    public func controlPairCancel(id: String) async throws {
        let _: ServerPairing = try await call("POST", "/v1/control/pair/\(pathSegment(id))/cancel")
    }

    public func syncHome() async throws -> SyncHomeView {
        do {
            return try await call("GET", "/v1/sync/home")
        } catch HelperError.refused(let why) where HelperError.isOlder(why) {
            throw HelperError.refused(tr("This helper is older, and devices cannot sync through it; update it on the Helper page."))
        }
    }

    public func setSyncHome(on: Bool, port: Int) async throws -> SyncHomeView {
        struct Q: Encodable { var on: Bool; var port: Int }
        return try await call("PUT", "/v1/sync/home", body: JSONEncoder().encode(Q(on: on, port: port)))
    }

    public func removeSyncDevice(_ name: String) async throws -> SyncHomeView {
        try await call("DELETE", "/v1/sync/home/devices/\(pathSegment(name))")
    }

    public func restoreSync(_ tag: String) async throws -> SyncHomeView {
        try await call("POST", "/v1/sync/home/restore", body: JSONEncoder().encode(["tag": tag]))
    }

    public func clearSyncHome() async throws -> SyncHomeView {
        try await call("POST", "/v1/sync/home/clear")
    }

    public func syncHomePairStart() async throws -> ServerPairing {
        try await call("POST", "/v1/sync/home/pair", body: JSONEncoder().encode(PairWaitRequest()))
    }

    public func syncHomePairStatus() async throws -> ServerPairing {
        try await call("GET", "/v1/sync/home/pair")
    }

    public func syncHomePairCancel(id: String) async throws {
        let _: ServerPairing = try await call("POST", "/v1/sync/home/pair/\(pathSegment(id))/cancel")
    }

    public func homeLinkCall(_ method: String, _ path: String, body: Data?, timeout: Int) async throws -> Data {
        try await reply(method, "/v1/sync" + path, body: body, timeout: timeout)
    }

    public func interceptionCall(_ method: String, _ path: String, body: Data?) async throws -> Data {
        try await reply(method, path, body: body, timeout: 15)
    }

    public func followCall(_ method: String, _ path: String, body: Data?) async throws -> Data {
        // It may ask the router, and start with what that answers.
        try await reply(method, path, body: body, timeout: HelperClient.saveTimeout)
    }

    public func extensionCall(_ method: String, _ path: String, body: Data?) async throws -> Data {
        try await reply(method, path, body: body)
    }

    /// A question of Safari's extension, and the answer for it (BrowserLink).
    public func browser(_ question: Data) async -> Data {
        do {
            return BrowserLink.answer(status: 200, body: try await reply("POST", BrowserLink.path, body: question, timeout: Self.saveTimeout))
        } catch HelperError.refused(let why) {
            if HelperError.notRouting(HelperError.refused(why)) { return BrowserLink.failure(.off) }
            return HelperError.isOlder(why) ? BrowserLink.failure(.old) : BrowserLink.failure(.refused, why)
        } catch HelperError.badReply {
            return BrowserLink.failure(.refused) // it runs, and may have done it
        } catch {
            return BrowserLink.failure(.helper)
        }
    }

    /// Where a call goes, and how long it may take: this helper gives a
    /// computer's helper its own time first.
    public static func route(_ target: String, timeout: Int, computer: String?) -> (target: String, timeout: Int) {
        guard let computer, target.hasPrefix("/v1/") else { return (target, timeout) }
        return ("/v1/remote/\(pathSegment(computer))/" + target.dropFirst("/v1/".count), timeout + 10)
    }

    private func call<T: Decodable & Sendable>(_ method: String, _ target: String, body: Data? = nil,
                                               timeout: Int = 15) async throws -> T {
        let said = try await reply(method, target, body: body, timeout: timeout)
        do {
            return try GoTime.decoder().decode(T.self, from: said)
        } catch {
            throw HelperError.badReply("\(error)")
        }
    }

    private func reply(_ method: String, _ target: String, body: Data? = nil, timeout: Int = 15) async throws -> Data {
        let path = socketPath
        let (target, timeout) = Self.route(target, timeout: timeout, computer: computer)
        // The socket calls block, so they stay off the caller's thread.
        let reply = try await Task.detached {
            try UnixHTTP.request(socketPath: path, method: method, target: target, body: body, timeout: timeout)
        }.value
        guard (200..<300).contains(reply.status) else {
            let said = try? JSONDecoder().decode(HelperSaid.self, from: reply.body)
            throw HelperError.refused(said?.error ?? tr("The helper answered \(reply.status)."))
        }
        return reply.body
    }
}

/// An error answer: {"error": "..."}, with other keys beside it at times.
public struct HelperSaid: Decodable, Sendable { public var error: String }
