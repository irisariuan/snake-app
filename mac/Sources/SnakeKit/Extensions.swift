import Foundation
import Observation

// Extensions: scripts that a person wrote and that rules ask (snake-core
// shared/extension, daemon/extensions.go). The code is in the settings;
// whether it may run is decided on each device, for each version of it.

/// The code of an extension, as saved (snake-core config.Extension).
public struct ExtensionCode: Codable, Equatable, Sendable {
    public var name: String
    public var code: String
    /// Set: it came with the policies of a router that this device follows,
    /// and changes on the router only.
    public var from: Origin?
    /// Kept on this device (Sync/OnlyHere.swift).
    public var onlyHere: Bool?

    enum CodingKeys: String, CodingKey {
        case name, code, from
        case onlyHere = "only_here"
    }

    public init(name: String, code: String, from: Origin? = nil) {
        self.name = name
        self.code = code
        self.from = from
    }

    /// The most that the core takes, in bytes: of one, and of all together.
    public static let most = 256 << 10
    static let mostTogether = 1 << 20, mostOfThem = 64

    /// By its bytes, as the permission for it goes by them: a string is also
    /// the same as one that writes its é another way.
    public static func == (a: ExtensionCode, b: ExtensionCode) -> Bool {
        a.name.utf8.elementsEqual(b.name.utf8) && a.code.utf8.elementsEqual(b.code.utf8) && a.from == b.from && a.onlyHere == b.onlyHere
    }
}

extension String {
    /// What names of extensions are compared by (snake-hiss match
    /// ExtensionKey): each letter on its own, so İ is i without a dot more.
    var extensionKey: String {
        var out = ""
        for u in unicodeScalars { out += u == "\u{130}" ? "i" : u.properties.lowercaseMapping }
        return out
    }
}

/// How an extension does, in the helper's status.
public struct ExtensionStatus: Codable, Equatable, Sendable {
    public var name: String
    public var allowed: Bool
    /// It failed several times in a row and rests until then.
    public var paused: Date?
}

/// An extension as the helper of this device has it.
public struct ExtensionInfo: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    public var allowed: Bool
    public var paused: Date?
    /// It only watches: it changes nothing, and its log says what it would.
    /// Of changed code: it did before.
    public var watch: Bool?
    public var code: String
    /// The code that was allowed last, when that is another.
    public var before: String?
    /// Why its last answer is missing.
    public var problem: String?
    /// What it asks for beyond its answers.
    @NullAsEmpty public var wishes: [ExtensionWish] = []
    /// It could know more than the person was told: it reaches no site and
    /// changes no page until it is allowed again.
    public var closed: Bool?

    public var id: String { name.extensionKey }
    public var hasStorage: Bool { wishes.contains { ["storage", "shared"].contains($0.kind) } }
}

/// Something that the code asks for at its top, with a switch of its own.
public struct ExtensionWish: Codable, Equatable, Sendable {
    /// What the switch is called for the helper.
    public var door: String
    public var kind: String
    /// In the helper's words.
    public var text: String
    public var open: Bool?
    /// A storage meant for all devices of the person.
    public var icloud: Bool?

    /// A site that the network leaves out: that counts in any case.
    public var hasSwitch: Bool { kind != "except" }
}

/// Something that an extension can know. The app hands it back as it came.
public struct ExtensionMark: Codable, Equatable, Sendable {
    public var what: String
    public var from: String
}

/// What the person allows beside the code.
public struct ExtensionGrant: Codable, Equatable, Sendable {
    /// The doors that are open. All others are closed.
    public var open: [String] = []
    /// What the extension could know, as the person was told.
    public var told: [ExtensionMark] = []
    /// It runs, but changes nothing. An older helper lets it count all the
    /// same, so this is only offered where the helper knows "extensions_watch".
    public var watch = false

    public init() {}
}

/// What is stored under one name, for the person to look at.
public struct ExtensionStorage: Codable, Equatable, Identifiable, Sendable {
    public struct Value: Codable, Equatable, Sendable {
        public var name: String
        public var value: String
        public var cut: Bool?
    }

