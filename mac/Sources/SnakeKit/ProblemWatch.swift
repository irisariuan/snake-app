import Foundation

/// Decides when a problem is worth a notification: one that changes how
/// the traffic goes, and that stays.
///
/// It is given the helper's status every few seconds (the Mac app) or
/// half minutes (the iPhone's tunnel extension) and says what to do with
/// the one notification of the app: show it, change it, take it away. It
/// does nothing by itself, so its rules can be tested.
///
/// Quiet on purpose: a problem counts only the time it was seen, so sleep
/// does not count; a tunnel on its way, no network and a pause are no
/// problems; the same one is not told twice within half an hour, and the
/// same kind at another policy only changes the notification then.
public struct ProblemWatch: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Traffic of a policy goes out without its tunnel.
        case direct
        /// Traffic of a policy does not get through.
        case blocked
        /// A tunnel is down, and another one carries its traffic.
        case backup
        /// The helper is gone.
        case stopped
        /// An extension failed several times in a row, and rests.
        case `extension`

        /// How long it has to last before it is told.
        var wait: TimeInterval {
            switch self {
            case .backup: 600
            // It rests for a minute, and then it is asked again.
            case .extension: 0
            default: 120
            }
        }
    }

    public enum Step: Equatable, Sendable {
        /// Show the notification, with a sound.
        case tell(Set<Kind>)
        /// Part of it is over, or the same goes on at another policy:
        /// change its words, without a sound.
        case update(Set<Kind>)
        case withdraw
    }

    /// One policy's problem (`stopped`: of policy 0).
    private struct Entry: Codable, Equatable {
        var kind: Kind
        var policy: Int
        /// How long it was seen, and how long it was seen to be over.
        var lasted: TimeInterval = 0
        var over: TimeInterval = 0
        var told = false
        var toldAt: Date?
    }

    private var entries: [Entry] = []
    private var last: Date?

    /// The most that counts between two looks, and the gap after which
    /// what was seen before no longer counts (the device slept).
    static let mostStep: TimeInterval = 45
    static let gap: TimeInterval = 300
    /// How long a problem has to be over before it is taken back.
    static let settled: TimeInterval = 60
    static let again: TimeInterval = 1800

    public init() {}

    /// What the notification on screen tells.
    public var told: Set<Kind> { Set(entries.filter(\.told).map(\.kind)) }

    /// Takes a reading (nil: the helper does not run).
    public mutating func look(at status: HelperStatus?, now: Date = Date()) -> Step? {
        guard let status else { return look([(.stopped, 0)], holds: { _ in true }, now) }
        // Switched off or paused: the person's choice.
        if status.stopped == true || status.paused != nil { return forget(now) }
        // The tunnels wait for the network: neither better nor worse.
        if status.offline == true { return look([], holds: { $0 != 0 }, now) }
        let ways = status.policies ?? []
        let connecting = Set(ways.filter { $0.state == "connecting" }.map(\.id))
        let found = ways.compactMap { way in
            way.problem.flatMap(Kind.init(rawValue:)).map { ($0, way.id) }
        }
        let resting = (status.extensions ?? []).contains { $0.paused != nil }
        return look(found + (resting ? [(.extension, -1)] : []), holds: connecting.contains, now)
    }

    /// Nothing is watched any more: takes the notification back.
    public mutating func forget(_ now: Date = Date()) -> Step? {
        let shown = !told.isEmpty
        last = nil
        for i in entries.indices {
            (entries[i].told, entries[i].lasted, entries[i].over) = (false, 0, 0)
        }
        clean(now)
        return shown ? .withdraw : nil
    }

    private mutating func look(_ found: [(kind: Kind, policy: Int)], holds: (Int) -> Bool, _ now: Date) -> Step? {
        let before = told
        let passed = max(0, last.map { now.timeIntervalSince($0) } ?? 0)
        last = now
        let step = passed > Self.gap ? 0 : min(passed, Self.mostStep)
        if passed > Self.gap {
            for i in entries.indices { (entries[i].lasted, entries[i].over) = (0, 0) }
        }
        var news = false
        for i in entries.indices where !found.contains(where: { $0.kind == entries[i].kind && $0.policy == entries[i].policy }) {
            guard !holds(entries[i].policy) else { continue }
            entries[i].lasted = 0
            entries[i].over += step
            if entries[i].over >= Self.settled { entries[i].told = false }
        }
        for (kind, policy) in found {
            let i: Int
            if let known = entries.firstIndex(where: { $0.kind == kind && $0.policy == policy }) {
                i = known
                entries[i].over = 0
                entries[i].lasted += step
            } else {
                i = entries.count
                entries.append(Entry(kind: kind, policy: policy))
            }
            if !entries[i].told, entries[i].lasted >= kind.wait, !Self.lately(entries[i], now) {
                // The words are the same for every policy.
                let recent = entries.first { $0.kind == kind && Self.lately($0, now) }?.toldAt
                (entries[i].told, entries[i].toldAt) = (true, recent ?? now)
                // Of several at once, the first one makes the sound for all.
                // An extension is not worth a second sound: the words stay
                // those of the traffic.
                if recent == nil, kind != .extension || before.isDisjoint(with: [.direct, .blocked]) { news = true }
            }
        }
        clean(now)
        let after = told
        if news { return .tell(after) }
        if after == before { return nil }
        return after.isEmpty ? .withdraw : .update(after)
    }

    /// Drops what no longer matters.
    private mutating func clean(_ now: Date) {
        entries.removeAll { e in
            !e.told && e.lasted == 0 && e.over > 0 && !Self.lately(e, now)
        }
    }

    private static func lately(_ e: Entry, _ now: Date) -> Bool {
        e.toldAt.map { (0..<again).contains(now.timeIntervalSince($0)) } ?? false
    }
}
