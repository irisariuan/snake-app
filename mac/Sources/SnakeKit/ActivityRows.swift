import Foundation

/// The rows of the Activity list.
///
/// The helper keeps the newest connections in a fixed-size list and
/// drops the oldest as new ones come in, so a record's place in that
/// list changes all the time. A row is therefore named by what the
/// record is, never by where it sits: SwiftUI keeps a list's selection
/// by row identity, and a row whose identity changes loses it.
public struct ActivityRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let record: FlowRecord

    /// Rows for records in the helper's order (oldest first), newest
    /// first. Records that are the same in every named part (the same
    /// program asking the same thing in the same instant) are told
    /// apart by a count from the oldest.
    public static func rows(for records: [FlowRecord]) -> [ActivityRow] {
        var seen: [String: Int] = [:]
        var out: [ActivityRow] = []
        out.reserveCapacity(records.count)
        for r in records {
            let key = [
                String(r.time.timeIntervalSinceReferenceDate.bitPattern, radix: 36),
                r.network,
                r.app.pid.map { String($0) } ?? "",
                r.dst,
                r.name ?? "",
                r.lookup == true ? "l" : "c",
            ].joined(separator: "|")
            let n = seen[key, default: 0]
            seen[key] = n + 1
            out.append(ActivityRow(id: n == 0 ? key : "\(key)|\(n)", record: r))
        }
        out.reverse()
        return out
    }
}

/// A rule for a policy, made from a connection: to copy.
public struct RecordRule: Identifiable, Equatable, Sendable {
    /// What it is about: "Safari", "github.com", "140.82.112.3".
    public let subject: String
    public let text: String
    public var id: String { text }
}

extension FlowRecord {
    /// The rules that take this connection: its app, its site, its address.
    public var rules: [RecordRule] {
        var out: [RecordRule] = []
        // The app it was made for, not a service of the system working for it.
        let name = app.shownName
        let program = app.owners.first { AppInfo.name(of: $0) == name } ?? app.path ?? ""
        if !program.isEmpty { out.append(RecordRule(subject: name, text: "app:" + AppInfo.bundle(of: program))) }
        // "printer" would be a whole top-level domain: policies refuse that.
        if let site = self.name, site.trimmingCharacters(in: ["."]).contains(".") { out.append(RecordRule(subject: site, text: site)) }
        // A lookup's address is the DNS server's.
        if !isLookup, let address {
            out.append(RecordRule(subject: address, text: "cidr:\(address)/\(address.contains(":") ? 128 : 32)"))
        }
        return out
    }

    /// dst without its port: "203.0.113.9:443", "[2001:db8::1]:443".
    var address: String? {
        guard let colon = dst.lastIndex(of: ":") else { return nil }
        let host = dst[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return host.isEmpty ? nil : host
    }
}

extension AppInfo {
    /// The app a program is in ("/Applications/Safari.app"), or the program.
    static func bundle(of path: String) -> String {
        path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } ?? path
    }
}