    public var area: String
    /// Of a shared one.
    public var name: String?
    /// It is on the person's other devices too.
    public var icloud: Bool?
    public var size: Int
    public var count: Int
    /// The first ones, long ones cut.
    @NullAsEmpty public var values: [Value] = []
    /// What may be in it of what extensions were told, in the helper's words.
    @NullAsEmpty public var holds: [String] = []

    public var id: String { area }

    var emptied: ExtensionStorage {
        var s = self
        (s.size, s.count, s.values, s.holds) = (0, 0, [], [])
        return s
    }

    var title: String {
        if icloud == true { return name.map { tr("Shared storage “\($0.escapingControls)” in iCloud") } ?? tr("Its own storage in iCloud") }
        return name.map { tr("Shared storage “\($0.escapingControls)”") } ?? tr("Its own storage")
    }

    var detail: String {
        guard count > 0 else { return tr("Nothing in it") }
        return (count == 1 ? tr("1 value") : tr("\(count) values")) + " · \((size + 1023) / 1024) KB"
    }
}

/// A line of code or of a message, with what changed. The core worded it so
/// that nothing in it is hidden.
public struct ShownLine: Codable, Equatable, Sendable {
    /// "+": new, "-": gone (nil: it stayed).
    public var kind: String?
    public var number: Int?
    public var text: String
    /// It has characters that cannot be seen: they are shown as \u{…}.
    public var odd: Bool?
    /// The colours of the text.
    @NullAsEmpty public var parts: [RulePart] = []

    /// Lines to draw: a very long one is several, as a text that is too high
    /// may not be drawn at all. Only the first has the number.
    static func pieces(_ lines: [ShownLine], of length: Int = 1000) -> [ShownLine] {
        lines.flatMap { line -> [ShownLine] in
            guard line.text.utf8.count > length else { return [line] }
            var out: [ShownLine] = [], rest = Substring(line.text), at = 0
            while !rest.isEmpty {
                var piece = line
                piece.text = String(rest.prefix(length))
                let units = piece.text.utf16.count
                piece.parts = CodeColours.parts(line.parts, from: at, length: units)
                at += units
                if !out.isEmpty { piece.number = nil }
                out.append(piece)
                rest = rest.dropFirst(length)
            }
            return out
        }
    }
}

/// The code for the person who may allow it.
public struct ShownCode: Codable, Equatable, Sendable {
    /// What to allow.
    public var code: String
    @NullAsEmpty public var lines: [ShownLine] = []
    @NullAsEmpty public var wishes: [ExtensionWish] = []
    /// What it could come to know with all of them on, for the grant, and in
    /// words. Only of one that could pass it on: to the sites of its network,
    /// or, with `pages`, to those whose pages it changes.
    @NullAsEmpty public var knows: [ExtensionMark] = []
    @NullAsEmpty public var say: [String] = []
    public var pages: Bool?
    /// As ExtensionInfo.watch.
    public var watch: Bool?

    public var hasSwitches: Bool { wishes.contains(where: \.hasSwitch) }

    /// The words above `say`.
    var warning: String {
        if !wishes.contains(where: { $0.kind == "network" }) {
            return tr("With all of it on, it could know this, and send it to the sites whose pages it changes:")
        }
        return pages == true ? tr("With all of it on, it could know this, and send it to the sites named above or to those whose pages it changes:")
            : tr("With all of it on, it could know this, and send it to the sites named above:")
    }

    public var changed: Bool { lines.contains { $0.kind != nil } }
    public var odd: Bool { lines.contains { $0.odd == true } }
}

public struct ExtensionLogLine: Codable, Equatable, Sendable {
    public var time: Date
    public var text: String
    /// It says why an answer is missing; nil: the script wrote it.
    public var problem: Bool?
    /// What one that only watches would have done, in the helper's words.
    public var would: Bool?
}

/// What came of code that was only looked at.
public struct ExtensionTrial: Codable, Equatable, Sendable {
    public struct Info: Codable, Equatable, Sendable {
        @NullAsEmpty public var functions: [String] = []

        /// Whether there is one that can be asked about something that was there.
        var canTry: Bool { functions.contains { ["connection", "request", "answer"].contains($0) } }
    }

    public struct Verdict: Codable, Equatable, Sendable {
        public var yes: Bool?
        public var block: Bool?
        public var word: String?
    }

