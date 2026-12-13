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
public enum PolicyRules {
    public enum Kind: Equatable, Sendable {
        case app, leftOut, site, asn, address, comment, blank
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

    /// The text of a policy's rules.
    public static func text(of p: Policy) -> String {
        var blocks: [[String]] = []
        let apps = p.apps.map { appPrefix + $0 } + p.excludeApps.map { leftOutPrefix + $0 }
        if !apps.isEmpty { blocks.append(apps) }
        if !p.domains.isEmpty { blocks.append(p.domains) }
        if !p.asns.isEmpty { blocks.append(p.asns.map { "asn:\($0)" }) }
        if !p.cidrs.isEmpty { blocks.append(p.cidrs.map { "cidr:\($0)" }) }
        return blocks.map { $0.joined(separator: "\n") }.joined(separator: "\n\n")
    }

    /// Reads the text line by line.
    public static func parse(_ text: String) -> [Line] {
        text.components(separatedBy: "\n").enumerated().map { i, raw in
            let t = raw.trimmingCharacters(in: .whitespaces)
            var line = Line(number: i + 1, text: raw, kind: .site, problem: nil, value: t)
            let lower = t.lowercased()
            if t.isEmpty {
                line.kind = .blank
            } else if t.hasPrefix("#") {
                line.kind = .comment
            } else if lower.hasPrefix(leftOutPrefix) {
                line.kind = .leftOut
                line.value = String(t.dropFirst(leftOutPrefix.count)).trimmingCharacters(in: .whitespaces)
                if line.value.isEmpty { line.problem = "an app rule after !app:" }
            } else if lower.hasPrefix(appPrefix) {
                line.kind = .app
                line.value = String(t.dropFirst(appPrefix.count)).trimmingCharacters(in: .whitespaces)
                if line.value.isEmpty { line.problem = "an app rule after app:" }
            } else if lower.hasPrefix("asn:") {
                line.kind = .asn
                var n = String(t.dropFirst(4)).trimmingCharacters(in: .whitespaces).uppercased()
                if n.hasPrefix("AS") { n.removeFirst(2) }
                line.value = n
                if (Int(n) ?? 0) <= 0 { line.problem = "a network number, such as asn:13335" }
            } else if lower.hasPrefix("cidr:") || lower.hasPrefix("ip:") {
                line.kind = .address
                line.value = String(t.drop { $0 != ":" }.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !isAddress(line.value) { line.problem = "an address or range, such as 203.0.113.0/24" }
            } else if isAddress(t) {
                line.kind = .address
            }
            return line
        }
    }

    /// The problems, as "line N: …".
    public static func problems(_ lines: [Line]) -> [String] {
        lines.compactMap { l in l.problem.map { "line \(l.number): \($0)" } }
    }

    /// Puts the rules into the policy. Returns false when a line has a problem.
    public static func apply(_ lines: [Line], to p: inout Policy) -> Bool {
        guard problems(lines).isEmpty else { return false }
        p.apps = lines.filter { $0.kind == .app }.map(\.value)
        p.excludeApps = lines.filter { $0.kind == .leftOut }.map(\.value)
        p.domains = lines.filter { $0.kind == .site }.map(\.value)
        p.asns = lines.filter { $0.kind == .asn }.compactMap { Int($0.value) }
        p.cidrs = lines.filter { $0.kind == .address }.map(\.value)
        return true
    }

    /// "3 apps · 1 left out · 2 sites"
    public static func summary(_ lines: [Line]) -> String {
        func count(_ k: Kind, _ one: String, _ many: String) -> String? {
            let n = lines.filter { $0.kind == k }.count
            return n == 0 ? nil : "\(n) \(n == 1 ? one : many)"
        }
        let parts = [count(.app, "app", "apps"), count(.leftOut, "app left out", "apps left out"),
                     count(.site, "site rule", "site rules"), count(.asn, "network", "networks"),
                     count(.address, "address range", "address ranges")].compactMap { $0 }
        return parts.isEmpty ? "No rules" : parts.joined(separator: " · ")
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

    /// The app rules of the text, and the text with them replaced.
    public static func appRules(in text: String) -> [String] {
        parse(text).filter { $0.kind == .app }.map(\.value)
    }

    public static func replacingAppRules(in text: String, with rules: [String]) -> String {
        var next = rules.makeIterator()
        return text.components(separatedBy: "\n").map { raw in
            let t = raw.trimmingCharacters(in: .whitespaces)
            guard t.lowercased().hasPrefix(appPrefix), let r = next.next() else { return raw }
            return appPrefix + r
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
}
