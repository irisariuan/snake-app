import Foundation

/// A policy's apps, apps to leave out, sites, addresses and network
/// numbers as one list of rules, one per line, in the router's rule
/// format extended with app lines:
///
///     app:/Applications/Safari.app     an app this policy covers
///     !app:name:softwareupdated        an app it leaves out
///     example.com                      a site (the router's domain rules)
///     asn:13335                        a network number
///     cidr:203.0.113.0/24              an address range (a bare address or range works too)
///     # a comment
///
/// An app line may give the app a name (tag) that site lines use, so the
/// policy takes only those sites of it; a site line may also name its
/// app itself, in brackets:
///
///     app[tag=safari;route=false]:/Applications/Safari.app
///     app[tag=safari]:youtube.com
///     app:(name:curl):example.com
///
/// Rules in version 2 (Hiss.swift) stay just as they are written: the app does
/// not read them, and their apps are not among them.
public enum PolicyRules {
    public enum Kind: Equatable, Sendable {
        case app, leftOut, site, asn, address, comment, blank
        /// A line of a text in version 2, whatever it says; its value is all of it.
        case hiss
    }

    public struct Line: Equatable, Sendable {
        public var number: Int
        public var text: String
        public var kind: Kind
        /// What is wrong with the line, or nil.
        public var problem: String?
        /// The rule without its prefix (app rule, ASN, address).
        public var value: String
    }

    public static let appPrefix = "app:"
    public static let leftOutPrefix = "!app:"

    /// An app rule as an app line. Its options, if it has any, stand
    /// right after the word app.
    static func appLine(_ rule: String) -> String {
        optionsEnd(rule) == nil ? appPrefix + rule : "app" + rule
    }

    /// The app rules of a policy: the Apps box.
    public static func appsText(of p: Policy) -> String {
        (p.apps.map(appLine) + p.excludeApps.map { leftOutPrefix + $0 }).joined(separator: "\n")
    }

    /// Its other rules: the Sites box.
    public static func sitesText(of p: Policy) -> String {
        var q = p
        q.apps = []
        q.excludeApps = []
        return text(of: q, together: false)
    }

    /// The text of a policy's rules, apps and sites together. In version 2 apps
    /// have no place among them (appsText).
    public static func text(of p: Policy) -> String { text(of: p, together: true) }

    /// All that a policy names.
    public static func lines(of p: Policy) -> [Line] {
        Hiss.isHiss(p.domains) ? parse(appsText(of: p), mode: .apps) + parse(sitesText(of: p), mode: .sites) : parse(text(of: p))
    }

    /// For the list of policies: in version 2 the MITM rules count too, as in the editor.
    public static func counted(_ p: Policy) -> [Line] {
        lines(of: p) + (Hiss.mitmRules(p) > 0 ? parse(p.mitm.joined(separator: "\n"), mode: .sites) : [])
    }

    private static func text(of p: Policy, together: Bool) -> String {
        if Hiss.isHiss(p.domains) { return p.domains.joined(separator: "\n") }
        var blocks: [[String]] = []
        let apps = p.apps.map { appLine(together ? plainAppRule($0) : $0) } + p.excludeApps.map { leftOutPrefix + $0 }
        if !apps.isEmpty { blocks.append(apps) }
        if !p.domains.isEmpty { blocks.append(together ? p.domains.map(plainAppSite) : p.domains) }
        if !p.asns.isEmpty { blocks.append(p.asns.map { "asn:\($0)" }) }
        if !p.cidrs.isEmpty { blocks.append(p.cidrs.map { "cidr:\($0)" }) }
        return blocks.map { $0.joined(separator: "\n") }.joined(separator: "\n\n")
    }

    /// Where the options an app rule starts with ([tag=safari]:) end, or
    /// nil when it has none (as config.OptionsEnd in the core).
    static func optionsEnd(_ rule: String) -> String.Index? {
        guard rule.hasPrefix("["), let close = rule.firstIndex(of: "]") else { return nil }
        let after = rule.index(after: close)
        guard after < rule.endIndex, rule[after] == ":" else { return nil }
        return rule.index(after: after)
    }

    private static let appWords = ["folder:", "exact:", "where:", "name:", "id:", "pid:", "path:", "device:"]

