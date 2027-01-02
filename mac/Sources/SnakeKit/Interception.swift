import Foundation
import Observation

#if canImport(Security)
import Security
#endif

/// HTTPS interception (config.MITM in snake-core): Snake answers the
/// connections to listed sites itself, with certificates of an authority
/// that only this device has, and opens its own connections to the sites.
public struct Interception: Codable, Equatable, Sendable {
    /// Left out when off, as the helper does.
    public var on: Bool?
    /// Only sites whose name can be hidden are opened: an earlier setting,
    /// which can only be taken back.
    public var echOnly: Bool?
    /// The site's name goes on as the app sent it.
    public var echAsSent: Bool?
    /// Listed sites are opened also where the app hides their name (ECH).
    public var openECH: Bool?
    public var blockRefused: Bool?
    /// How much of one body live traffic keeps, in bytes: `KeptBodies`.
    /// Sent also as 0: without the field the helper keeps the one it has.
    public var keepBodies: Int64?
    /// Requests are noted only while an app shows them. Sent also as false:
    /// without the field the helper keeps the one it has.
    public var onlyWatched: Bool?
    /// Rules that come from elsewhere are used without the person's yes. Sent
    /// also as false: without the field the helper keeps the one it has.
    public var acceptIncoming: Bool?

    enum CodingKeys: String, CodingKey {
        case on
        case echOnly = "ech_only"
        case echAsSent = "ech_as_sent"
        case openECH = "open_ech"
        case blockRefused = "block_refused"
        case keepBodies = "keep_bodies"
        case onlyWatched = "only_watched"
        case acceptIncoming = "accept_incoming"
    }

    public init() {}

    public var isOn: Bool {
        get { on ?? false }
        set { on = newValue ? true : nil }
    }

    public var hiddenOnly: Bool {
        get { echOnly ?? false }
        set { echOnly = newValue ? true : nil }
    }

    /// The site's name is hidden (ECH) where the site can do that.
    public var upgradesECH: Bool {
        get { echAsSent != true }
        set { echAsSent = newValue ? nil : true }
    }

    public var opensECH: Bool {
        get { openECH ?? false }
        set { openECH = newValue ? true : nil }
    }

    public var blocksRefused: Bool {
        get { blockRefused ?? false }
        set { blockRefused = newValue ? true : nil }
    }

    public var kept: Int64 {
        get { keepBodies ?? 0 }
        set { keepBodies = newValue }
    }

    /// Requests are noted also while no app shows them.
    public var capturesUnseen: Bool {
        get { onlyWatched != true }
        set { onlyWatched = !newValue }
    }

    /// MITM rules from the other devices, a followed router or the web address
    /// of a list are used at once. What waits already goes on waiting.
    public var acceptsIncoming: Bool {
        get { acceptIncoming == true }
        set { acceptIncoming = newValue }
    }

    /// The choices for `kept`, and one that is none of them.
    var keptChoices: [(value: Int64, name: String)] {
        let all: [(value: Int64, name: String)] = [(0, tr("The start (64 KB)")), (1 << 20, "1 MB"), (10 << 20, "10 MB"), (100 << 20, "100 MB"), (1 << 30, "1 GB"), (-1, tr("Unlimited"))]
        return all.contains { $0.value == kept } ? all : all + [(kept, Exchange.size(kept))]
    }
}

extension Policy {
    /// The rules of the MITM tab as its editor shows them, one per line.
    /// The box says the version too.
    public var sitesText: String { mitm.isEmpty && from == nil && Hiss.isNewer(domains) ? "" : mitm.isEmpty && Hiss.isHiss(domains) ? Hiss.head + "\n" : mitm.joined(separator: "\n") }

    /// Takes the editor's text. Rules that wait go on waiting: only the
    /// button in the tab is a yes.
    /// - Parameter here: the lines of this device alone, which are added later.
    public mutating func setSites(_ text: String, here: String = "") {
        if Hiss.isHiss(text: text) {
            let lines = text.components(separatedBy: "\n")
            mitm = Hiss.isOnlyHead(lines) ? [] : lines
            dropHead()
        } else {
            mitm = Lines.split(text)
        }
        if Lines.split(here).isEmpty { settleHold() }
    }

    /// Something of its MITM tab is set.
    public var hasMITM: Bool { hasMITMRules || mitmAuto }

    /// The tab has rules, its own or those of lists.
    var hasMITMRules: Bool { !mitm.isEmpty || !content.isEmpty || !mitmLists.isEmpty }

    /// Puts a content rule in the place of `old`; at the end when there is no
    /// old one or it is gone.
    public mutating func save(_ rule: ContentRule, replacing old: ContentRule?) {
        if let old, let i = content.firstIndex(of: old) { content[i] = rule } else { content.append(rule) }
    }

    public mutating func delete(_ rule: ContentRule) {
        if let i = content.firstIndex(of: rule) { content.remove(at: i) }
        settleHold()
    }

    /// It names the same traffic, but for its rule lists
    /// (ClientConfig.takesSame).
    func takesSame(as old: Policy) -> Bool {
        allTraffic == old.allTraffic && allTrafficRules == old.allTrafficRules && apps == old.apps && excludeApps == old.excludeApps
            && domains == old.domains && asns == old.asns && cidrs == old.cidrs
    }

    /// It names no traffic: its MITM tab counts for what no policy takes.
    var takesNothing: Bool {
        allTraffic != true && apps.isEmpty && excludeApps.isEmpty && domains.isEmpty && asns.isEmpty && cidrs.isEmpty && lists.isEmpty
    }

    /// A line that is a name, or opens nothing: it says the same for any
    /// traffic.
    static func isPlain(_ line: String) -> Bool {
        line.hasPrefix("!") || line.hasPrefix("#") || line.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-.".contains($0)) }
    }

    public var hasSites: Bool { Hiss.isHiss(mitm) ? Hiss.count(mitm) > 0 : mitm.contains { !$0.hasPrefix("#") } }
}

