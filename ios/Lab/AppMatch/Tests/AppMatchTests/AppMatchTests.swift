import Foundation
import Testing
@testable import AppMatch

private let dns = "198.18.0.2"

private func address(_ s: String) -> [UInt8] {
    var b = [UInt8](repeating: 0, count: 16)
    if inet_pton(AF_INET, s, &b) == 1 { return Array(b[0..<4]) }
    _ = inet_pton(AF_INET6, s, &b)
    return b
}

/// One list of the parts (a long chain of + is too much for the compiler).
private func bytes(_ parts: [UInt8]...) -> [UInt8] { Array(parts.joined()) }

private func two(_ n: Int) -> [UInt8] { [UInt8(n >> 8), UInt8(n & 255)] }

/// A TCP or UDP packet, IPv4 or IPv6 by its addresses.
private func packet(_ proto: UInt8, _ from: String, _ sport: Int, _ to: String, _ dport: Int,
                    syn: Bool = false, _ payload: [UInt8] = []) -> Data {
    var l4 = two(sport) + two(dport)
    if proto == Proto.tcp {
        l4 += [0, 0, 0, 0, 0, 0, 0, 0, 0x50, syn ? 0x02 : 0x18, 0, 0, 0, 0, 0, 0]
    } else {
        l4 += two(8 + payload.count) + [0, 0]
    }
    l4 += payload
    let a = address(from), b = address(to)
    if a.count == 4 {
        return Data(bytes([0x45, 0], two(20 + l4.count), [0, 0, 0, 0, 64, proto, 0, 0], a, b, l4))
    }
    return Data(bytes([0x60, 0, 0, 0], two(l4.count), [proto, 64], a, b, l4))
}

private func label(_ name: String) -> [UInt8] {
    name.split(separator: ".").flatMap { [UInt8($0.utf8.count)] + Array($0.utf8) } + [0]
}

/// The answer "asked is an alias of alias, which has this address".
private func answer(_ asked: String, alias: String, _ ip: String) -> [UInt8] {
    let a = address(ip), al = label(alias)
    return bytes([0, 1, 0x81, 0x80], two(1), two(2), [0, 0, 0, 0], label(asked), two(1), two(1),
                 [0xc0, 12], two(5), two(1), [0, 0, 0, 9], two(al.count), al,
                 label(alias), two(a.count == 4 ? 1 : 28), two(1), [0, 0, 0, 9], two(a.count), a)
}

private let ms: UInt64 = 1_000_000
private let start: UInt64 = 100_000_000_000

@Test func localPortIsExact() {
    let o = Observer(resolvers: [dns])
    let isNew = o.outgoing(packet(Proto.tcp, "198.18.0.1", 5000, "17.0.0.1", 443, syn: true), at: start)
    #expect(isNew)
    // The same packet sent again is not another connection.
    let again = o.outgoing(packet(Proto.tcp, "198.18.0.1", 5000, "17.0.0.1", 443, syn: true), at: start + ms)
    #expect(!again)
    o.add(AppNote(time: start + 2 * ms, stage: .asked, app: "a", proto: Proto.tcp, ip: "17.0.0.1", port: 443, localPort: 5001), at: start + 3 * ms)
    o.add(AppNote(time: start + 2 * ms, stage: .asked, app: "b", proto: Proto.tcp, ip: "17.0.0.1", port: 443, localPort: 5000), at: start + 4 * ms)
    o.outgoing(packet(Proto.tcp, "198.18.0.1", 5000, "17.0.0.1", 443, [1]), at: start + 5 * ms)
    #expect(o.finished(at: start + 10 * ms).isEmpty)
    let s = o.finished(at: start + 5000 * ms)
    #expect(s.count == 1)
    #expect(s.first?.exact == "b")
    #expect(s.first?.exactAt == start + 4 * ms)
    #expect(s.first?.firstData == start + 5 * ms)
    // By address alone it took the first one, which is wrong here.
    #expect(s.first?.guess == "a")
    #expect(s.first?.candidates == ["a", "b"])

    let r = Report(notes: [], seen: s, ownApp: ".lab")
    #expect(r.exact == 1 && r.unsure == 1 && r.wrong == 1 && r.right == 0)
    #expect(r.exactTime.beforePacket == 0 && r.exactTime.beforeData == 1)
    #expect(r.exactTime.middle == 4)
}