    private static func isPath(_ s: some StringProtocol) -> Bool {
        if s.hasPrefix("/") || s.hasPrefix("\\\\") { return true }
        let c = Array(s.prefix(3))
        return c.count == 3 && c[1] == ":" && (c[2] == "\\" || c[2] == "/")
    }

    /// Whether a rule after options says by itself that it is an app's.
    private static func saysApp(_ rule: String) -> Bool {
        let r = rule.trimmingCharacters(in: .whitespaces).lowercased()
        return isPath(r) || AppRules.childrenEnd(r) != nil || appWords.contains { r.hasPrefix($0) }
    }

    /// In one text for apps and sites, app[tag=x]:NAME reads as a site:
    /// a bare name gets name: in front there.
    private static func plainAppRule(_ rule: String) -> String {
        // So does app:(NAME):MORE.
        if rule.hasPrefix("(") { return "name:" + rule }
        guard let end = optionsEnd(rule), !saysApp(String(rule[end...])) else { return rule }
        return rule[..<end] + "name:" + rule[end...].trimmingCharacters(in: .whitespaces)
    }

    /// And app[tag=x]:/regex/ reads as an app's path: written re:regex.
    private static func plainAppSite(_ line: String) -> String {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.lowercased().hasPrefix("app[") else { return line }
        let rule = String(t.dropFirst(3))
        guard let end = optionsEnd(rule) else { return line }
        let site = rule[end...].trimmingCharacters(in: .whitespaces)
        guard site.count > 2, site.hasPrefix("/"), site.hasSuffix("/") else { return line }
        return "app" + rule[..<end] + "re:" + site.dropFirst().dropLast()
    }

    /// Whether a line is a site rule for one app: app[...]: or app:(...):
    /// in the Sites box. In one text for both (.any), app[...]: is the
    /// app's own line when it says route=, or a path or a word such as
    /// name: follows (as config.AppText in the core).
    static func isAppSite(_ line: String, mode: RuleCheck.Mode) -> Bool {
        guard mode != .apps else { return false }
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("!") {
            guard mode == .sites else { return false }
            t.removeFirst()
        }
        let lower = t.lowercased()
        if lower.hasPrefix("app[") {
            if mode == .sites { return true }
            let rule = String(t.dropFirst(3))
            guard let end = optionsEnd(rule) else { return true }
            let options = rule[..<end].dropFirst().dropLast(2).split(whereSeparator: { $0 == ";" || $0 == "," })
            if options.contains(where: { $0.split(separator: "=").first?.trimmingCharacters(in: .whitespaces).lowercased() == "route" }) {
                return false
            }
            return !saysApp(String(rule[end...]))
        }
        guard lower.hasPrefix(appPrefix) else { return false }
        let rest = t.dropFirst(appPrefix.count).drop { $0 == " " || $0 == "\t" }
        guard rest.hasPrefix("(") else { return false }
        if mode == .sites { return true }
        var depth = 0
        for i in rest.indices {
            if rest[i] == "(" { depth += 1 }
            if rest[i] == ")" {
                depth -= 1
                if depth == 0 {
                    let after = rest.index(after: i)
                    return after < rest.endIndex && rest[after] == ":"
                }
            }
        }
        return false
    }