extension ClientConfig {
    /// The interception settings; none are kept while they are empty.
    public var intercepts: Interception {
        get { mitm ?? Interception() }
        set { mitm = newValue == Interception() ? nil : newValue }
    }

    /// The policies whose rules came from elsewhere and are not used until
    /// the person says yes in their MITM tab.
    public var waitingForYes: [String] { policiesWaiting.map(\.name) }

    /// The same as waitingForYes, whole.
    public var policiesWaiting: [Policy] {
        policies.filter { $0.mitmHeld == true && ($0.hasSites || placesMITM($0) || !$0.content.isEmpty || !$0.mitmLists.isEmpty || $0.mitmAuto && !redirects(of: $0).isEmpty) }
    }

    /// The redirect: rules of a policy, those in its rule lists too. With a
    /// yes to its MITM rules Snake shows where these lead under the old name.
    ///
    /// Of rules in version 2 it is the whole text: a const above such a rule can
    /// say where it leads. The helper tells them apart by a mark of its own, and
    /// opens nothing of what goes on where it does not find that (mitmAgreed).
    public func redirects(of p: Policy) -> [String] {
        texts(of: p).flatMap { lines in
            guard Hiss.isHiss(lines) else { return lines.filter(Self.isRedirect) }
            return Hiss.redirects(lines).isEmpty ? [] : [lines.joined(separator: "\n")]
        }
    }

    /// The same to look at.
    public func shownRedirects(of p: Policy) -> [String] {
        texts(of: p).flatMap { Hiss.isHiss($0) ? Hiss.redirects($0) : $0.filter(Self.isRedirect) }
    }

    private func texts(of p: Policy) -> [[String]] {
        [p.domains] + p.lists.compactMap { name in ruleLists.first { $0.name == name }?.domains }
    }
}

/// A site of a policy's rules that needs interception, and whether it is
/// intercepted (config.NeedSite): a redirect: rule shows another site under
/// its name, for which that one has no certificate.
public struct NeededSite: Codable, Equatable, Sendable {
    public var rule: String
    public var site: String
    /// A state of a newer helper has no text here.
    public var state: String

    public init(rule: String, site: String, state: String) {
        (self.rule, self.site, self.state) = (rule, site, state)
    }

    var isIntercepted: Bool { state == "listed" || state == "auto" }

    /// Another device may have written it.
    var title: String { String((site.isEmpty ? rule : site).prefix(200)).escapingControls }

    var detail: String {
        switch state {
        case "listed": tr("Intercepted: a rule of this tab names it")
        case "auto": tr("Intercepted by itself")
        case "needed": tr("Not intercepted: the browser will warn that the page is not secure")
        case "left_out": tr("Not intercepted: a rule of this tab leaves it out")
        case "address": tr("Not intercepted: this is an address, and Snake intercepts sites by name")
        case "held": tr("Not intercepted until you use the rules that came from elsewhere")
        case "off": tr("Not intercepted: HTTPS interception is off")
        default: state.escapingControls
        }
    }

    /// Those that need something of the person first, each once.
    static func shown(_ all: [NeededSite]) -> [NeededSite] {
        var seen = Set<[String]>()
        let once = all.filter { seen.insert([$0.title, $0.state]).inserted }
        return once.filter { !$0.isIntercepted } + once.filter(\.isIntercepted)
    }
}

/// A word of the settings. One that a newer helper added stays as it is
/// written: an enum would refuse the whole configuration.
public protocol SettingsWord: RawRepresentable, Codable, Hashable, CaseIterable, Sendable where RawValue == String, AllCases == [Self] {}

extension SettingsWord {
    /// What a picker offers: the known ones, and this one if it is new.
    public var choices: [Self] { Self.allCases.contains(self) ? Self.allCases : Self.allCases + [self] }
}

/// A rule for what is inside intercepted connections (config.ContentRule).
public struct ContentRule: Codable, Equatable, Sendable {
    public var name: String?
    public var disabled: Bool?
    /// Names; each covers its subdomains, "*" is every site, "!name" is left
    /// out. Each optionally with a path.
    @NullAsEmpty public var sites: [String] = []
    /// App rules, as in a policy (empty: every app).
    @NullAsEmpty public var apps: [String] = []
    public var direction: Direction
    public var place: Place
    public var pattern: String
    public var regex: Bool?
    public var action: Action
    public var replace: String?

    enum CodingKeys: String, CodingKey {
        case name, disabled, sites, apps, direction, pattern, regex, action, replace
        case place = "where"
    }

    public struct Direction: SettingsWord {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        public static let upload = Self(rawValue: "upload")
        public static let download = Self(rawValue: "download")
        public static let allCases = [upload, download]

        public var title: String {
            switch self {
            case .upload: return tr("What the App Sends")
            case .download: return tr("What the Site Answers")
            default: return rawValue
            }
        }
    }

    public struct Place: SettingsWord {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        public static let url = Self(rawValue: "url")
        public static let headers = Self(rawValue: "headers")
        public static let body = Self(rawValue: "body")
        public static let allCases = [url, headers, body]

        public var title: String {
            switch self {
            case .url: return tr("Address")
            case .headers: return tr("Headers")
            case .body: return tr("Body")
            default: return rawValue
            }
        }
    }

    public struct Action: SettingsWord {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        public static let record = Self(rawValue: "record")
        public static let block = Self(rawValue: "block")
        public static let replace = Self(rawValue: "replace")
        public static let allCases = [record, block, replace]

        public var title: String {
            switch self {
            case .record, Self(rawValue: ""): return tr("Record It")
            case .block: return tr("Block It")
            case .replace: return tr("Replace It")
            default: return rawValue
            }
        }
    }

    public init(direction: Direction = .download, place: Place = .body, pattern: String = "", action: Action = .record) {
        self.direction = direction
        self.place = place
        self.pattern = pattern
        self.action = action
    }

    public var isOn: Bool {
        get { disabled != true }
        set { disabled = newValue ? nil : true }
    }

    /// Where a message of this direction can be looked at: only a request
    /// has an address.
    public var places: [Place] { place.choices.filter { $0 != .url || direction == .upload } }

