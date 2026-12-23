import Foundation

/// What the widgets show: a small copy of the state that the app (and on
/// the iPhone the tunnel extension) leaves in the app group's folder.
/// The widget extension cannot ask the routing core itself.
///
/// It holds no addresses, keys or rules, only names and switches, and no
/// words of the app: the widget says them in its own language files.
public struct Glance: Codable, Equatable, Sendable {
    /// A policy or profile. `reference` finds it again in the
    /// configuration; it is not made to be read or taken apart.
    public struct Named: Codable, Hashable, Sendable {
        public var reference: String
        public var name: String

        public init(reference: String, name: String) {
            self.reference = reference
            self.name = name
        }

        /// The identity in a reference ("7~uid/Home"), which stays the
        /// same after a rename. Older references have none.
        public static func uid(in reference: String) -> String? {
            // Only before the slash: a name may have a "~" too.
            guard let slash = reference.firstIndex(of: "/") else { return nil }
            let head = reference[..<slash]
            return head.firstIndex(of: "~").map { String(head[head.index(after: $0)...]) }
        }

        /// The name in a reference, for one that is gone.
        public static func name(in reference: String) -> String {
            guard let slash = reference.firstIndex(of: "/") else { return reference }
            return String(reference[reference.index(after: slash)...])
        }
    }

    public struct Switch: Codable, Equatable, Sendable {
        public var policy: Named
        public var on: Bool

        public init(policy: Named, on: Bool) {
            self.policy = policy
            self.on = on
        }
    }

    public struct Tunnel: Codable, Equatable, Sendable {
        public enum State: String, Codable, Sendable { case connected, connecting, problem, off }
        public var name: String
        public var state: State

        public init(name: String, state: State) {
            self.name = name
            self.state = state
        }
    }

    public struct Pause: Codable, Equatable, Sendable {
        /// nil: until resumed.
        public var until: Date?
        public init(until: Date?) { self.until = until }
    }

    /// Snake routes (or is paused).
    public var on: Bool
    public var pause: Pause?
    /// The running profile (nil: none, every policy has its own switch).
    public var profile: Named?
    /// The profile was picked by hand (false: automatically).
    public var picked = false
    public var profiles: [Named] = []
    public var policies: [Switch] = []
    public var tunnels: [Tunnel] = []
    /// When this was read from the core.
    public var taken: Date
    /// Sample data (SNAKE_DEMO=1), which no running VPN backs.
    public var sample = false

    public init(on: Bool, taken: Date) {
        self.on = on
        self.taken = taken
    }

    /// The same but for the moment it was read.
    public func same(as other: Glance) -> Bool {
        var other = other
        other.taken = taken
        return self == other
    }

    /// The part whose change a widget shows without delay. Tunnels come
    /// and go more often, and the system allows only some reloads a day.
    public func sameSwitches(as other: Glance) -> Bool {
        var a = self, b = other
        a.tunnels = []
        b.tunnels = []
        return a.same(as: b)
    }
}

public extension Glance {
    /// The profile a saved reference was made for, found the way
    /// SnakeKit's ClientConfig.profile(reference:) does it: the same
    /// profile can have an older and a newer reference.
    func profile(reference: String) -> Named? {
        if let uid = Named.uid(in: reference), let p = profiles.first(where: { Named.uid(in: $0.reference) == uid }) { return p }
        return profiles.first { $0.name == Named.name(in: reference) }
    }

    /// How old a copy may get and still be shown as the state. After
    /// that the widget says that it does not know.
    static let trusted: TimeInterval = 90 * 60

    enum State: Equatable, Sendable {
        case on
        case paused(until: Date?)
        case off
        /// Read too long ago, or never.
        case unknown
    }

    /// What to say at a moment. "On" only when everything agrees:
    /// - running: whether Snake's VPN is up as the widget sees it itself
    ///   (nil: it cannot tell); the copy alone could be from before the
    ///   VPN stopped.
    /// - checked: when `running` was looked at.
    ///
    /// A running VPN says nothing about a pause, so an old copy counts
    /// for nothing then either.
    func state(at date: Date, running: Bool?, checked: Date) -> State {
        guard on else { return .off }
        if !sample {
            if running == false { return .off }
            if date.timeIntervalSince(min(taken, checked)) > Glance.trusted { return .unknown }
        }
        if let pause {
            guard let until = pause.until else { return .paused(until: nil) }
            if until > date { return .paused(until: until) }
        }
        return .on
    }

    /// The moments after `date` at which `state` changes by itself.
    func changes(after date: Date) -> [Date] {
        guard on else { return [] }
        var all: [Date] = []
        if let until = pause?.until { all.append(until) }
        if !sample { all.append(min(taken, date) + Glance.trusted + 1) }
        return all.filter { $0 > date }.sorted()
    }
}

/// The copy's file in the app group's folder.
public struct GlanceFile: Sendable {
    public let url: URL

    public init(folder: URL) { url = folder.appendingPathComponent("glance.json") }

    /// nil when the build has no such group.
    public init?(group: String) {
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        self.init(folder: folder)
    }

    public func read() -> Glance? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Glance.self, from: data)
    }

    /// Replaces the file as a whole: a widget never reads half of it.
    public func write(_ glance: Glance) throws {
        try JSONEncoder().encode(glance).write(to: url, options: .atomic)
    }
}
