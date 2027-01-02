import Foundation

/// The helper's answer for the rule editors (POST /v1/rules/check, the
/// core's package rules): the parts of every line to colour, what is
/// wrong with a line (the same checks as saving), and what can go at
/// the cursor. Offsets are UTF-16 units, as NSString counts them.
public struct RuleCheck: Codable, Equatable, Sendable {
    public var lines: [RuleLine]
    public var errors: Int
    public var warnings: Int
    public var completion: RuleCompletion?
    /// How many rules have Snake open HTTPS sites; nil: none, or not in version 2.1.
    public var mitm: Int?

    public init(lines: [RuleLine] = [], errors: Int = 0, warnings: Int = 0, completion: RuleCompletion? = nil, mitm: Int? = nil) {
        self.mitm = mitm
        self.lines = lines
        self.errors = errors
        self.warnings = warnings
        self.completion = completion
    }

    /// For the line above an editor. Of another version than 2.1 the MITM tab says it.
    public func opens(_ text: String) -> String? {
        guard let n = mitm, n > 0, Hiss.isNewer(text: text) else { return nil }
        return n == 1 ? tr("Opens HTTPS: 1 rule") : tr("Opens HTTPS: \(n) rules")
    }

    /// Which lines belong in the text.
    public enum Mode: String, Sendable {
        case any = "", apps, sites
        /// The sites of HTTPS interception.
        case intercept
    }
}

public struct RulePart: Codable, Equatable, Sendable {
    public var start: Int
    public var len: Int
    /// comment, keyword, negate, operator, wildcard, regex, number, path, name, domain;
    /// in version 2 also action, trigger, fact, function, type, argument, variable,
    /// text, escape, mistake
    public var kind: String

    public init(start: Int, len: Int, kind: String) {
        self.start = start
        self.len = len
        self.kind = kind
    }
}

public struct RuleLine: Codable, Equatable, Sendable {
    /// From 1.
    public var line: Int
    public var kind: String
    @NullAsEmpty public var parts: [RulePart] = []
    /// The line would be refused when the policy is saved.
    public var error: String?
    /// The line works, but likely not as meant.
    public var warning: String?
    /// The stretch of the line the error or warning is about.
    public var mark: RulePart?

    public init(line: Int, kind: String, parts: [RulePart] = [], error: String? = nil, warning: String? = nil, mark: RulePart? = nil) {
        self.line = line
        self.kind = kind
        self.parts = parts
        self.error = error
        self.warning = warning
        self.mark = mark
    }

    /// The problem to show: the error, else the warning.
    public var problem: String? { error ?? warning }
}

public struct RuleItem: Codable, Equatable, Sendable {
    public var text: String
    public var detail: String?
    /// keyword, value, recent, path, name
    public var kind: String

    public init(text: String, detail: String? = nil, kind: String) {
        self.text = text
        self.detail = detail
        self.kind = kind
    }
}

/// Items replace the text from start to end (offsets into the whole text).
public struct RuleCompletion: Codable, Equatable, Sendable {
    public var start: Int
    public var end: Int
    @NullAsEmpty public var items: [RuleItem] = []

    public init(start: Int, end: Int, items: [RuleItem]) {
        self.start = start
        self.end = end
        self.items = items
    }
}