    public var title: String { name ?? pattern }

    /// "Block It · What the Site Answers · Body".
    public var detail: String { [action.title, direction.title, place.title].joined(separator: " · ") }

    /// The apps as the editor shows them, one app: line each.
    public var appsText: String { apps.map(PolicyRules.appLine).joined(separator: "\n") }

    /// Takes the editor's text. Returns what is wrong with it.
    public mutating func setApps(_ text: String) -> String? {
        let lines = PolicyRules.parse(text, mode: .apps)
        if let problem = PolicyRules.problems(lines).first { return tr("Apps, ") + problem }
        if lines.contains(where: { $0.kind == .leftOut }) { return tr("A content rule cannot leave an app out: list the apps it is for.") }
        apps = lines.filter { $0.kind == .app }.map(\.value)
        return nil
    }

    /// As it is saved: without what its other choices make meaningless.
    public var tidied: ContentRule {
        var r = self
        r.name = r.name.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        if !r.places.contains(r.place) { r.place = .body }
        if r.action != .replace || r.replace?.isEmpty == true { r.replace = nil }
        if r.regex == false { r.regex = nil }
        return r
    }
}

/// A content rule being edited.
public struct ContentRuleDraft: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public var rule: ContentRule
    /// The rule as it is saved (nil: a new one).
    public var old: ContentRule?

    public init(_ rule: ContentRule = ContentRule(), old: ContentRule? = nil) {
        self.rule = rule
        self.old = old
    }
}

/// What the helper says about interception (mitm.Status).
public struct InterceptionStatus: Codable, Equatable, Sendable {
    public struct Info: Codable, Equatable, Sendable {
        public var subject: String
        public var fingerprint: String
        public var notAfter: Date

        enum CodingKeys: String, CodingKey {
            case subject, fingerprint
            case notAfter = "not_after"
        }
    }

    /// An app's connections to a site that are left alone, or blocked.
    public struct Passed: Codable, Equatable, Identifiable, Sendable {
        public var app: AppInfo
        public var name: String
        public var until: Date
        public var reason: String
        public var blocked: Bool?

        public var id: String { [name, app.id ?? "", app.path ?? ""].joined(separator: "\n") }
    }

    public var on: Bool
    public var ca: Info?
    /// Why nothing is intercepted though it is on.
    public var problem: String?
    public var intercepted: UInt64 = 0
    public var hidden: UInt64 = 0
    @NullAsEmpty public var list: [Passed] = []
}

/// The certificate authority, to be trusted by the system.
public struct Authority: Codable, Equatable, Sendable {
    public var info: InterceptionStatus.Info
    public var der: Data
    /// An Apple configuration profile that installs it.
    public var profile: String
    /// A certificate by the authority for a name no site has: the system
    /// says whether it is good.
    public var probe: Data
    public var probeName: String

    enum CodingKeys: String, CodingKey {
        case info, der, profile, probe
        case probeName = "probe_name"
    }
}

/// One request and its answer (inspect.Event).
public struct Exchange: Codable, Equatable, Identifiable, Sendable {
    public struct Match: Codable, Equatable, Sendable {
        public var rule: String
        public var action: String
        public var count: Int
    }

    public var id: UInt64
    public var time: Date
    /// The connection it came on (FlowRecord.conn).
    public var conn: UInt64?
    public var app: AppInfo
    /// "http" for a page without HTTPS; an older helper does not say.
    public var scheme: String?
    public var host: String
    public var method: String
    public var path: String
    public var status: Int?
    public var sent: Int64
    public var received: Int64
    public var ms: Int64
    public var done: Bool
    public var blocked: String?
    public var edited: Bool?
    /// Snake answered it, not the site.
    public var faked: Bool?
    @NullAsEmpty public var matches: [Match] = []
    public var error: String?
    /// A person sent it, not the app.
    public var again: Bool?
    /// It waited for a person: "waiting", "sent", "changed" or "stopped".
    public var held: String?
    /// The same for its answer.
    public var heldAnswer: String?
    public var hasContent: Bool?
    @NullAsEmpty public var requestHeaders: [String] = []
    @NullAsEmpty public var answerHeaders: [String] = []
    public var requestBody: String?
    public var answerBody: String?
    /// What to draw of the above; an older helper does not say.
    public var parsed: ParsedExchange?
    /// It became a WebSocket, which is done when its connection ends.
    public var webSocket: Bool?
    /// Its answer comes, or came, bit by bit; an older helper does not say.
    public var stream: Bool?
    /// The browser's extension told of it, and Snake saw nothing of it on the way.
    public var browser: Told?
    public var messagesSent: Int?
    public var messagesReceived: Int?
    /// The beginnings of the newest ones, the oldest first. A list has none.
    @NullAsEmpty public var messages: [SocketMessage] = []

    /// The whole bodies, if more than the start is kept (`saveBody`).
    public var wholeRequest: Whole?
    public var wholeAnswer: Whole?

    public struct Told: Codable, Equatable, Sendable {
        /// The site of the page that asked.
        public var page: String?
        /// "script", "image"…, in the browser's words.
        public var kind: String?
    }

    public struct Whole: Codable, Equatable, Sendable {
        public var size: Int64
        /// It was longer.
        public var cut: Bool?
    }

    enum CodingKeys: String, CodingKey {
        case id, time, conn, app, scheme, host, method, path, status, sent, received, ms, done, blocked, edited, faked, matches, error, again, held, parsed, messages
        case stream, browser
        case webSocket = "websocket"
        case messagesSent = "msgs_sent"
        case messagesReceived = "msgs_received"
        case heldAnswer = "held_answer"
        case hasContent = "has_content"
        case requestHeaders = "req_headers"
        case answerHeaders = "resp_headers"
        case requestBody = "req_body"
        case answerBody = "resp_body"
        case wholeRequest = "req_whole"
        case wholeAnswer = "resp_whole"
    }

