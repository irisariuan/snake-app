import Foundation

// Pairing with a snakey server by matching icons. The server waits for a
// device ("snakey device pair", or the router's "Pair a device"); this
// device finds it, both show the same 7 of 64 icons when nobody sits in
// between, and the person says whether they match on both. Then the
// server's invite and this device's keys travel over that channel.
// The helper does the handshake (snake-core snakey/pair.go); the app only
// shows the icons and adds the tunnel, as after an invite.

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

/// A pairing that shows its icons and waits for the person's answer.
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
    public var icons: [Icon]

    public init(id: String, icons: [Icon]) {
        self.id = id
        self.icons = icons
    }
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
