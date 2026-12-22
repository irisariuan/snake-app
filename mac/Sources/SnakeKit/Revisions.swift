import Foundation

/// The helper's settings can be changed by several apps: this computer's
/// and those that manage it. A save names the revision of the settings it
/// was made from, and the helper refuses it when they changed meanwhile.
public struct Revisions: Sendable {
    /// This app's own saves: the revision each was made from, and made.
    private var next: [String: String] = [:]

    public init() {}

    /// The revision that settings made from `old` are to be saved on: the
    /// saves this app made since are in them already.
    public func newest(_ old: String?) -> String? {
        guard var r = old else { return nil }
        while let n = next[r] { r = n }
        return r
    }

    public mutating func saved(from old: String?, made new: String?) {
        if let old, let new, old != new { next[old] = new }
    }
}

extension ClientConfig {
    /// The settings in the helper's answer.
    public static func answer(_ data: Data) throws -> ClientConfig {
        struct Said: Decodable { var revision: String? }
        var c = try GoTime.decoder().decode(ClientConfig.self, from: data)
        c.revision = try JSONDecoder().decode(Said.self, from: data).revision
        var there = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        there["revision"] = nil
        c.newer = lacks(try JSONSerialization.jsonObject(with: JSONEncoder().encode(c)), there)
        return c
    }

    /// The settings alone are the same.
    public func same(as other: ClientConfig) -> Bool {
        var a = self
        a.revision = other.revision
        a.newer = other.newer
        return a == other
    }

    /// Something set in `there` (both are JSON) is missing in `known`. One
    /// that is off or 0 counts: left out it may mean on.
    private static func lacks(_ known: Any?, _ there: Any) -> Bool {
        if let there = there as? [String: Any] {
            let known = known as? [String: Any] ?? [:]
            return there.contains { name, value in
                if let k = known[name] { return lacks(k, value) }
                return !isEmpty(value)
            }
        }
        if let there = there as? [Any] {
            let known = known as? [Any] ?? []
            return there.count > known.count || zip(known, there).contains { lacks($0, $1) }
        }
        return false
    }

    private static func isEmpty(_ value: Any) -> Bool {
        value is NSNull || (value as? [Any])?.isEmpty == true || (value as? [String: Any])?.isEmpty == true
    }
}