    /// A name for a file with a body. It is made of what comes from outside.
    func fileName(sent: Bool) -> String {
        let headers = sent ? requestHeaders : answerHeaders
        let type = headers.first { $0.lowercased().hasPrefix("content-type:") }?.lowercased() ?? ""
        let last = path.prefix { $0 != "?" }.split(separator: "/").last ?? ""
        let plain = String(last.unicodeScalars.map { $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || "._-".unicodeScalars.contains($0)) ? Character($0) : "_" })
        let name = String(plain.drop { $0 == "." }.suffix(80).drop { $0 == "." })
        if !sent, name.contains(".") { return name }
        let ends = [("json", "json"), ("html", "html"), ("javascript", "js"), ("css", "css"), ("svg", "svg"), ("xml", "xml"), ("png", "png"), ("jpeg", "jpg"), ("gif", "gif"),
                    ("webp", "webp"), ("mp4", "mp4"), ("pdf", "pdf"), ("zip", "zip"), ("text/", "txt")]
        return (sent ? "request" : name.isEmpty ? "answer" : name) + "." + (ends.first { type.contains($0.0) }?.1 ?? "bin")
    }

    /// How it went: "200", "Blocked", "Failed".
    public var outcome: String {
        if isWaiting { return tr("Paused") }
        if held == "stopped" || heldAnswer == "stopped" { return tr("Stopped") }
        if blocked != nil { return tr("Blocked") }
        if error != nil { return tr("Failed") }
        if isOpenSocket { return tr("Connected") }
        if let status { return String(status) }
        return done ? tr("No answer") : tr("Waiting…")
    }

    /// A WebSocket that goes on, maybe for hours.
    var isOpenSocket: Bool { webSocket == true && !done }
    /// More of its answer comes, maybe for as long.
    var isStreaming: Bool { stream == true && !done }
    var staysOpen: Bool { isOpenSocket || isStreaming }
    /// "200 · Streaming"
    var progress: String { isStreaming && !isWaiting ? outcome + " · " + tr("Streaming") : outcome }
    var messageCount: Int { (messagesSent ?? 0) + (messagesReceived ?? 0) }

    public var failed: Bool { blocked != nil || error != nil }

    /// It waits for the person.
    public var isWaiting: Bool { (held == "waiting" || heldAnswer == "waiting") && !done }
    /// What waits is its answer.
    var answerWaits: Bool { heldAnswer == "waiting" && !done }

    var symbol: String {
        if isWaiting { return "pause.circle" }
        if blocked != nil { return "nosign" }
        if error != nil { return "exclamationmark.triangle" }
        if webSocket == true { return "arrow.up.arrow.down" }
        if isStreaming { return "dot.radiowaves.left.and.right" }
        return done ? "arrow.down" : "hourglass"
    }

    /// The names come from outside.
    public var shownHost: String { host.escapingControls }
    public var shownMethod: String { method.escapingControls }
    public var place: String { (host + path).escapingControls }
    public var address: String { ((scheme == "http" ? "http://" : "https://") + host + path).escapingControls }

    static func size(_ n: Int64) -> String { n == 0 ? "0 B" : ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    /// Why there is less to see than one may expect. Not for one of the list,
    /// which has no contents.
    var missing: [String] {
        if browser != nil { return [tr("Your browser told Snake of this request. Snake did not see it itself, so there are no headers and bodies.")] }
        var why: [String] = []
        if held == "stopped" {
            why.append(tr("You stopped this request, so there is no answer from the site."))
        } else if blocked == "upload" { why.append(tr("Snake blocked this request, so there is no answer from the site."))
        } else if heldAnswer == "stopped" { why.append(tr("You stopped this answer, so the app did not get it."))
        }
        if done, requestHeaders.isEmpty, answerHeaders.isEmpty {
            why.append(tr("Its headers and bodies were not kept. Switch live traffic on before the request is made."))
        }
        return why
    }

    /// Something was kept that looks different parsed and raw: a header, a
    /// body or a message. An address with parameters alone is not.
    func hasRaw(request: Bool = true, answer: Bool = true, messages: Bool = true) -> Bool {
        guard let parsed else { return false }
        return request && (!requestHeaders.isEmpty || parsed.requestBody?.raw.isEmpty == false)
            || answer && (!answerHeaders.isEmpty || parsed.answerBody?.raw.isEmpty == false)
            || messages && self.messages.contains(where: \.opens)
    }

    mutating func dropContents() {
        (requestHeaders, answerHeaders, requestBody, answerBody, parsed) = ([], [], nil, nil, nil)
        messages = []
        (wholeRequest, wholeAnswer) = (nil, nil)
    }

    /// "Safari · 1.2 KB · changed by a rule".
    public var detail: String {
        var parts = [String]()
        if !app.shownName.isEmpty { parts.append(app.shownName) }
        if webSocket == true { parts.append(messageCount == 1 ? tr("1 message") : tr("\(messageCount) messages")) }
        if stream == true, !isWaiting, held != "stopped", heldAnswer != "stopped" { parts.append(done ? tr("Streamed") : tr("Streaming")) }
        if let browser {
            if let page = browser.page, !page.isEmpty { parts.append(tr("for \(page.escapingControls)")) }
        } else if done || webSocket != true && received > 0 { parts.append(Self.size(received)) }
        if again == true { parts.append(tr("sent by you")) }
        if held == "changed" || heldAnswer == "changed" { parts.append(tr("changed by you")) } else if edited == true { parts.append(tr("changed by a rule")) }
        if faked == true { parts.append(tr("a fake response")) }
        return parts.joined(separator: " · ")
    }
}

/// A message of a WebSocket (inspect.Message), of which a list has the start.
public struct SocketMessage: Codable, Equatable, Identifiable, Sendable {
    /// Counts the messages of the connection.
    public var n: UInt64
    public var time: Date
    /// By the app; otherwise by the site.
    public var sent: Bool?
    /// "text", "binary" or "close", the goodbye of a side.
    public var kind: String
    public var size: Int64
    public var text: String?
    public var code: Int?
    public var blocked: Bool?
    public var edited: Bool?

    public var id: UInt64 { n }
    /// There is more to see than its line.
    var opens: Bool { kind != "close" && size > 0 }

