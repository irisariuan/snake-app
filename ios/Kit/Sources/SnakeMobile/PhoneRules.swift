import Foundation
import SnakeKit

/// The rules of a policy that iPhone and iPad do not support. The policy
/// keeps them: app rules work on the computers that share it.
///
/// iOS tells a VPN app which app a connection is from only on managed
/// devices (https://developer.apple.com/documentation/technotes/tn3134-network-extension-provider-deployment),
/// so the core sees every connection without its app (snake-core
/// platform/apple_host.go) and decides as package decide does then.
public struct PhoneRules: Equatable, Sendable {
    public enum Why: CaseIterable, Sendable {
        /// app: an app the policy covers, or names for site lines.
        case app
        /// !app: the app is not left out here.
        case leftOut
        /// app[tag=…]:SITE or app:(…):SITE, a site for one app.
        case appSite
        /// if: and route: rules, which only a router applies in full. The
        /// core still takes the sites in the if: part as plain ones.
        case conditional
    }

    /// The lines that are not (fully) supported, by number (from 1).
    public private(set) var lines: [Int: Why] = [:]
    /// The lines that limit the policy to apps (app: without route=false).
    /// With one of them the policy covers nothing at all here, not even
    /// its sites.
    public private(set) var limiting: [Int] = []
    /// The lines that do nothing: every rule of a limited policy, else
    /// the app rules.
    public private(set) var idle: Set<Int> = []

    public init(_ text: String) {
        let parsed = PolicyRules.parse(text)
        var open: (depth: Int, more: Bool)? // within an if: or route: rule
        for l in parsed {
            let t = l.text.trimmingCharacters(in: .whitespaces)
            let lower = t.lowercased()
            let appSite = l.kind == .site && (lower.hasPrefix("app[") || lower.hasPrefix("app:"))
            // Such a rule may go on over several lines (match.Group in the
            // router's code). Only the plain site lines count: the others
            // are saved apart from them.
            if l.kind == .site, !appSite, let o = open {
                let rule = Self.withoutComment(t)
                if o.depth > 0 || o.more || [";", "then:", "else:", "finally:"].contains(where: lower.hasPrefix) {
                    lines[l.number] = .conditional
                    open = Self.after(rule, depth: o.depth)
                    continue
                }
                open = nil
            }
            switch l.kind {
            case .app:
                lines[l.number] = .app
                if !Self.onlyNamed(l.value) { limiting.append(l.number) }
            case .leftOut:
                lines[l.number] = .leftOut
            case .site where appSite:
                lines[l.number] = .appSite
            case .site where lower.hasPrefix("if:") || lower.hasPrefix("route:") || lower.hasPrefix("route["):
                lines[l.number] = .conditional
                open = Self.after(Self.withoutComment(t), depth: 0)
            default:
                break
            }
        }
        idle = limiting.isEmpty ? Set(lines.filter { $0.value != .conditional }.keys)
            : Set(parsed.filter { $0.kind != .blank && $0.kind != .comment }.map(\.number))
    }

    /// The lines of each reason, in order.
    public var groups: [(why: Why, lines: [Int])] {
        Why.allCases.compactMap { why in
            let n = lines.filter { $0.value == why }.keys.sorted()
            return n.isEmpty ? nil : (why, n)
        }
    }

    /// "Line 3", "Lines 1, 4–6"
    public static func name(_ lines: [Int]) -> String {
        var runs: [ClosedRange<Int>] = []
        for n in lines.sorted() {
            if let last = runs.last, last.upperBound == n - 1 {
                runs[runs.count - 1] = last.lowerBound...n
            } else {
                runs.append(n...n)
            }
        }
        let text = runs.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)–\($0.upperBound)" }
        return lines.count == 1 ? tr("Line \(text[0])") : tr("Lines \(text.joined(separator: ", "))")
    }

    /// The core's suggestions without the app rules, or nil when none is left.
    public static func completion(_ c: RuleCompletion?, in text: String) -> RuleCompletion? {
        guard var c else { return nil }
        let ns = text as NSString
        guard c.end >= 0, c.end <= ns.length else { return nil }
        let start = ns.lineRange(for: NSRange(location: c.end, length: 0)).location
        let typed = ns.substring(with: NSRange(location: start, length: c.end - start))
            .trimmingCharacters(in: .whitespaces).lowercased()
        let app = ["app:", "app[", "!app:", "!app["]
        // How an app line goes on.
        if app.contains(where: typed.hasPrefix) { return nil }
        // Sites seen lately (kind recent) may well start with app.
        c.items.removeAll { i in i.kind == "keyword" && app.contains(where: i.text.lowercased().hasPrefix) }
        return c.items.isEmpty ? nil : c
    }

    /// route=false (or 0): the line only gives the app a name.
    private static func onlyNamed(_ value: String) -> Bool {
        guard value.hasPrefix("["), let end = value.range(of: "]:") else { return false }
        return value[value.index(after: value.startIndex)..<end.lowerBound]
            .split { $0 == ";" || $0 == "," }
            .contains { option in
                let p = option.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                return p.count == 2 && p[0] == "route" && (p[1] == "false" || p[1] == "0")
            }
    }

    private static func withoutComment(_ t: String) -> String {
        guard let r = t.range(of: " #") else { return t }
        return t[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
    }

    private static func after(_ rule: String, depth: Int) -> (depth: Int, more: Bool) {
        (rule.reduce(depth) { $0 + ($1 == "(" ? 1 : $1 == ")" ? -1 : 0) }, rule.hasSuffix(";"))
    }
}
