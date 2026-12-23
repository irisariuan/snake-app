import Foundation

/// The result of a run in numbers. It names apps, but no site or
/// address, so it can be passed on.
public struct Report: Equatable, Sendable {
    public struct Timing: Equatable, Sendable {
        /// Known when the first packet, and when the first data came.
        public var beforePacket = 0
        public var beforeData = 0
        /// Of these, how many sent data while they were watched.
        public var withData = 0
        /// Milliseconds from the first packet until the app was known
        /// (0 = already known).
        public var middle = 0.0
        public var slowest = 0.0
        public var slow95 = 0.0
    }

    public struct App: Equatable, Sendable {
        public var name: String
        public var notes = 0
        public var pages = 0
        public var withLocalPort = 0
        public var withAddress = 0
        public var withName = 0
    }

    public var connections = 0
    public var tcp = 0
    public var exact = 0
    public var exactTime = Timing()
    /// By address and port only.
    public var guessed = 0
    public var unsure = 0
    public var unknown = 0
    public var guessTime = Timing()
    /// Connections whose app is certain, and what the address-only way
    /// said about them.
    public var checked = 0
    public var right = 0
    public var wrong = 0
    /// The test app's own connections, of which the truth is known.
    public var own = 0
    public var ownExactRight = 0
    public var ownExactWrong = 0
    public var ownGuessRight = 0
    public var ownGuessWrong = 0
    public var ownUnsure = 0
    public var apps: [App] = []

    /// ownApp: the end of the test app's name in the filter's notes.
    public init(notes: [AppNote], seen: [Seen], ownApp: String) {
        var by: [String: App] = [:]
        for n in notes where n.stage != .truth {
            var a = by[n.app] ?? App(name: n.app)
            a.notes += 1
            if n.browser { a.pages += 1 }
            if n.localPort != nil { a.withLocalPort += 1 }
            if n.ip != nil { a.withAddress += 1 }
            if n.host != nil { a.withName += 1 }
            by[n.app] = a
        }
        apps = by.values.sorted { ($0.notes, $1.name) > ($1.notes, $0.name) }

        connections = seen.count
        tcp = seen.filter { $0.proto == Proto.tcp }.count
        for s in seen {
            if s.exact != nil { exact += 1 }
            if s.candidates.count > 1 { unsure += 1 } else if s.guess != nil { guessed += 1 } else { unknown += 1 }
            if let sure = s.exact, let guess = s.guess {
                checked += 1
                if guess == sure { right += 1 } else { wrong += 1 }
            }
            if s.truth != nil {
                own += 1
                if let e = s.exact { if e.hasSuffix(ownApp) { ownExactRight += 1 } else { ownExactWrong += 1 } }
                if s.candidates.count > 1 {
                    ownUnsure += 1
                } else if let g = s.guess {
                    if g.hasSuffix(ownApp) { ownGuessRight += 1 } else { ownGuessWrong += 1 }
                }
            }
        }
        exactTime = Self.timing(seen) { $0.exactAt }
        guessTime = Self.timing(seen) { $0.guessAt }
    }

    private static func timing(_ seen: [Seen], _ known: (Seen) -> UInt64?) -> Timing {
        var t = Timing(), waits: [Double] = []
        for s in seen {
            guard let k = known(s) else { continue }
            if k <= s.firstPacket { t.beforePacket += 1 }
            if let d = s.firstData {
                t.withData += 1
                if k <= d { t.beforeData += 1 }
            }
            waits.append(k <= s.firstPacket ? 0 : Double(k - s.firstPacket) / 1e6)
        }
        guard !waits.isEmpty else { return t }
        waits.sort()
        t.middle = waits[waits.count / 2]
        t.slow95 = waits[min(waits.count - 1, waits.count * 95 / 100)]
        t.slowest = waits[waits.count - 1]
        return t
    }

    public func text(title: String) -> String {
        func ms(_ v: Double) -> String { String(format: "%.1f ms", v) }
        func time(_ name: String, _ count: Int, _ t: Timing) -> [String] {
            count == 0 ? [] : [
                "  \(name): known before the first packet \(t.beforePacket) of \(count),"
                    + " before the first data \(t.beforeData) of \(t.withData)",
                "  \(name): wait after the first packet: middle \(ms(t.middle)), 95% within \(ms(t.slow95)), longest \(ms(t.slowest))",
            ]
        }
        var out = [
            title,
            "Connections in the tunnel: \(connections) (\(tcp) TCP, \(connections - tcp) UDP)",
            "By local port (certain): \(exact)",
            "By address only: one app \(guessed), several apps \(unsure), none \(unknown)",
        ]
        out += time("local port", exact, exactTime)
        out += time("address", guessed + unsure, guessTime)
        out.append("First address-only answer checked against the local port: \(right) right, \(wrong) wrong of \(checked)")
        out.append("This app's own test connections: \(own)")
        if own > 0 {
            out.append("  local port: \(ownExactRight) right, \(ownExactWrong) wrong")
            out.append("  address only: \(ownGuessRight) right, \(ownGuessWrong) wrong, \(ownUnsure) several apps")
        }
        out.append("Apps the filter named:")
        for a in apps {
            out.append("  \(a.name.isEmpty ? "(no name)" : a.name): \(a.notes) notes, \(a.pages) web pages,"
                + " local port in \(a.withLocalPort), address in \(a.withAddress), site name in \(a.withName)")
        }
        return out.joined(separator: "\n")
    }
}