    /// What a list shows of it.
    var line: String {
        let text = (text ?? "").escapingControls
        switch kind {
        case "close": return [tr("Closed the connection"), code.map(String.init) ?? "", text].filter { !$0.isEmpty }.joined(separator: " · ")
        case "binary": return tr("Binary data")
        default: return size == 0 ? tr("Empty message") : text
        }
    }

    /// "2 KB · Blocked".
    var detail: String {
        var parts = [Exchange.size(size)]
        if blocked == true { parts.append(tr("Blocked")) }
        if edited == true { parts.append(tr("changed by a rule")) }
        return parts.joined(separator: " · ")
    }

    /// One message with what to draw of it.
    public struct Whole: Codable, Sendable {
        public var parsed: ParsedExchange.Body?
    }
}

/// What is going through intercepted connections (inspect.Live).
public struct LiveTraffic: Codable, Equatable, Sendable {
    @NullAsEmpty public var events: [Exchange] = []
    public var seq: UInt64 = 0
    public var content = false
    /// Requests that no rule was for stay without `content`. An older helper
    /// does not say so, and removes them.
    public var stay: Bool?
    /// The sites of which something waits for the person.
    @NullAsEmpty public var hold: [String] = []
    /// What of them: see HoldWhat. An older helper does not say.
    public var holdWhat: HoldWhat?

    enum CodingKeys: String, CodingKey {
        case events, seq, content, stay, hold
        case holdWhat = "hold_what"
    }

    public init() {}

    /// The most the helper keeps too.
    public static let most = 200

    /// Takes the answer to "what is new after `after`".
    public mutating func add(_ new: LiveTraffic, after: UInt64) {
        // Cleared, or read again from the start, since it was asked.
        guard after == seq else { return }
        // A helper that started again counts from the beginning.
        if new.seq < after { events = [] }
        var place = Dictionary(uniqueKeysWithValues: events.enumerated().map { ($0.element.id, $0.offset) })
        for e in new.events {
            if let i = place[e.id] {
                events[i] = e
            } else {
                place[e.id] = events.count
                events.append(e)
            }
        }
        if events.count > Self.most {
            events.sort { $0.id < $1.id }
            // As the helper does: a WebSocket or a stream that goes on stays,
            // but not more than half of the list is for those.
            let open = events.filter(\.staysOpen).suffix(Self.most / 2)
            let stay = Set((open + events.filter { !$0.staysOpen }.suffix(Self.most - open.count)).map(\.id))
            events.removeAll { !stay.contains($0.id) }
        }
        seq = new.seq
        (hold, holdWhat) = (new.hold, new.holdWhat)
        switched(to: new.content, stay: new.stay == true)
    }

    /// Without the switch what the browser told of goes, and with an older helper
    /// (not `stay`) all that no content rule was for, as in the helper.
    mutating func switched(to on: Bool, stay: Bool) {
        content = on
        if !on { (hold, holdWhat) = ([], nil) }
        if !on { events.removeAll { stay ? $0.browser != nil : $0.matches.isEmpty } }
    }
}

/// What of a site waits.
public struct HoldWhat: SettingsWord {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let requests = HoldWhat(rawValue: "")
    public static let answers = HoldWhat(rawValue: "answers")
    public static let both = HoldWhat(rawValue: "both")
    public static let allCases = [requests, answers, both]

    /// Beside the others, on a third of an iPhone's width: longer ones are cut off.
    var title: String {
        switch self {
        case .answers: tr("Answers")
        case .both: tr("Both")
        default: tr("Requests")
        }
    }
}

/// What the helper made of a body so that it can be edited.
enum BodyFormat {
    static let protobuf = "protobuf"

    /// For one that it does not know, nothing is said.
    static func note(_ format: String?) -> String? {
        format == protobuf ? tr("This is Protobuf, written with the numbers of its fields. Snake turns it back into bytes.") : nil
    }
}

/// A request as the person edits it (inspect.Draft).
public struct RequestDraft: Codable, Equatable, Sendable {
    public var method = ""
    public var url = ""
    @NullAsEmpty public var headers: [String] = []
    public var body = ""
    /// What `body` is, unless it is all of it: "cut", "missing", "other" or "fixed".
    public var bodyState: String?
    /// "protobuf": `body` is a text that stands for the bytes. It goes back as it came.
    public var bodyFormat: String?
    /// The request it was made from.
    public var from: UInt64 = 0

    enum CodingKeys: String, CodingKey {
        case method, url, headers, body, from
        case bodyState = "body_state"
        case bodyFormat = "body_format"
    }

    /// The body goes as it is.
    public var isBodyFixed: Bool { bodyState == "fixed" }

    public var bodyNote: String? {
        switch bodyState {
        case nil, "": BodyFormat.note(bodyFormat)
        case "cut": tr("Only the start of the body was kept. What you send is what is written here.")
        case "missing": tr("The body is not text, or was not kept. What you send is what is written here.")
        case "other": tr("The body is not plain text, so some of it may not be as it was.")
        default: tr("The body goes as it is. It cannot be changed because it is long, compressed or not plain text.")
        }
    }

    /// The editor's text, a header a line.
    public var headerText: String {
        get { headers.joined(separator: "\n") }
        set { headers = Self.lines(newValue) }
    }

    static func lines(_ text: String) -> [String] { text.split(whereSeparator: \.isNewline).map(String.init) }
}

/// The answer of a site as the person edits it (inspect.Reply).
public struct AnswerDraft: Codable, Equatable, Sendable {
    public var status = 200
    @NullAsEmpty public var headers: [String] = []
    public var body = ""
    public var bodyState: String?
    /// As RequestDraft's.
    public var bodyFormat: String?

    enum CodingKeys: String, CodingKey {
        case status, headers, body
        case bodyState = "body_state"
        case bodyFormat = "body_format"
    }

    /// The body goes as it is.
    public var isBodyFixed: Bool { bodyState == "fixed" }