extension RuleCheck {
    /// A plain check made here, for a helper that has no rule check (the
    /// demo, an older helper): comments and rule words coloured, the
    /// problems PolicyRules finds, the rule words as suggestions.
    public static func local(_ text: String, mode: Mode, cursor: Int?) -> RuleCheck {
        var out = RuleCheck()
        let lines = PolicyRules.parse(text, mode: mode)
        for l in lines {
            let ns = l.text as NSString
            let lead = ns.length - (l.text.drop { $0 == " " || $0 == "\t" } as Substring).utf16.count
            var line = RuleLine(line: l.number, kind: "\(l.kind)")
            var parts: [RulePart] = []
            let t = ns.substring(from: lead)
            let lower = t.lowercased()
            switch l.kind {
            case .comment:
                parts.append(RulePart(start: lead, len: ns.length - lead, kind: "comment"))
            case .app, .leftOut:
                var at = lead
                if l.kind == .leftOut {
                    parts.append(RulePart(start: at, len: 1, kind: "negate"))
                    at += 1
                }
                // app: or app[options]:
                let word = String(ns.substring(from: at + 3))
                if let end = PolicyRules.optionsEnd(word) {
                    let n = word[..<end].utf16.count
                    parts.append(RulePart(start: at, len: 3, kind: "keyword"))
                    parts.append(RulePart(start: at + 3, len: n, kind: "name"))
                    at += 3 + n
                } else {
                    parts.append(RulePart(start: at, len: 4, kind: "keyword"))
                    at += 4
                }
                let rest = ns.substring(from: at).lowercased()
                var skip = 0
                if let end = AppRules.childrenEnd(rest) {
                    skip = rest[..<end].utf16.count
                    parts.append(RulePart(start: at, len: skip, kind: "keyword"))
                }
                for k in ["folder:", "exact:", "where:", "name:", "id:", "pid:"] where rest.dropFirst(skip).hasPrefix(k) {
                    parts.append(RulePart(start: at + skip, len: k.utf16.count, kind: "keyword"))
                    skip += k.utf16.count
                }
                let value = ns.length - at - skip
                if value > 0 {
                    let v = ns.substring(from: at + skip)
                    parts.append(RulePart(start: at + skip, len: value, kind: v.hasPrefix("/") ? "path" : "name"))
                }
            case .asn, .address:
                let k = lower.hasPrefix("asn:") ? 4 : lower.hasPrefix("cidr:") ? 5 : lower.hasPrefix("ip:") ? 3 : 0
                if k > 0 { parts.append(RulePart(start: lead, len: k, kind: "keyword")) }
                parts.append(RulePart(start: lead + k, len: ns.length - lead - k, kind: "number"))
            case .site:
                parts.append(RulePart(start: lead, len: ns.length - lead, kind: "domain"))
            case .hiss:
                line.kind = t.isEmpty ? "blank" : t.hasPrefix("#") ? "comment" : "rule"
                if t.hasPrefix("#") { parts.append(RulePart(start: lead, len: ns.length - lead, kind: "comment")) }
            case .blank:
                break
            }
            line.parts = parts
            if mode == .apps, l.kind != .app, l.kind != .leftOut, l.kind != .blank, l.kind != .comment {
                line.error = tr("start an app line with app: (or !app: to leave the app out); sites go in the Sites box")
            } else {
                // What stands behind a ; is a text there, with spaces.
                line.error = l.problem ?? (mode == .intercept && l.value.contains(";") ? nil : localProblem(l))
            }
            if line.error != nil {
                line.mark = RulePart(start: lead, len: ns.length - lead, kind: "")
                out.errors += 1
            }
            out.lines.append(line)
        }
        // Of version 2 only the helper knows what can follow.
        if let cursor, lines.first?.kind != .hiss {
            let ns = text as NSString
            let c = min(max(cursor, 0), ns.length)
            let lineStart = ns.lineRange(for: NSRange(location: c, length: 0)).location
            // Only leading spaces are left out: the range ends at the cursor.
            // Lengths come from the text as typed: lowercasing can change
            // them (İ becomes two units).
            let raw = String(ns.substring(with: NSRange(location: lineStart, length: c - lineStart))
                .drop { $0 == " " || $0 == "\t" })
            let typed = raw.lowercased()
            if mode != .apps, let open = raw.lastIndex(of: "["), !raw[open...].contains("]"),
               let known = (mode == .intercept ? interceptOptions : options)[raw[..<open].lowercased()] {
                // The options of drop[...]: and route[...]:, a few of the core's.
                let part = raw[raw.index(after: open)...].split(separator: ";", omittingEmptySubsequences: false).last ?? ""
                let word = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let rest = word.count == 2 ? word[1] : part
                let from = word.count == 2 ? known.first { $0.name.lowercased() == word[0].lowercased() }?.values ?? []
                    : known.map { $0.name + "=" }
                let items = from.filter { $0.lowercased().hasPrefix(rest.lowercased()) && $0.lowercased() != rest.lowercased() }
                    .map { RuleItem(text: $0, kind: word.count == 2 ? "value" : "keyword") }
                out.completion = RuleCompletion(start: c - rest.utf16.count, end: c, items: items)
            } else if mode != .intercept, let r = raw.range(of: "app:", options: .caseInsensitive), !raw[r.upperBound...].contains(":") {
                let rawRest = raw[r.upperBound...]
                let rest = rawRest.lowercased()
                let items = ["folder:", "exact:", "where:", "name:", "id:", "pid:", "children:", "children[depth="]
                    .filter { $0.hasPrefix(rest) && $0 != rest }.map { RuleItem(text: $0, kind: "keyword") }
                out.completion = RuleCompletion(start: c - rawRest.utf16.count, end: c, items: items)
            } else if !typed.contains(":") {
                var words = ["app:", "!app:"]
                if mode == .intercept { words = ["drop:", "record:", "replace:", "remove:", "append:", "header:", "slow:", "fake:", "rewrite:", "extension:"] } else if mode != .apps { words += ["asn:", "cidr:", "drop:", "drop[", "route:", "route[", "extension:"] }
                let items = words.filter { $0.hasPrefix(typed) && $0 != typed }.map { RuleItem(text: $0, kind: "keyword") }
                out.completion = RuleCompletion(start: c - raw.utf16.count, end: c, items: items)
            }
        }
        return out
    }

