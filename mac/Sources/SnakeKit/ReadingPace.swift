import Foundation

/// How long the Mac app waits before it asks the helper for its state again:
/// often while the person may be looking or something is about to change, and
/// seldom otherwise, as each question wakes the app and the helper.
///
/// It is told the state and the time and does nothing by itself, so its rules
/// can be tested.
public struct ReadingPace: Sendable {
    public struct Pause: Equatable, Sendable {
        public var length: Duration
        /// How much later is fine too: the system then wakes the Mac for
        /// several things at once.
        public var tolerance: Duration
    }

    public static let often = Pause(length: .seconds(2), tolerance: .milliseconds(200))
    /// The menu bar icon may be this old. Not more: ProblemWatch counts at
    /// most 45 seconds between two readings, and an extension that failed
    /// rests for a minute, which has to be seen.
    public static let seldom = Pause(length: .seconds(15), tolerance: .seconds(5))

    /// How long the readings stay frequent after the person did something.
    static let afterwards: TimeInterval = 20
    /// The same for something on its way: a server that never answers does
    /// not keep the Mac busy.
    static let patience: TimeInterval = 60

    private var acted: Date?
    /// Since when something is on its way without an end.
    private var since: Date?
    private var last: Date?

    public init() {}

    /// The person did something (also: opened the app).
    public mutating func act(_ now: Date = Date()) { acted = now }

    /// The pause after a reading.
    /// - watched: a window can be seen, or a menu is open.
    /// - waiting: an action or a save has no answer yet.
    public mutating func next(_ status: HelperStatus?, watched: Bool, waiting: Bool, now: Date = Date()) -> Pause {
        if waiting { acted = now }
        // The Mac slept: what was on its way starts anew.
        if let last, !(0...Self.patience).contains(now.timeIntervalSince(last)) { since = nil }
        last = now
        since = Self.isMoving(status, now) ? since ?? now : nil
        if watched || Self.lately(acted, Self.afterwards, now) || Self.lately(since, Self.patience, now) { return Self.often }
        // The end of a pause is seen when it comes.
        if let left = status?.paused?.until?.timeIntervalSince(now), left > 0, left < 15 {
            return Pause(length: .seconds(left + 0.5), tolerance: .milliseconds(500))
        }
        return Self.seldom
    }

    /// The state is about to change by itself.
    static func isMoving(_ status: HelperStatus?, _ now: Date) -> Bool {
        // The helper starts, or starts again.
        guard let s = status else { return true }
        if s.stopped == true || s.offline == true { return false }
        if let p = s.paused { return p.until.map { $0 <= now } ?? false }
        return s.tunnels.contains { $0.isRestarting || $0.running && $0.lastHandshake == nil }
            || s.policies?.contains { $0.state == "connecting" } == true
    }

    private static func lately(_ d: Date?, _ long: TimeInterval, _ now: Date) -> Bool {
        d.map { (0..<long).contains(now.timeIntervalSince($0)) } ?? false
    }
}