    public var bodyNote: String? {
        isBodyFixed ? tr("The body goes as it is. It cannot be changed because it is long, still on its way or not plain text. Such an answer waits for 2 minutes at most.") : BodyFormat.note(bodyFormat)
    }
}

/// What becomes of an answer that waits (inspect.ReplyAnswer).
public struct HeldReply: Codable, Equatable, Sendable {
    public var stop: Bool?
    public var answer: AnswerDraft?

    public init(stop: Bool? = nil, answer: AnswerDraft? = nil) {
        self.stop = stop
        self.answer = answer
    }
}

/// What becomes of a request that waits (inspect.Answer).
public struct HeldAnswer: Codable, Equatable, Sendable {
    public var stop: Bool?
    public var draft: RequestDraft?

    public static let go = HeldAnswer()
    public static let stop = HeldAnswer(stop: true)

    public init(stop: Bool? = nil, draft: RequestDraft? = nil) {
        self.stop = stop
        self.draft = draft
    }
}

/// A command that sends a request once more. `loses`: it is not all of it.
public struct CurlCommand: Codable, Equatable, Sendable {
    public var text: String
    public var loses: Bool?
}

/// The helper's answer to a request sent again: the number of the new one.
private struct SentRequest: Decodable { var id: UInt64 }

struct HoldOrder: Codable {
    var sites: [String]
    var what: HoldWhat?
}

private struct BodyPiece: Decodable {
    var data: Data
    /// Where the next one begins (nil: this is the last).
    var next: Int64?
}

extension HelperAPI {
    static var noInterception: String { tr("The Snake that runs the policies is older and cannot intercept HTTPS. Update it first.") }

    func askInterception<T: Decodable>(_ method: String, _ path: String, _ body: Data? = nil) async throws -> T {
        do {
            let said = try await interceptionCall(method, "/v1/mitm" + path, body: body)
            do { return try GoTime.decoder().decode(T.self, from: said) } catch { throw HelperError.badReply("\(error)") }
        } catch HelperError.refused(let why) where HelperError.isOlder(why) {
            throw HelperError.refused(Self.noInterception)
        }
    }

    public func interception() async throws -> InterceptionStatus { try await askInterception("GET", "") }
    /// The authority; it is made when interception is first switched on.
    public func authority() async throws -> Authority { try await askInterception("GET", "/ca") }
    /// The sites of a policy, maybe one that is not saved, that need interception.
    func neededSites(_ p: Policy) async throws -> [NeededSite] { try await askInterception("POST", "/needs", JSONEncoder().encode(["policy": p])) }
    func fakeCall(_ body: Data) async throws -> FakeLine { try await askInterception("POST", "/fake", body) }
    public func newAuthority() async throws -> Authority { try await askInterception("POST", "/ca") }
    /// Tries again the apps and sites that were left alone.
    public func askAgain() async throws -> InterceptionStatus { try await askInterception("DELETE", "/passed") }
    // While this is asked for, all requests are noted. quiet: only an older
    // helper reads it, and notes them only while it keeps their contents.
    public func liveTraffic(after seq: UInt64) async throws -> LiveTraffic { try await askInterception("GET", "/live?quiet=1&after=\(seq)") }
    public func exchange(_ id: UInt64) async throws -> Exchange { try await askInterception("GET", "/live/\(id)?parsed=1") }
    /// All that is kept of a message.
    public func message(_ n: UInt64, of id: UInt64) async throws -> SocketMessage.Whole { try await askInterception("GET", "/live/\(id)/messages/\(n)") }
    public func keepContent(_ on: Bool) async throws -> LiveTraffic { try await askInterception("PUT", "/live?quiet=1", JSONEncoder().encode(["content": on])) }
    public func requestDraft(_ id: UInt64) async throws -> RequestDraft { try await askInterception("GET", "/live/\(id)/request") }
    /// Sends it the way that the app's own would go. The answer is in the list.
    public func sendAgain(_ draft: RequestDraft) async throws {
        let _: SentRequest = try await askInterception("POST", "/send", JSONEncoder().encode(draft))
    }
    /// Has what these sites are asked or answer wait, in place of what waited before. None: nothing waits.
    public func hold(_ sites: [String], _ what: HoldWhat = .requests) async throws -> LiveTraffic {
        try await askInterception("PUT", "/hold?quiet=1", JSONEncoder().encode(HoldOrder(sites: sites, what: what)))
    }
    /// The answer that waits.
    public func answerDraft(_ id: UInt64) async throws -> AnswerDraft { try await askInterception("GET", "/live/\(id)/answer") }
    public func passOn(_ id: UInt64, _ reply: HeldReply) async throws -> LiveTraffic { try await askInterception("POST", "/live/\(id)/answer?quiet=1", JSONEncoder().encode(reply)) }
    public func letGo(_ id: UInt64, _ answer: HeldAnswer) async throws -> LiveTraffic { try await askInterception("POST", "/live/\(id)/go?quiet=1", JSONEncoder().encode(answer)) }
    public func curl(_ id: UInt64) async throws -> CurlCommand { try await askInterception("GET", "/live/\(id)/curl") }
    /// What the helper says when it keeps none of the requests asked for.
    private static var isGone: String { "this is no longer kept" }
    /// A HAR file of these requests (none: of all). Of many it is asked for
    /// in parts: the iPhone gives its VPN little memory.
    public func har(_ ids: [UInt64], logins: Bool) async throws -> Data {
        let size = 10
        if ids.count > size {
            var parts: [Data] = []
            var gone: (any Error)?
            for i in stride(from: 0, to: ids.count, by: size) {
                // Meanwhile the oldest may no longer be kept.
                do {
                    parts.append(try await har(Array(ids[i..<min(i + size, ids.count)]), logins: logins))
                } catch HelperError.refused(Self.isGone) { gone = HelperError.refused(Self.isGone) }
            }
            if parts.isEmpty, let gone { throw gone }
            return try joinedHAR(parts)
        }
        let choice = [ids.isEmpty ? nil : "id=" + ids.map(String.init).joined(separator: ","), logins ? "logins=1" : nil].compactMap { $0 }
        return try await interceptionCall("GET", "/v1/mitm/har" + (choice.isEmpty ? "" : "?" + choice.joined(separator: "&")), body: nil)
    }
    /// Writes all that is kept of a body to a file.
    func saveBody(_ id: UInt64, sent: Bool, to file: URL) async throws {
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        let out = try FileHandle(forWritingTo: file)
        defer { try? out.close() }
        var from: Int64 = 0
        repeat {
            try Task.checkCancellation()
            let piece: BodyPiece = try await askInterception("GET", "/live/\(id)/body?of=\(sent ? "request" : "answer")&from=\(from)")
            try out.write(contentsOf: piece.data)
            from = piece.next ?? 0
        } while from > 0
    }

