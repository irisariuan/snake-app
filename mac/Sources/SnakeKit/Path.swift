import Foundation

/// The way connections take, server by server (snake-core daemon/path.go).
/// The helper words `text` and the notes.
public struct NetworkPath: Codable, Equatable, Sendable {
    /// How the connections go now, as in the policy list.
    public var text: String
    /// The servers in order, this device not among them. Empty when there
    /// is no way to show, for example with routing paused.
    @NullAsEmpty public var hops: [Hop] = []

    public struct Hop: Codable, Equatable, Sendable {
        /// router, server (a snakey one), wireguard or openvpn.
        public var kind: String
        public var name: String
        /// passed, skipped or straight.
        public var state: String
        /// How long an answer takes, in milliseconds.
        public var ms: Double?
        /// The snakey protocol of the session with it.
        public var `protocol`: String?
        /// Fast hop could skip it.
        public var canSkip: Bool?
        @NullAsEmpty public var notes: [String] = []

        enum CodingKeys: String, CodingKey {
            case kind, name, state, ms, `protocol`, notes
            case canSkip = "can_skip"
        }

        public init(kind: String, name: String, state: String) {
            (self.kind, self.name, self.state) = (kind, name, state)
        }

        public var isSkipped: Bool { state == "skipped" }
        /// This device is connected to it past the servers before it.
        public var isStraight: Bool { state == "straight" }

        /// The line under its name.
        public var stateText: String {
            var parts: [String]
            switch state {
            case "skipped": parts = [tr("Skipped")]
            case "straight": parts = [tr("Connected straight to it")]
            default: parts = [tr("Traffic goes through it")]
            }
            if let ms { parts.append(tr("\(max(1, Int(ms.rounded()))) ms")) }
            if let p = `protocol`, !p.isEmpty { parts.append(p.escapingControls) }
            if canSkip == true { parts.append(tr("can be skipped")) }
            return parts.joined(separator: " · ")
        }

        /// The notes in the app's language.
        public var saidNotes: [String] { notes.map { said($0).escapingControls } }

        public var symbol: String { kind == "router" ? "wifi.router" : "server.rack" }
    }

    public init(text: String, hops: [Hop] = []) {
        self.text = text
        self.hops = hops
    }

    public static let olderHelper = tr("the running helper is older and cannot show the path; update Snake there")
}

/// What a path is asked for: a policy's connections, those through an exit, or
/// what comes after a tunnel's server.
public enum PathOf: Equatable, Sendable {
    case policy(Int)
    case exit(String)
    case tunnel(String)

    /// The helper's call.
    public var target: String {
        switch self {
        case .policy(let id): "/v1/path?policy=\(id)"
        case .exit(let id): "/v1/path?exit=" + Self.escaped(id)
        case .tunnel(let id): "/v1/path?tunnel=" + Self.escaped(id)
        }
    }

    private static func escaped(_ id: String) -> String { id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id }

    /// Whether a refusal comes from a helper that does not know the question.
    /// One from before the paths of exits looks for a policy.
    public func isOlder(_ why: String) -> Bool {
        if case .exit = self, why == "no such policy" { return true }
        return HelperError.isOlder(why)
    }
}

/// A path that is shown in a sheet.
public struct ShownPath: Identifiable, Equatable, Sendable {
    public var of: PathOf
    /// The policy's, the exit's or the tunnel's name.
    public var name: String

    public init(_ policy: Policy) { (of, name) = (.policy(policy.id), policy.name.isEmpty ? tr("Unnamed") : policy.name) }
    public init(_ exit: Exit) { (of, name) = (.exit(exit.id), exit.name) }
    public init(tunnel id: String, name: String) { (of, self.name) = (.tunnel(id), name) }

    public var id: String { of.target }
}

extension Tunnel {
    /// Under the switch in the tunnel's editor.
    public static var fastHopNote: String {
        tr("Fast Hop: off by default. When the server passes your traffic on to further Snakey servers, Snake connects straight to the furthest one that allows it and skips the servers between. That server then sees this device's own address, so use it only with servers you trust. Passes must be on for the next one at every server on the way.")
    }
}
