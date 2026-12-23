import Foundation

// Pairing with a snakey server by icons. The server waits for a device
// ("snakey device pair", or the router's "Pair a device") and shows 7 of
// 64 icons; this device finds it, and the person enters them here. Wrong
// icons end the server's wait. Then the server's invite and this device's
// keys travel over that channel. With an older server or helper both show
// 7 icons, and the person says on both whether they match.
// The helper does the handshake (snake-core snakey/pair.go); the app only
// takes the icons and adds the tunnel, as after an invite.

/// One of the 64 pairing icons: the person's own drawing, kept as path
/// data (PairingIconData.swift, made by assets/generate-pairing-icons.py).
public struct PairingIcon: Equatable, Sendable {
    public enum Paint: Equatable, Sendable {
        case evenOdd
        case nonZero
        /// A line this wide (in the 32 x 32 box), round caps and joins.
        case stroke(Double)
    }

    public struct Shape: Equatable, Sendable {
        public var paint: Paint
        /// SVG path data with M L C Q Z only, in the 32 x 32 box.
        public var path: String
        public var steps: [IconPathStep] { IconPath.steps(path) }
    }

    public var name: String
    public var shapes: [Shape]

    /// The icon the handshake calls number n (0...63).
    public static func number(_ n: Int) -> PairingIcon? {
        all.indices.contains(n) ? all[n] : nil
    }
}

/// A server on this network that waits for a device.
public struct PairServer: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var name: String
    /// host:port to connect to.
    public var addr: String
    public var id: String { addr }

    public init(name: String, addr: String) {
        self.name = name
        self.addr = addr
    }
}

/// A pairing that is connected and waits for the person's answer.
public struct PairJoin: Codable, Equatable, Sendable {
    public struct Icon: Codable, Equatable, Hashable, Sendable {
        public var n: Int
        public var name: String
        public init(n: Int, name: String) {
            self.n = n
            self.name = name
        }
    }

    public var id: String
    /// The person enters the icons the server shows. Otherwise the server
    /// or the helper is older, and the person compares `icons`.
    public var enter: Bool
    public var icons: [Icon]

    public init(id: String, enter: Bool = false, icons: [Icon] = []) {
        self.id = id
        self.enter = enter
        self.icons = icons
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        enter = try c.value(.enter, or: false)
        icons = try c.value(.icons, or: [])
    }
}

/// The person's answer to a pairing, as the helper reads it.
public enum PairAnswer: Encodable, Equatable, Sendable {
    /// The numbers of the icons entered (PairJoin.enter).
    case icons([Int])
    /// The compared icons match.
    case match
    /// They differ, or the person stopped: nothing is shared.
    case stop

    private enum CodingKeys: String, CodingKey { case icons, match }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .icons(let numbers): try c.encode(numbers, forKey: .icons)
        case .match: try c.encode(true, forKey: .match)
        case .stop: try c.encode(false, forKey: .match)
        }
    }
}

/// What starts a pairing on this device: `enter` says that this app can
/// take the icons. An older helper ignores it.
public struct PairJoinRequest: Encodable, Sendable {
    var `where`: String
    var name: String
    var enter = true

    public init(where: String, name: String) {
        self.where = `where`
        self.name = name
    }
}

/// What makes a server wait for a device: `enter` says that this app shows
/// the icons to enter. An older helper ignores it.
public struct PairWaitRequest: Encodable, Sendable {
    var name: String
    var enter = true

    public init(name: String = "") { self.name = name }
}

/// The icons the person has tapped so far, of those another screen shows.
public struct PairEntry: Equatable, Sendable {
    /// How many icons a server shows (snakey-protocol pair.IconCount).
    public static let count = 7

    /// In the order tapped; the same icon may come more than once.
    public private(set) var numbers: [Int] = []

    /// How many there are to enter.
    public let count: Int

    public init(count: Int = PairEntry.count) { self.count = count }

    public var isFull: Bool { numbers.count == count }

    public mutating func add(_ n: Int) {
        guard !isFull, PairingIcon.number(n) != nil else { return }
        numbers.append(n)
    }

    public mutating func undo() { _ = numbers.popLast() }
}

/// How a pairing ended: the tunnel to add, or why not.
public struct PairResult: Codable, Equatable, Sendable {
    public var conf: String?
    public var pin: String?
    public var mambaKey: String?
    /// The name the server lists this device under.
    public var listed: String?
    public var error: String?

    enum CodingKeys: String, CodingKey {
        case conf, pin, listed, error
        case mambaKey = "mamba_key"
    }

    public init(conf: String? = nil, pin: String? = nil, mambaKey: String? = nil, listed: String? = nil, error: String? = nil) {
        self.conf = conf
        self.pin = pin
        self.mambaKey = mambaKey
        self.listed = listed
        self.error = error
    }

    /// What to add as a tunnel, when the pairing worked.
    public var made: SnakeyImport? {
        guard error == nil, let conf, !conf.isEmpty else { return nil }
        return SnakeyImport(conf: conf, pin: pin ?? "", mambaKey: mambaKey)
    }
}

extension Snakey {
    /// What a server's QR code and "snakey device pair" show.
    public static let pairPrefix = "snakey-pair:"

    /// The address to give the helper from typed or pasted text: a
    /// "snakey-pair:" line as it is, else host or host:port. nil: nothing
    /// that could be an address.
    public static func pairTarget(in text: String) -> String? { target(in: text, prefix: pairPrefix) }

    static func target(in text: String, prefix: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = t.range(of: prefix) {
            let rest = t[r.upperBound...].prefix { !$0.isWhitespace }
            return rest.isEmpty ? nil : prefix + rest
        }
        guard !t.isEmpty, !t.contains(where: { $0.isWhitespace || $0 == "/" }) else { return nil }
        return t
    }
}