    public func clearLive() async throws -> LiveTraffic { try await askInterception("DELETE", "/live?quiet=1") }

    public func interceptionCall(_ method: String, _ path: String, body: Data?) async throws -> Data {
        throw HelperError.refused(Self.noInterception)
    }
}

/// One HAR file of several.
func joinedHAR(_ parts: [Data]) throws -> Data {
    var file: [String: Any] = [:], log: [String: Any] = [:], entries: [Any] = []
    for part in parts {
        guard let one = try JSONSerialization.jsonObject(with: part) as? [String: Any], let its = one["log"] as? [String: Any] else { throw CocoaError(.coderReadCorrupt) }
        (file, log) = (one, its)
        entries += its["entries"] as? [Any] ?? []
    }
    log["entries"] = entries
    file["log"] = log
    return try JSONSerialization.data(withJSONObject: file, options: [.withoutEscapingSlashes, .sortedKeys])
}

/// What the interception page shows beside the settings. It is read while
/// the page is open.
@MainActor @Observable
public final class InterceptionState {
    public private(set) var status: InterceptionStatus?
    public private(set) var authority: Authority?
    /// Whether the system trusts the authority (nil: not asked yet).
    public private(set) var trusted: Bool?
    public private(set) var problem: String?
    /// A new authority is being made.
    public private(set) var renewing = false
    /// Counts what the person did: an answer asked for before is dropped.
    @ObservationIgnored private var turn = 0

    public init() {}