    /// Reads the text line by line. mode says which box it is.
    public static func parse(_ text: String, mode: RuleCheck.Mode = .any) -> [Line] {
        if mode == .any || mode == .sites, Hiss.isHiss(text: text) {
            return text.components(separatedBy: "\n").enumerated().map { Line(number: $0 + 1, text: $1, kind: .hiss, problem: nil, value: $1) }
        }
        return text.components(separatedBy: "\n").enumerated().map { i, raw in
            let t = raw.trimmingCharacters(in: .whitespaces)
            var line = Line(number: i + 1, text: raw, kind: .site, problem: nil, value: t)
            let lower = t.lowercased()
            if t.isEmpty {
                line.kind = .blank
            } else if t.hasPrefix("#") {
                line.kind = .comment
            } else if mode == .intercept || isAppSite(t, mode: mode) {
                line.kind = .site
            } else if lower.hasPrefix("!app[") {
                line.kind = .leftOut
                line.value = String(t.dropFirst(4))
            } else if lower.hasPrefix("app[") {
                line.kind = .app
                line.value = String(t.dropFirst(3))
            } else if lower.hasPrefix(leftOutPrefix) {
                line.kind = .leftOut
                line.value = String(t.dropFirst(leftOutPrefix.count)).trimmingCharacters(in: .whitespaces)
                if line.value.isEmpty { line.problem = tr("an app rule after !app:") }
            } else if lower.hasPrefix(appPrefix) {
                line.kind = .app
                line.value = String(t.dropFirst(appPrefix.count)).trimmingCharacters(in: .whitespaces)
                if line.value.isEmpty { line.problem = tr("an app rule after app:") }
                // As an app it would match nothing, and the site would
                // go out directly.
                if mode == .apps, isAppSite(t, mode: .any) { line.problem = tr("a site for one app goes in the Sites box") }
            } else if lower.hasPrefix("asn:") {
                line.kind = .asn
                var n = String(t.dropFirst(4)).trimmingCharacters(in: .whitespaces).uppercased()
                if n.hasPrefix("AS") { n.removeFirst(2) }
                line.value = n
                if (Int(n) ?? 0) <= 0 { line.problem = tr("a network number, such as asn:13335") }
            } else if lower.hasPrefix("cidr:") || lower.hasPrefix("ip:") {
                line.kind = .address
                line.value = String(t.drop { $0 != ":" }.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !isAddress(line.value) { line.problem = tr("an address or range, such as 203.0.113.0/24") }
            } else if isAddress(t) {
                line.kind = .address
            }
            return line
        }
    }

    /// The Apps box beside rules in version 2. There only apps go in it: another
    /// line would stand in front of the first one, which says the version.
    public static func appLines(_ text: String) -> [Line] {
        parse(text, mode: .apps).map { l in
            var l = l
            if ![.app, .leftOut, .blank, .comment].contains(l.kind), l.problem == nil { l.problem = tr("an app rule after app:") }
            return l
        }
    }

    /// The problems, as "line N: …".
    public static func problems(_ lines: [Line]) -> [String] {
        lines.compactMap { l in l.problem.map { tr("line \(l.number): \(said($0))") } }
    }

    /// Puts the rules into the policy. Returns false when a line has a problem.
    public static func apply(_ lines: [Line], to p: inout Policy) -> Bool {
        guard problems(lines).isEmpty else { return false }
        p.apps = lines.filter { $0.kind == .app }.map(\.value)
        p.excludeApps = lines.filter { $0.kind == .leftOut }.map(\.value)
        p.domains = lines.filter { $0.kind == .site || $0.kind == .hiss }.map(\.value)
        p.asns = lines.filter { $0.kind == .asn }.compactMap { Int($0.value) }
        p.cidrs = lines.filter { $0.kind == .address }.map(\.value)
        p.readLists()
        return true
    }

    /// "3 apps · 1 left out · 2 sites". What a rule in version 2 is about is not
    /// told, only how many lines there are.
    public static func summary(_ lines: [Line]) -> String {
        func count(_ k: Kind, _ one: String, _ many: (Int) -> String) -> String? {
            let n = lines.filter { $0.kind == k && (k != .hiss || Hiss.isRule($0.value)) }.count
            return n == 0 ? nil : n == 1 ? one : many(n)
        }
        let parts = [count(.app, tr("1 app")) { tr("\($0) apps") },
                     count(.leftOut, tr("1 app left out")) { tr("\($0) apps left out") },
                     count(.site, tr("1 site rule")) { tr("\($0) site rules") },
                     count(.asn, tr("1 network")) { tr("\($0) networks") },
                     count(.address, tr("1 address range")) { tr("\($0) address ranges") },
                     count(.hiss, tr("1 rule")) { tr("\($0) rules") }].compactMap { $0 }
        return parts.isEmpty ? tr("No rules") : parts.joined(separator: " · ")
    }

    /// What the editor says in place of the site rules and rule lists while
    /// Route All Traffic hides them; nil when there are none.
    public static func hiddenNote(_ lines: [Line], lists: Int) -> String? {
        let hiss = lines.contains { $0.kind == .hiss }
        let sites = lines.filter { [.site, .asn, .address].contains($0.kind) || $0.kind == .hiss && Hiss.isRule($0.value) }
        var parts = sites.isEmpty ? [] : [summary(sites)]
        if lists > 0 { parts.append(lists == 1 ? tr("1 rule list") : tr("\(lists) rule lists")) }
        guard !parts.isEmpty else { return nil }
        if hiss { return tr("Your rules are saved but not used while this is on: \(parts.joined(separator: " · ")). This includes those with drop, so the sites they block open again. Turn this off to see and use them.") }
        return tr("Your rules are saved but not used while this is on: \(parts.joined(separator: " · ")). This includes drop: lines, so the sites they block open again. Turn this off to see and use them.")
    }

    /// Adds app rules (from the app or process pickers) as app: lines.
    public static func adding(apps: [String], to text: String) -> String {
        let added = apps.map { appPrefix + $0 }.joined(separator: "\n")
        let t = text.trimmingCharacters(in: .newlines)
        return t.isEmpty ? added : t + "\n" + added
    }

    /// Splits rules text into its app lines (app:, !app:) and the rest.
    public static func splitApps(_ text: String) -> (apps: String, rest: String) {
        var apps: [String] = [], rest: [String] = []
        for line in parse(text) {
            if line.kind == .app || line.kind == .leftOut { apps.append(line.text) } else { rest.append(line.text) }
        }
        func tidy(_ l: [String]) -> String {
            l.joined(separator: "\n").trimmingCharacters(in: .newlines)
        }
        return (tidy(apps), tidy(rest))
    }

    /// The text with other app lines than it has. The same ones leave it
    /// as it is, to the letter.
    public static func replacingApps(in text: String, with apps: String) -> String {
        let (had, rest) = splitApps(text)
        if apps == had { return text }
        return [apps, rest].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The app lines of `other` that give an app the name (tag) that a line in
    /// `text` can use, for a check of `text`.
    public static func taggedApps(in other: String, for text: String) -> [String] {
        func isTagged(_ s: String) -> Bool { s.range(of: "app[", options: .caseInsensitive) != nil }
        guard isTagged(text), isTagged(other) else { return [] }
        return parse(other).filter { $0.kind == .app && $0.value.hasPrefix("[") }.map(\.text)
    }

    /// The app rules of the text, and the text with them replaced.
    public static func appRules(in text: String) -> [String] {
        parse(text, mode: .apps).filter { $0.kind == .app }.map(\.value)
    }

    public static func replacingAppRules(in text: String, with rules: [String]) -> String {
        var next = rules.makeIterator()
        return parse(text, mode: .apps).map { line in
            guard line.kind == .app, let r = next.next() else { return line.text }
            return appLine(r)
        }.joined(separator: "\n")
    }

    static func isAddress(_ s: String) -> Bool {
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count <= 2, let host = parts.first.map(String.init) else { return false }
        var v4 = in_addr()
        var v6 = in6_addr()
        let bits: Int
        if inet_pton(AF_INET, host, &v4) == 1 {
            bits = 32
        } else if inet_pton(AF_INET6, host, &v6) == 1 {
            bits = 128
        } else {
            return false
        }
        if parts.count == 2 {
            guard let n = Int(parts[1]), n >= 0, n <= bits else { return false }
        }
        return true
    }

    /// Whether an address range holds another one. A bare address is a range
    /// of itself alone.
    static func range(_ outer: String, contains inner: String) -> Bool {
        guard let a = bits(of: outer), let b = bits(of: inner), a.bytes.count == b.bytes.count, a.length <= b.length else { return false }
        let whole = a.length / 8, rest = a.length % 8
        return a.bytes[..<whole] == b.bytes[..<whole] && (rest == 0 || (a.bytes[whole] ^ b.bytes[whole]) >> (8 - rest) == 0)
    }

    private static func bits(of range: String) -> (bytes: [UInt8], length: Int)? {
        guard isAddress(range) else { return nil }
        let parts = range.split(separator: "/")
        let host = String(parts[0])
        var bytes = [UInt8](repeating: 0, count: host.contains(":") ? 16 : 4)
        guard inet_pton(host.contains(":") ? AF_INET6 : AF_INET, host, &bytes) == 1 else { return nil }
        return (bytes, parts.count == 2 ? Int(parts[1]) ?? 0 : bytes.count * 8)
    }
}