@Test func namesMatchThroughAliases() {
    for (me, ip, server) in [("198.18.0.1", "17.0.0.9", dns), ("fd53:6e61:6b65::1", "2001:db8::9", "fd53:6e61:6b65::2")] {
        let o = Observer(resolvers: [server])
        // The lookup itself is no connection.
        let lookup = o.outgoing(packet(Proto.udp, me, 4000, server, 53, [1]), at: start)
        #expect(!lookup)
        o.incoming(packet(Proto.udp, server, 53, me, 4000, answer("www.example.com", alias: "edge.example.net", ip)))
        // The note is there before the connection's first packet.
        o.add(AppNote(time: start, stage: .report, app: "mail", proto: Proto.tcp, host: "WWW.example.com.", port: 443), at: start)
        o.add(AppNote(time: start, stage: .report, app: "other", proto: Proto.tcp, host: "example.org", port: 443), at: start)
        o.add(AppNote(time: start, stage: .report, app: "udp", proto: Proto.udp, host: "www.example.com", port: 443), at: start)
        o.outgoing(packet(Proto.tcp, me, 5000, ip, 443, syn: true), at: start + ms)
        let s = o.finished(at: start, all: true)
        #expect(s.count == 1)
        #expect(s.first?.guess == "mail")
        #expect(s.first?.candidates == ["mail"])
        #expect(s.first?.exact == nil)
        #expect(Report(notes: [], seen: s, ownApp: "x").guessTime.beforePacket == 1)
    }
}

@Test func oldNotesDoNotCount() {
    let o = Observer(resolvers: [])
    o.add(AppNote(time: start, stage: .report, app: "old", proto: Proto.udp, ip: "9.9.9.9", port: 443), at: start)
    o.outgoing(packet(Proto.udp, "198.18.0.1", 1, "9.9.9.9", 443, [1]), at: start + 6000 * ms)
    let s = o.finished(at: start, all: true)
    #expect(s.first?.guess == nil)
    #expect(s.first?.firstData == start + 6000 * ms)
    // The conversation goes on: not a new one until it was quiet.
    let more = o.outgoing(packet(Proto.udp, "198.18.0.1", 1, "9.9.9.9", 443, [1]), at: start + 9000 * ms)
    #expect(!more)
    let later = o.outgoing(packet(Proto.udp, "198.18.0.1", 1, "9.9.9.9", 443, [1]), at: start + 70_000 * ms)
    #expect(later)
}

@Test func ownConnectionsAreTheTruth() {
    let o = Observer(resolvers: [])
    for port in 1...3 { o.outgoing(packet(Proto.tcp, "198.18.0.1", port, "17.0.0.1", 443, syn: true), at: start) }
    for port in 1...3 {
        o.add(AppNote(time: start, stage: .truth, app: "x.lab", proto: Proto.tcp, localPort: UInt16(port)), at: start)
    }
    var s = o.finished(at: start, all: true)
    #expect(s.allSatisfy { $0.truth == "x.lab" && $0.guess == nil && $0.exact == nil })
    s[0].guess = "TEAM.x.lab"; s[0].candidates = ["TEAM.x.lab"]
    s[1].guess = "safari"; s[1].candidates = ["safari"]
    s[2].guess = "safari"; s[2].candidates = ["safari", "TEAM.x.lab"]
    let r = Report(notes: [], seen: s, ownApp: "x.lab")
    #expect(r.own == 3 && r.ownGuessRight == 1 && r.ownGuessWrong == 1 && r.ownUnsure == 1)
}

@Test func brokenPacketsAreIgnored() {
    let o = Observer(resolvers: [dns])
    let whole = [UInt8](packet(Proto.udp, dns, 53, "198.18.0.1", 4000, answer("a.b", alias: "c.d", "1.2.3.4")))
    for n in 0..<whole.count { o.incoming(Data(whole[0..<n])); o.outgoing(Data(whole[0..<n]), at: start) }
    // A name that points at itself.
    var loop = [UInt8](repeating: 0, count: 12)
    loop[2] = 0x80; loop[5] = 1
    #expect(NameAnswer.read(loop + [0xc0, 12, 0, 1, 0, 1]) == nil)
    for i in 0..<whole.count { var b = whole; b[i] = 0xff; o.incoming(Data(b)); o.outgoing(Data(b), at: start) }
}

@Test func linesArriveWhole() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let reader = try #require(LineReader(url))
    let logs = try [#require(LineLog(url)), #require(LineLog(url))]
    DispatchQueue.concurrentPerform(iterations: 200) { i in
        logs[i % 2].add(AppNote(time: UInt64(i), stage: .asked, app: String(repeating: "x", count: i)))
    }
    let all = reader.more(AppNote.self)
    #expect(all.count == 200)
    #expect(all.allSatisfy { $0.app.count == Int($0.time) })
    // Half a line waits for its end.
    let half = try FileHandle(forWritingTo: url)
    try half.seekToEnd()
    let line = try JSONEncoder().encode(AppNote(time: 7, stage: .report, app: "y"))
    try half.write(contentsOf: line.prefix(10))
    #expect(reader.more(AppNote.self).isEmpty)
    try half.write(contentsOf: line.dropFirst(10) + [10])
    #expect(reader.more(AppNote.self).map(\.app) == ["y"])
}