    private static let ttl = (name: "ttl", values: ["10m", "1h", "24h", "-1"])
    private static let options: [String: [(name: String, values: [String])]] = [
        "drop": [("type", ["reject", "pretend"]), ("blockDNS", ["true", "false"]), ttl],
        "route": [ttl],
    ]

    private static let looking = [(name: "in", values: ["upload", "download"]), (name: "part", values: ["url", "headers", "body"]), (name: "regex", values: ["true"])]
    private static let which = [(name: "method", values: ["GET", "POST"]), (name: "status", values: ["4xx", "5xx", "404"])]
    private static let interceptOptions = [
        "drop": looking + which, "record": looking + which, "replace": looking + which, "remove": looking + which,
        "append": [looking[0]] + which,
        "header": [looking[0]] + which,
        "slow": [(name: "delay", values: ["2s"]), (name: "speed", values: ["50KB", "1Mbit"])] + which,
        "rewrite": [which[0]],
    ]

    /// A few of the core's checks, for lines PolicyRules lets through.
    static func localProblem(_ l: PolicyRules.Line) -> String? {
        let v = l.value.lowercased()
        switch l.kind {
        case .app, .leftOut:
            if v.hasPrefix("pid:"), (Int(v.dropFirst(4).trimmingCharacters(in: .whitespaces)) ?? 0) <= 0 {
                return tr("a process id is a number above 0")
            }
            for k in ["folder:", "exact:"] where v.hasPrefix(k) {
                if !v.dropFirst(k.count).trimmingCharacters(in: .whitespaces).hasPrefix("/") {
                    return tr("write a full path, such as \(k)/Users/me/Tools")
                }
            }
        case .site:
            if l.value.contains(" "), !l.value.contains(" #") { return tr("invalid domain \"\(l.value)\"") }
        default:
            break
        }
        return nil
    }
}

extension RuleCompletion {
    /// Where a rule can go on in the next line, Return stays a new line
    /// until a word is started: after ( , ; but not among options in [ ].
    /// `cursor` counts UTF-16 units.
    public static func newLineFits(_ text: String, at cursor: Int) -> Bool {
        let before = (text as NSString).substring(to: min(max(cursor, 0), text.utf16.count))
        let line = before.components(separatedBy: "\n").last ?? ""
        if let open = line.lastIndex(of: "["), !line[open...].contains("]") { return false }
        guard let last = line.last else { return true }
        return "(,; \t".contains(last)
    }

    /// The suggestions that go on from the word as it is typed by now.
    public static func goingOn(_ items: [RuleItem], from word: String) -> [RuleItem] {
        let typed = word.lowercased()
        return items.filter { $0.text.lowercased().hasPrefix(typed) && $0.text.lowercased() != typed }
    }
}
