import Foundation

/// What the matching needs of an IP packet.
struct Packet: Equatable {
    var proto: UInt8
    var source: String
    var sourcePort: UInt16
    var destination: String
    var destinationPort: UInt16
    /// The first packet of a TCP connection.
    var opens = false
    var payload = 0..<0

    /// nil for anything but whole TCP and UDP packets.
    init?(_ b: [UInt8]) {
        guard let first = b.first else { return nil }
        var at: Int
        var end = b.count
        switch first >> 4 {
        case 4:
            at = Int(first & 15) * 4
            guard at >= 20, b.count >= at else { return nil }
            // A later part of a split packet has no ports.
            guard (Int(b[6] & 0x1f) << 8 | Int(b[7])) == 0 else { return nil }
            end = min(end, Self.number(b, 2))
            proto = b[9]
            source = addressText(b[12..<16])
            destination = addressText(b[16..<20])
        case 6:
            guard b.count >= 40 else { return nil }
            end = min(end, 40 + Self.number(b, 4))
            source = addressText(b[8..<24])
            destination = addressText(b[24..<40])
            var next = b[6]
            at = 40
            // Hop-by-hop, routing and destination options.
            while next == 0 || next == 43 || next == 60 {
                guard at + 8 <= end else { return nil }
                next = b[at]
                at += (Int(b[at + 1]) + 1) * 8
            }
            proto = next
        default:
            return nil
        }
        switch proto {
        case Proto.tcp:
            guard at + 20 <= end else { return nil }
            opens = b[at + 13] & 0x12 == 0x02
            let data = at + Int(b[at + 12] >> 4) * 4
            payload = min(data, end)..<end
        case Proto.udp:
            guard at + 8 <= end else { return nil }
            payload = (at + 8)..<end
        default:
            return nil
        }
        sourcePort = UInt16(Self.number(b, at))
        destinationPort = UInt16(Self.number(b, at + 2))
    }

    static func number(_ b: [UInt8], _ at: Int) -> Int { Int(b[at]) << 8 | Int(b[at + 1]) }
}

/// The one way this app writes an address, from its 4 or 16 bytes.
public func addressText<C: Collection>(_ bytes: C) -> String where C.Element == UInt8 {
    let raw = Array(bytes)
    var text = [CChar](repeating: 0, count: 64)
    guard raw.count == 4 || raw.count == 16,
          inet_ntop(raw.count == 4 ? AF_INET : AF_INET6, raw, &text, 64) != nil else { return "" }
    return String(cString: text)
}

/// The addresses in a name server's answer, with every name that leads
/// to them (the asked one and its aliases).
enum NameAnswer {
    static func read(_ b: [UInt8]) -> (names: [String], addresses: [String])? {
        guard b.count >= 12, b[2] & 0x80 != 0 else { return nil }
        let questions = Packet.number(b, 4), answers = Packet.number(b, 6)
        guard questions == 1 else { return nil }
        var at = 12
        guard let asked = name(b, &at), at + 4 <= b.count else { return nil }
        at += 4
        var names = [asked], addresses: [String] = []
        for _ in 0..<answers {
            guard name(b, &at) != nil, at + 10 <= b.count else { break }
            let kind = Packet.number(b, at), length = Packet.number(b, at + 8)
            at += 10
            guard at + length <= b.count else { break }
            if kind == 1 && length == 4 || kind == 28 && length == 16 {
                addresses.append(addressText(b[at..<at + length]))
            } else if kind == 5 {
                var alias = at
                if let n = name(b, &alias) { names.append(n) }
            }
            at += length
        }
        return (names, addresses)
    }

    /// Reads a name and moves `at` behind it; follows at most a few
    /// pointers, so a looping answer ends.
    private static func name(_ b: [UInt8], _ at: inout Int) -> String? {
        var parts: [String] = []
        var p = at, jumps = 0
        while true {
            guard p < b.count else { return nil }
            let n = Int(b[p])
            if n == 0 {
                if jumps == 0 { at = p + 1 }
                return parts.joined(separator: ".").lowercased()
            }
            if n & 0xc0 == 0xc0 {
                guard p + 1 < b.count, jumps < 16 else { return nil }
                if jumps == 0 { at = p + 2 }
                jumps += 1
                p = (n & 0x3f) << 8 | Int(b[p + 1])
                continue
            }
            guard n < 64, p + 1 + n <= b.count, parts.count < 128 else { return nil }
            parts.append(String(decoding: b[(p + 1)...(p + n)], as: UTF8.self))
            p += 1 + n
        }
    }
}
