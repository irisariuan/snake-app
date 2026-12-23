import Foundation

// Pairing with a snakey server by icons. The server waits for a device
// ("snakey device pair", or the router's "Pair a device") and shows 5 of
// 64 icons, each in one of 5 colours; this device finds it, and the person
// enters them here. Wrong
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

/// Icons that belong together, as every screen that offers them shows them
/// (snakey-protocol pair.IconGroups; nothing on the wire depends on it).
public struct PairingGroup: Sendable {
    public var name: String
    public var icons: [Int]

    public static let all: [PairingGroup] = [
        .init(name: tr("Snakes and Faces"), icons: [0, 1, 2, 3, 4, 7, 60, 63]),
        .init(name: tr("Tunnels"), icons: [10, 11, 12, 13, 5, 14, 15, 39]),
        .init(name: tr("Network"), icons: [16, 17, 9, 20, 22, 23, 21, 24]),
        .init(name: tr("Security"), icons: [6, 27, 28, 25, 26, 8, 29, 61]),
        .init(name: tr("Devices"), icons: [30, 31, 34, 33, 35, 36, 32, 37]),
        .init(name: tr("Travel"), icons: [38, 40, 41, 42, 43, 44, 45, 53]),
        .init(name: tr("Status"), icons: [46, 50, 52, 47, 19, 48, 49, 51]),
        .init(name: tr("Things"), icons: [56, 57, 55, 58, 59, 18, 54, 62]),
    ]

    public static func of(_ icon: Int) -> PairingGroup? { all.first { $0.icons.contains(icon) } }
}

/// A colour of the icons to enter. Its number in `all` is the one of the
/// handshake (snakey-protocol pair.ColorNames): never change the order.
public struct PairColor: Equatable, Sendable {
    /// 0xRRGGBB: the tile, and what is drawn on it.
    public var tile, ink: UInt32
    /// A shape of its own, for people who cannot tell the colours apart. Its
    /// name is the colour's: for screen readers, and like the icons' names
    /// always in English, as two devices may show different languages.
    public var mark: PairingIcon

    init(_ name: String, tile: UInt32, ink: UInt32 = 0xffffff, _ path: String) {
        self.tile = tile
        self.ink = ink
        mark = PairingIcon(name: name, shapes: [.init(paint: .nonZero, path: path)])
    }

    public static let all: [PairColor] = [
        PairColor("Red", tile: 0xd63a3a, "M29.44 16C29.44 23.422 23.422 29.44 16 29.44C8.578 29.44 2.56 23.422 2.56 16C2.56 8.578 8.578 2.56 16 2.56C23.422 2.56 29.44 8.578 29.44 16Z"),
        PairColor("Yellow", tile: 0xf2bd1d, ink: 0x2a2200, "M16 2.56L30.72 28.8L1.28 28.8Z"),
        PairColor("Green", tile: 0x1c8a50, "M3.2 3.2L28.8 3.2L28.8 28.8L3.2 28.8Z"),
        PairColor("Blue", tile: 0x2a74dc, "M16 0L32 16L16 32L0 16Z"),
        PairColor("Purple", tile: 0x9250cf, "M10.88 0L21.12 0L21.12 10.88L32 10.88L32 21.12L21.12 21.12L21.12 32L10.88 32L10.88 21.12L0 21.12L0 10.88L10.88 10.88Z"),
    ]

    public static func number(_ n: Int) -> PairColor? { all.indices.contains(n) ? all[n] : nil }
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
        /// The number of its colour; nil: an icon to compare.
        public var color: Int?
        /// For screen readers.
        public var name: String
        public init(n: Int, color: Int? = nil, name: String) {
            self.n = n
            self.color = color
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
    /// The icons entered (PairJoin.enter).
    case entered([PairPick])
    /// The compared icons match.
    case match
    /// They differ, or the person stopped: nothing is shared.
    case stop

    private enum CodingKeys: String, CodingKey { case entered, match }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .entered(let picks): try c.encode(picks, forKey: .entered)
        case .match: try c.encode(true, forKey: .match)
        case .stop: try c.encode(false, forKey: .match)
        }
    }
}

/// What starts a pairing on this device: `colors` says that this app can
/// take icons in colours. An older helper ignores it, and the icons are compared.
public struct PairJoinRequest: Encodable, Sendable {
    var `where`: String
    var name: String
    var colors = true

    public init(where: String, name: String) {
        self.where = `where`
        self.name = name
    }
}

/// What makes a server wait for a device: `colors` says that this app
/// shows the icons to enter in their colours. An older helper ignores it, and
/// the icons are compared.
public struct PairWaitRequest: Encodable, Sendable {
    var name: String
    var colors = true

    public init(name: String = "") { self.name = name }
}

/// An icon the person has tapped, in the colour chosen for it.
public struct PairPick: Codable, Equatable, Sendable {
    public var n: Int
    /// nil: icons without colours are asked for.
    public var color: Int?

    public init(n: Int, color: Int? = nil) {
        self.n = n
        self.color = color
    }

    /// "Red Key", for screen readers.
    public var name: String {
        [color.flatMap(PairColor.number)?.mark.name, PairingIcon.number(n)?.name].compactMap(\.self).joined(separator: " ")
    }
}

/// The icons the person has tapped so far, of those another screen shows.
public struct PairEntry: Equatable, Sendable {
    /// How many icons a server shows (snakey-protocol pair.EntryCount).
    public static let serverCount = 5

    /// In the order tapped; the same icon may come more than once.
    public private(set) var picks: [PairPick] = []
    public var numbers: [Int] { picks.map(\.n) }

    /// The colour that the next icon gets; it stays until another is chosen.
    /// nil: the icons have none.
    public var color: Int?

    /// How many there are to enter.
    public let count: Int

    /// The icons of a server or computer to pair with, in colours.
    public init() {
        count = Self.serverCount
        color = 0
    }

    /// Icons without colours.
    public init(count: Int) { self.count = count }

    public var isFull: Bool { picks.count == count }

    public mutating func add(_ n: Int) {
        guard !isFull, PairingIcon.number(n) != nil else { return }
        picks.append(PairPick(n: n, color: color))
    }

    public mutating func undo() { _ = picks.popLast() }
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
