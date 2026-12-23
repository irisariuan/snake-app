import Foundation

/// Watches the tunnel's packets and the filter's notes, and tells for
/// every new connection which app it could name, how and how soon. It
/// only looks: no packet waits for it.
public final class Observer: @unchecked Sendable {
    private struct Key: Hashable {
        var proto: UInt8
        var localPort: UInt16
        var ip: String
        var port: UInt16
    }

    private struct Open {
        var seen: Seen
    }

    /// How long a note and a connection may lie apart and still belong
    /// together, and how long a connection is watched before it is written.
    static let window: UInt64 = 5_000_000_000
    /// A UDP conversation silent for this long starts anew.
    static let quiet: UInt64 = 60_000_000_000
    private static let most = 4096

    private let resolvers: Set<String>
    private let lock = NSLock()
    private var open: [Key: Open] = [:]
    private var lastUDP: [Key: UInt64] = [:]
    private var notes: [AppNote] = []
    private var names: [String: Set<String>] = [:]

    /// resolvers: the tunnel's own name servers; lookups sent there are
    /// not connections to match.
    public init(resolvers: [String]) { self.resolvers = Set(resolvers) }

    /// A packet an app sent. True when it starts a connection.
    @discardableResult
    public func outgoing(_ data: Data, at time: UInt64) -> Bool {
        guard let p = Packet([UInt8](data)), !resolvers.contains(p.destination) else { return false }
        let key = Key(proto: p.proto, localPort: p.sourcePort, ip: p.destination, port: p.destinationPort)
        lock.lock()
        defer { lock.unlock() }
        if open[key] != nil {
            if open[key]!.seen.firstData == nil, !p.payload.isEmpty { open[key]!.seen.firstData = time }
            if p.proto == Proto.udp { lastUDP[key] = time }
            return false
        }
        if p.proto == Proto.tcp {
            guard p.opens else { return false }
        } else {
            let last = lastUDP.updateValue(time, forKey: key)
            if let last, time < last + Self.quiet { return false }
        }
        guard open.count < Self.most else { return false }
        var seen = Seen(proto: p.proto, localPort: p.sourcePort, ip: p.destination, port: p.destinationPort,
                        firstPacket: time, firstData: p.payload.isEmpty ? nil : time)
        for n in notes { Self.fit(n, &seen, names, time) }
        open[key] = Open(seen: seen)
        return true
    }

    /// A packet for an app: name servers' answers tell which address a
    /// name in a note stands for.
    public func incoming(_ data: Data) {
        // Only UDP from a name server's port is worth reading further.
        let b = [UInt8](data)
        guard let p = Packet(b), p.proto == Proto.udp, p.sourcePort == 53, resolvers.contains(p.source),
              let answer = NameAnswer.read(Array(b[p.payload])) else { return }
        lock.lock()
        defer { lock.unlock() }
        if names.count > Self.most { names.removeAll() }
        for a in answer.addresses { names[a, default: []].formUnion(answer.names) }
    }

    /// A note of the filter's helper or of the test app, read at `time`.
    public func add(_ note: AppNote, at time: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        notes.append(note)
        for key in Array(open.keys) { Self.fit(note, &open[key]!.seen, names, time) }
    }

    /// The connections watched for long enough. all: also the others
    /// (the tunnel stops).
    public func finished(at time: UInt64, all: Bool = false) -> [Seen] {
        lock.lock()
        defer { lock.unlock() }
        var out: [Seen] = []
        for (key, o) in open where all || time >= o.seen.firstPacket + Self.window {
            out.append(o.seen)
            open[key] = nil
        }
        notes.removeAll { $0.time + Self.window < time }
        lastUDP = lastUDP.filter { time < $0.value + Self.quiet }
        return out.sorted { $0.firstPacket < $1.firstPacket }
    }

    private static func fit(_ n: AppNote, _ s: inout Seen, _ names: [String: Set<String>], _ time: UInt64) {
        guard n.proto == 0 || n.proto == s.proto else { return }
        let apart = n.time > s.firstPacket ? n.time - s.firstPacket : s.firstPacket - n.time
        guard apart <= window else { return }
        if let port = n.port, port != s.port { return }
        let sameAddress = n.ip == s.ip
        let sameName = n.host.map { names[s.ip]?.contains($0) == true } ?? false
        if let local = n.localPort, local == s.localPort, sameAddress || n.ip == nil {
            if n.stage == .truth {
                s.truth = n.app
                return
            }
            if s.exact == nil {
                s.exact = n.app
                s.exactAt = time
            }
        }
        guard n.stage != .truth, sameAddress || sameName else { return }
        if s.guess == nil {
            s.guess = n.app
            s.guessAt = time
        }
        if !s.candidates.contains(n.app) { s.candidates.append(n.app) }
    }
}
