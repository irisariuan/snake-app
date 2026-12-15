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