    public struct Change: Codable, Equatable, Sendable {
        public var block: Bool?
        public var reply: Bool?
    }

    public struct Problem: Codable, Equatable, Sendable {
        public var kind: String
        public var message: String
        public var line: Int?
        public var column: Int?

        /// The message, with the line when it is known.
        public var text: String {
            let what = said(message.escapingControls)
            return line.map { tr("Line \($0): \(what)") } ?? what
        }
    }

    public init() {}

    public var info: Info?
    public var verdict: Verdict?
    public var change: Change?
    @NullAsEmpty public var lines: [ShownLine] = []
    /// Why there is no body, or not all of it: "missing", "cut", "other" or "long".
    public var bodyState: String?
    public var edited: Bool?
    @NullAsEmpty public var log: [String] = []
    public var error: Problem?

    enum CodingKeys: String, CodingKey {
        case info, verdict, change, lines, edited, log, error
        case bodyState = "body_state"
    }

    /// What it answered, in a sentence (nil: see `error`).
    public var outcome: String? {
        if let v = verdict {
            if v.block == true { return tr("It says “block”: the connection is stopped.") }
            if v.yes == true { return tr("It says yes: a rule with this extension takes the connection.") }
            if let w = v.word, !w.isEmpty { return tr("It says “\(w.escapingControls)”: a rule that asks for this word takes the connection.") }
            return tr("It says no: a rule with this extension does not take the connection.")
        }
        guard let c = change else { return nil }
        if c.block == true { return tr("It stops this message.") }
        if c.reply == true { return tr("It answers in the site’s place. The site gets nothing.") }
        return lines.contains { $0.kind != nil } ? tr("It changes this message:") : tr("It changes nothing.")
    }

    /// What to know about the body that it was tried with.
    public var bodyNote: String? {
        switch bodyState {
        case "cut": tr("Only the start of the body was kept, so it was tried with that.")
        case "missing": tr("The body is not text, or was not kept, so it was tried without one.")
        case "other": tr("The body is not text. An extension does not get it.")
        case "long": tr("The body is too long. An extension does not get it.")
        default: nil
        }
    }
}

/// What code is tried with.
public enum ExtensionSample: Equatable, Sendable {
    case connection(FlowRecord)
    /// A request that is kept: what the app sent, or the site's answer.
    case message(UInt64, answer: Bool)
}

private struct Permission: Encodable {
    var code: String
    var open: [String]
    var told: [ExtensionMark]
    var watch: Bool
}

private struct TrialQuestion: Encodable {
    struct Record: Encodable {
        var time: Date
        var name: String?
        var reverseName: String?
        var dst: String
        var network: String
        var app: AppInfo
        var lookup: Bool?

        enum CodingKeys: String, CodingKey {
            case time, name, dst, network, app, lookup
            case reverseName = "reverse_name"
        }
    }

    var code: String
    var record: Record?
    var function: String?
    var live: UInt64?
}

extension HelperAPI {
    static var noExtensions: String { tr("The Snake that runs the policies is older and has no extensions. Update it first.") }

    private func ask<T: Decodable>(_ method: String, _ path: String, _ body: Data? = nil) async throws -> T {
        do {
            let said = try await extensionCall(method, "/v1/extensions" + path, body: body)
            do { return try GoTime.decoder().decode(T.self, from: said) } catch { throw HelperError.badReply("\(error)") }
        } catch HelperError.refused(let why) where HelperError.isOlder(why) {
            throw HelperError.refused(Self.noExtensions)
        }
    }

    private func place(_ name: String) -> String { "/" + pathSegment(name) }