    /// here: the helper is this device's own, so its system can be asked.
    public func read(_ helper: any HelperAPI, here: Bool) async {
        let mine = turn
        do {
            let s = try await helper.interception()
            guard mine == turn, !Task.isCancelled else { return }
            status = s
            problem = nil
            guard s.ca != nil else {
                (authority, trusted) = (nil, nil)
                return
            }
            if authority?.info.fingerprint != s.ca?.fingerprint {
                let a = try await helper.authority()
                guard mine == turn, !Task.isCancelled else { return }
                (authority, trusted) = (a, nil)
            }
            if here, let a = authority {
                let t = await a.isTrusted()
                if mine == turn, !Task.isCancelled { trusted = t }
            }
        } catch {
            if mine == turn, !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    /// Shows an empty list at once. Returns why it stays.
    public func askAgain(_ helper: any HelperAPI) async -> String? {
        turn += 1
        let was = status?.list
        status?.list = []
        do {
            let s = try await helper.askAgain()
            turn += 1
            status = s
            return nil
        } catch {
            turn += 1
            if let was { status?.list = was }
            return error.localizedDescription
        }
    }

    /// Replaces the authority. Returns why there is no new one.
    public func renew(_ helper: any HelperAPI) async -> String? {
        renewing = true
        turn += 1
        defer {
            renewing = false
            turn += 1
        }
        do {
            let a = try await helper.newAuthority()
            (authority, trusted) = (a, nil)
            status?.ca = a.info
            status?.list = []
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// The person changed what the system trusts.
    public func trustChanged(to now: Bool) {
        turn += 1
        trusted = now
    }
}

extension Authority {
    /// Whether the system would take a certificate of this authority for a
    /// site's. (iOS trusts an installed one for sites only after one more
    /// switch: https://support.apple.com/en-us/102390)
    public func isTrusted() async -> Bool {
        #if canImport(Security)
        // It may block (Apple: "avoid calling it from the main thread").
        await Task.detached { [self] in
            guard let leaf = SecCertificateCreateWithData(nil, probe as CFData), let root = SecCertificateCreateWithData(nil, der as CFData)
            else { return false }
            var trust: SecTrust?
            let policy = SecPolicyCreateSSL(true, probeName as CFString)
            guard SecTrustCreateWithCertificates([leaf, root] as CFArray, policy, &trust) == errSecSuccess, let trust else { return false }
            return SecTrustEvaluateWithError(trust, nil)
        }.value
        #else
        false
        #endif
    }
}

#if os(macOS)
extension Authority {
    /// Has macOS trust the authority for sites, for this user: macOS asks
    /// for the password. (The helper cannot do it: a change of what is
    /// trusted needs the person, whoever asks:
    /// https://developer.apple.com/forums/thread/724006)
    /// Returns why not; "" when the person cancelled.
    public func trust() async -> String? {
        await Task.detached { [self] in
            guard let cert = SecCertificateCreateWithData(nil, der as CFData) else { return tr("The certificate cannot be read.") }
            let added = SecItemAdd([kSecClass: kSecClassCertificate, kSecValueRef: cert] as [CFString: Any] as CFDictionary, nil)
            guard added == errSecSuccess || added == errSecDuplicateItem else { return Self.words(added) }
            // The keys as SecTrustSettings.h has them.
            let settings: [[String: Any]] = [[
                "kSecTrustSettingsPolicy": SecPolicyCreateSSL(true, nil),
                "kSecTrustSettingsResult": NSNumber(value: SecTrustSettingsResult.trustRoot.rawValue),
            ]]
            let set = SecTrustSettingsSetTrustSettings(cert, .user, settings as CFArray)
            return set == errSecSuccess ? nil : Self.words(set)
        }.value
    }

    /// Takes the trust back and the certificate out of the keychain.
    public func distrust() async -> String? {
        await Task.detached { [self] in
            guard let cert = SecCertificateCreateWithData(nil, der as CFData) else { return tr("The certificate cannot be read.") }
            let gone = SecTrustSettingsRemoveTrustSettings(cert, .user)
            guard gone == errSecSuccess || gone == errSecItemNotFound else { return Self.words(gone) }
            SecItemDelete([kSecClass: kSecClassCertificate, kSecMatchItemList: [cert]] as [CFString: Any] as CFDictionary)
            return nil
        }.value
    }

    private static func words(_ status: OSStatus) -> String {
        // errAuthorizationCanceled is what the password window gives.
        if status == errSecUserCanceled || status == -60006 { return "" }
        return (SecCopyErrorMessageString(status, nil) as String?) ?? "\(status)"
    }
}
#endif

/// The requests in intercepted connections, for the Activity page. They are
/// read while the page is open.
@MainActor @Observable
public final class LiveTrafficState {
    public private(set) var live = LiveTraffic()
    public private(set) var problem: String?
    /// What the person chose and the helper has not answered yet.
    private var wanted: Bool?
    @ObservationIgnored private var sending = false
    /// Counts what the person did: an answer asked for before is dropped.
    @ObservationIgnored private var turn = 0
    /// Choices of `hold` on their way: what is read meanwhile may not have them yet.
    @ObservationIgnored private var holds = 0

    public init() {}

    /// The requests are looked at, and kept with their contents.
    public var isOn: Bool { wanted ?? live.content }

    public func read(_ helper: any HelperAPI) async {
        let (mine, after) = (turn, live.seq)
        do {
            let new = try await helper.liveTraffic(after: after)
            guard mine == turn, holds == 0, !Task.isCancelled else { return }
            if !new.events.isEmpty || new.seq != after || new.content != live.content || new.hold != live.hold || new.holdWhat != live.holdWhat { live.add(new, after: after) }
            if problem != nil { problem = nil }
        } catch {
            if mine == turn, !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    /// For the automatic pictures: SNAKE_TEST_EDIT or SNAKE_OPEN is
    /// activity-live, activity-request, activity-picture, activity-blocked,
    /// activity-messages, activity-paused or activity-answer. The switch goes on, and the request to open is given back.
    public func openForTest(_ helper: any HelperAPI) async -> Exchange? {
        let env = ProcessInfo.processInfo.environment
        guard let i = ["activity-live": 0, "activity-request": 1, "activity-picture": 2, "activity-blocked": 3, "activity-messages": 4, "activity-paused": 5, "activity-answer": 7][env["SNAKE_TEST_EDIT"] ?? env["SNAKE_OPEN"] ?? ""] else { return nil }
        _ = await keepContent(true, helper)
        if i >= 5 { _ = await hold(["example.com"], i == 5 ? .requests : .both, helper) }
        await read(helper)
        return i == 0 ? nil : live.events.first { $0.id == UInt64(i) }
    }

    /// The page is closed: it reads everything again when it comes back.
    public func forget() {
        turn += 1
        live = LiveTraffic()
        problem = nil
    }

    /// Empties the list at once. Returns why it stays.
    public func clear(_ helper: any HelperAPI) async -> String? {
        turn += 1
        let was = live.events
        live.events = []
        defer { turn += 1 }
        do {
            let new = try await helper.clearLive()
            live.seq = max(live.seq, new.seq)
            return nil
        } catch {
            live.events = was
            return error.localizedDescription
        }
    }

    /// The sites of which something waits.
    public var holding: [String] { live.hold }
    var holdingWhat: HoldWhat { live.holdWhat ?? .requests }
    public var waiting: Int { live.events.count { $0.isWaiting } }

    /// What waits, or what would, in words. sites: as they are shown.
    func waitingText(_ sites: String) -> String {
        let answers = live.events.count { $0.answerWaits }
        switch (waiting - answers, answers) {
        case (0, 0):
            switch holdingWhat {
            case .answers: return tr("Answers of \(sites) are paused.")
            case .both: return tr("Requests to \(sites) and their answers are paused.")
            default: return tr("Requests to \(sites) are paused.")
            }
        case (1, 0): return tr("1 request waits for you.")
        case (let n, 0): return tr("\(n) requests wait for you.")
        case (0, 1): return tr("1 answer waits for you.")
        case (0, let n): return tr("\(n) answers wait for you.")
        case (let r, let a): return tr("\(r + a) requests and answers wait for you.")
        }
    }

    /// The person's text as sites: "example.com, *.example.org".
    public static func sites(_ text: String) -> [String] {
        text.split { $0 == "," || $0 == ";" || $0.isWhitespace }.map(String.init)
    }

    /// Has what these sites are asked or answer wait (none: nothing waits). Returns why not.
    public func hold(_ sites: [String], _ what: HoldWhat, _ helper: any HelperAPI) async -> String? {
        turn += 1
        let mine = turn, was = (live.hold, live.holdWhat)
        (live.hold, live.holdWhat) = (sites, what)
        holds += 1
        defer { holds -= 1 }
        do {
            let new = try await helper.hold(sites, what)
            if mine == turn {
                turn += 1
                (live.hold, live.holdWhat) = (new.hold, new.holdWhat)
            }
            return nil
        } catch {
            if mine == turn {
                turn += 1
                (live.hold, live.holdWhat) = was
            }
            return error.localizedDescription
        }
    }

    /// Lets a waiting request go, changed or not, or stops it. Returns why not.
    public func letGo(_ id: UInt64, _ answer: HeldAnswer, _ helper: any HelperAPI) async -> String? {
        do {
            _ = try await helper.letGo(id, answer)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Returns why the choice was undone. Of several quick ones the last counts.
    public func keepContent(_ on: Bool, _ helper: any HelperAPI) async -> String? {
        wanted = on
        guard !sending else { return nil }
        sending = true
        defer { (sending, wanted) = (false, nil) }
        while let w = wanted {
            do {
                let new = try await helper.keepContent(w)
                turn += 1
                live.switched(to: new.content, stay: new.stay == true)
                if wanted == w { return nil }
            } catch {
                return error.localizedDescription
            }
        }
        return nil
    }
}