    public func extensions() async throws -> [ExtensionInfo] { try await ask("GET", "") }
    public func shownCode(_ name: String) async throws -> ShownCode { try await ask("GET", place(name) + "/lines") }
    /// Lets it run with this code on this device; the helper refuses when the
    /// code is another by now.
    public func allowExtension(_ name: String, code: String, _ grant: ExtensionGrant = .init()) async throws -> [ExtensionInfo] {
        let now: [ExtensionInfo] = try await ask("POST", place(name) + "/allow", JSONEncoder().encode(Permission(code: code, open: grant.open, told: grant.told, watch: grant.watch)))
        NotificationCenter.default.post(name: .extensionStorages, object: nil)
        return now
    }
    public func extensionStorage(_ name: String) async throws -> [ExtensionStorage] { try await ask("GET", place(name) + "/storage") }
    /// Deletes all that is in one of them.
    public func emptyExtensionStorage(_ name: String, area: String) async throws -> [ExtensionStorage] {
        let now: [ExtensionStorage] = try await ask("DELETE", place(name) + "/storage?area=" + pathSegment(area))
        if area.hasPrefix("icloud/") { StorageSync.owed = UUID().uuidString }
        NotificationCenter.default.post(name: .extensionStorages, object: nil)
        return now
    }
    /// Puts the storages in iCloud ("": none yet) together with those here.
    /// Returns what iCloud should have; nil: just that.
    func meetInCloud(_ doc: String) async throws -> String? {
        let met: MetInCloud = try await ask("POST", "/cloud", JSONEncoder().encode(["doc": doc]))
        return met.doc
    }
    public func stopExtension(_ name: String) async throws -> [ExtensionInfo] { try await ask("DELETE", place(name) + "/allow") }
    public func extensionLog(_ name: String) async throws -> [ExtensionLogLine] { try await ask("GET", place(name) + "/log") }
    public func clearExtensionLog(_ name: String) async throws -> [ExtensionInfo] { try await ask("DELETE", place(name) + "/log") }
    /// Runs the code once, without asking its functions anything.
    public func checkExtension(_ code: String) async throws -> ExtensionTrial { try await ask("POST", "/check", JSONEncoder().encode(["code": code])) }

    /// Asks code about something that was there. It has no effect.
    public func tryExtension(_ code: String, with sample: ExtensionSample) async throws -> ExtensionTrial {
        var q = TrialQuestion(code: code)
        switch sample {
        case .connection(let r):
            q.record = .init(time: r.time, name: r.name, reverseName: r.reverseName, dst: r.dst, network: r.network, app: r.app, lookup: r.lookup)
        case .message(let id, let answer):
            (q.live, q.function) = (id, answer ? "answer" : "request")
        }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return try await ask("POST", "/try", e.encode(q))
    }

    public func extensionCall(_ method: String, _ path: String, body: Data?) async throws -> Data {
        throw HelperError.refused(Self.noExtensions)
    }
}

/// An extension being edited.
public struct ExtensionDraft: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public var it: ExtensionCode
    /// Its name before the edit (nil: a new one).
    public var old: String?

    public init(_ it: ExtensionCode, old: String? = nil) {
        self.it = it
        self.old = old
    }

    /// What a new one begins with.
    public static let start = """
        // Rule: extension:NAME
        function connection(c) {
          // c.names, c.address, c.port, c.app, c.network, c.hour, c.weekday
          return c.names.some(n => n.endsWith("example.com"));
        }

        """
    /// The same for a rule of a MITM tab.
    public static let startMessages = """
        // MITM rule: extension:example.com;run:NAME
        function request(r) {
          // r.url, r.method, r.headers, r.body
          delete r.headers["x-tracking"];
        }

        function answer(a) {
          // a.url, a.status, a.headers, a.body (null: not text, or too long)
          if (a.body !== null) a.body = a.body.replace("old", "new");
        }

        """

    /// The same for the messages of a WebSocket.
    public static let startSocket = """
        // MITM rule: extension[part=message]:example.com;run:NAME
        function websocket(m) {
          // m.url, m.sent (true: by the app), m.text (null: not text, or too long)
          if (m.text !== null && !m.sent) m.text = m.text.replace("old", "new");
        }

        """
    /// One that no rule asks.
    public static let startTimer = """
        // Runs by itself: no rule is needed.
        // @timer tidy every 10m
        function timer(t) {
          // t.name, t.hour, t.minute, t.weekday
          log(t.name + " at " + t.hour + ":" + t.minute);
        }

        """

    /// Names of its own for the rules in Hiss.
    public static let startNames = """
        // In the rules of a policy, below the line @rules 2.1:
        //   use is_late, seen from extension "NAME"
        //   var busy = false
        //   on seen -> set($busy, true, for: 1h)
        //   extension("NAME") -> drop
        //   games.example and (is_late(22) or $busy) -> drop
        // @function is_late(hour: number): boolean
        // @trigger seen
        function is_late(c, hour) {
          return c.hour >= hour;
        }

        // The line extension("NAME") asks this, and so seen can start.
        function connection(c) {
          if (c.names.includes("lessons.example")) start("seen");
          return false;
        }

        """

    /// What a new one can begin with, as far as the helper knows it.
    public static func starts(_ knows: (String) -> Bool) -> [(title: String, code: String)] {
        [(tr("Choosing Connections"), start), (tr("Changing Requests and Answers"), startMessages)]
            + (knows("extensions_websocket") ? [(tr("Changing the Messages of a WebSocket"), startSocket)] : [])
            + (knows("extensions_timer") ? [(tr("Running Every Few Minutes"), startTimer)] : [])
            + (knows("hiss_extensions") ? [(tr("Functions and Triggers for Rules"), startNames)] : [])
    }

    /// A name for the file at a path.
    public static func name(ofFile name: String) -> String {
        let stem = name.split(separator: ".").first.map(String.init) ?? ""
        var name = String(stem.map { ClientConfig.fitsExtensionName($0) ? $0 : "-" }.drop { "._-".contains($0) })
            .precomposedStringWithCanonicalMapping
        while name.utf8.count > 64 { name.removeLast() }
        return name
    }
}

/// Where a line of a text is, without its end. Lines end as an editor and
/// the core count them: at a line feed. nil: there is no such line, or
/// nothing in it.
func lineRange(_ line: Int, of text: NSString) -> NSRange? {
    var start = 0
    for _ in 1..<max(1, line) {
        let end = text.range(of: "\n", range: NSRange(location: start, length: text.length - start))
        guard end.location != NSNotFound else { return nil }
        start = end.location + 1
    }
    let end = text.range(of: "\n", range: NSRange(location: start, length: text.length - start))
    let length = (end.location == NSNotFound ? text.length : end.location) - start
    return length > 0 ? NSRange(location: start, length: length) : nil
}

extension ClientConfig {
    /// As snake-hiss match CheckExtensionName.
    static func fitsExtensionName(_ c: Character) -> Bool { c.isLetter || c.isNumber || "._-".contains(c) }

    /// The policies whose rules name an extension.
    public func policies(usingExtension name: String) -> [Policy] {
        let asks = Self.asks(extension: name)
        return policies.filter { asks($0.domains, $0.mitm) }
    }

    /// A rule of a policy that names an extension; its first group is what
    /// is in front of the name.
    private static func rule(asking name: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: #"((?<![\w.-])extension(?:\s*\[[^\]]*\])?\s*:\s*)"# + NSRegularExpression.escapedPattern(for: name) + #"(?![\w.-])"#,
                                 options: .caseInsensitive)
    }

    /// The rules with another name for an extension.
    static func rules(_ rules: [String], asking old: String, now new: String) -> [String] {
        if Hiss.isHiss(rules) {
            // Only where the name stands in the question itself: in a const it can
            // be anything.
            guard let asked = try? NSRegularExpression(pattern: #"(?<![\w.-])((?:(?:extension|run)\s*\(|from\s+extension)\s*["'])"# + NSRegularExpression.escapedPattern(for: old) + #"(?=["'])"#, options: .caseInsensitive) else { return rules }
            return rules.map { asked.stringByReplacingMatches(in: $0, range: NSRange($0.startIndex..., in: $0), withTemplate: "$1" + NSRegularExpression.escapedTemplate(for: new)) }
        }
        guard let rule = rule(asking: old) else { return rules }
        let with = "$1" + NSRegularExpression.escapedTemplate(for: new)
        return rules.map { rule.stringByReplacingMatches(in: $0, range: NSRange($0.startIndex..., in: $0), withTemplate: with) }
    }

    /// Whether the rules of a policy (its sites and its interception lines)
    /// name an extension.
    static func asks(extension name: String) -> (_ sites: [String], _ mitm: [String]) -> Bool {
        let n = NSRegularExpression.escapedPattern(for: name)
        guard let rule = rule(asking: name),
              let run = try? NSRegularExpression(pattern: #";\s*run:\s*["']?"# + n + #"(?![\w.-])"#, options: .caseInsensitive) else { return { _, _ in false } }
        func has(_ r: NSRegularExpression, _ lines: [String]) -> Bool {
            lines.contains { r.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
        }
        return { (Hiss.isHiss($0) ? Hiss.asks($0, extension: name) : has(rule, $0)) || (Hiss.isHiss($1) ? Hiss.asks($1, extension: name) : has(run, $1)) }
    }

    /// Saves an extension in place of the one it was. Returns why it cannot be.
    public mutating func saveExtension(_ draft: ExtensionDraft) -> String? {
        var it = draft.it
        // As it is typed in a rule: a file can have its é in two parts.
        it.name = it.name.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping
        guard !it.name.isEmpty else { return tr("Give the extension a name.") }
        guard it.name.allSatisfy(Self.fitsExtensionName), let first = it.name.first, !"._-".contains(first) else {
            return tr("The name can have only letters, digits, dots, - and _, and begins with a letter or digit.")
        }
        guard it.name.utf8.count <= 64 else { return tr("The name is too long.") }
        guard it.code.utf8.count <= ExtensionCode.most else { return tr("The code is too long: 256 KB are the most.") }
        let i = draft.old.flatMap { old in extensions.firstIndex { $0.name.extensionKey == old.extensionKey } }
        if let other = extensions.firstIndex(where: { $0.name.extensionKey == it.name.extensionKey }), other != i {
            return tr("There is another extension with this name.")
        }
        if let old = draft.old, i != nil, old.extensionKey != it.name.extensionKey, let p = policies(usingExtension: old).first {
            return tr("The policy “\(p.name)” uses this extension by its name, so the name has to stay.")
        }
        if let i { extensions[i] = it } else { extensions.append(it) }
        return nil
    }

    /// Only what is saved of one extension, to see whether that changed.
    public func only(extension name: String) -> ClientConfig {
        var part = ClientConfig()
        part.extensions = extensions.filter { $0.name.extensionKey == name.extensionKey }
        return part
    }
}

/// What the Extensions page shows beside the settings; read while it is open.
@MainActor @Observable
public final class ExtensionsState {
    public private(set) var list: [ExtensionInfo] = []
    /// Why it cannot be read.
    public private(set) var problem: String?
    /// Changes that wait for the helper: its answers from before them are old.
    @ObservationIgnored private var waiting = 0
    @ObservationIgnored private var turn = 0

    public init() {}

    public func read(_ helper: any HelperAPI) async {
        let mine = turn
        do {
            let now = try await helper.extensions()
            guard waiting == 0, mine == turn else { return }
            if list != now { list = now }
            problem = nil
        } catch {
            guard !Task.isCancelled, waiting == 0, mine == turn else { return }
            problem = error.localizedDescription
        }
    }

    public func info(_ name: String) -> ExtensionInfo? { list.first { $0.id == name.extensionKey } }

    /// Lets it run, or not any more (code nil). Shown at once; returns why it
    /// was refused, and it is then as before.
    public func allow(_ name: String, code: String?, grant: ExtensionGrant = .init(), _ helper: any HelperAPI) async -> String? {
        let was = list
        turn += 1
        waiting += 1
        if let i = list.firstIndex(where: { $0.id == name.extensionKey }) {
            (list[i].allowed, list[i].before) = (code != nil, code == nil ? list[i].before : nil)
            list[i].closed = nil
            list[i].watch = code != nil && grant.watch
            if code != nil {
                for w in list[i].wishes.indices { list[i].wishes[w].open = grant.open.contains(list[i].wishes[w].door) }
            }
        }
        defer { waiting -= 1 }
        do {
            let now = if let code { try await helper.allowExtension(name, code: code, grant) } else { try await helper.stopExtension(name) }
            turn += 1
            if waiting == 1 { list = now }
            return nil
        } catch {
            turn += 1
            if waiting == 1 { list = was }
            return error.localizedDescription
        }
    }
}

/// The answer of `meetInCloud`; without a document iCloud has all already.
private struct MetInCloud: Decodable { var doc: String? }
