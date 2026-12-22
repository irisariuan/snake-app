import Foundation
import NetworkExtension
import Testing
@testable import SnakeMobile

@Test func messagesSurviveTheTrip() throws {
    let q = CoreRequest(method: "PUT", path: "/v1/config", body: Data(#"{"version":1}"#.utf8))
    #expect(CoreRequest.decode(q.encoded()) == q)
    let r = CoreReply(status: 200, body: Data([0, 255, 10]))
    #expect(CoreReply.decode(r.encoded()) == r)
    #expect(CoreRequest.decode(Data("junk".utf8)) == nil)
    let bad = CoreReply.failure(400, "no tunnel chosen")
    #expect(try JSONDecoder().decode([String: String].self, from: bad.body) == ["error": "no tunnel chosen"])
}

@Test func fileCoreKeepsTheConfiguration() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let helper = TransportHelper(transport: FileCore(directory: dir))

    #expect(try await helper.config() == ClientConfig())
    var c = ClientConfig()
    _ = c.addTunnel(fileName: "Tokyo.conf", text: "[Interface]\n")
    var p = c.newPolicy()
    p.name = "Work"
    p.tunnels = ["tokyo"]
    p.domains = ["example.org"]
    c.policies = [p]
    let status = try await helper.setConfig(c)
    #expect(status.tunnels.map(\.id) == ["tokyo"])
    #expect(status.tunnels.first?.running == false)
    #expect(try await helper.config() == c)
    #expect(try await helper.records().isEmpty)
    await #expect(throws: HelperError.self) {
        _ = try await helper.test(appPath: "", name: "example.org", address: "")
    }
}

@Test func resolversLeaveOutTheTunnelsOwn() {
    #expect(SystemResolvers.usable(system: ["198.18.0.2", "192.168.1.1"], fallback: ["1.1.1.1"]) == ["192.168.1.1"])
    #expect(SystemResolvers.usable(system: ["198.18.0.2", "FD53:6E61:6B65::2"], fallback: ["1.1.1.1"]) == ["1.1.1.1"])
    #expect(SystemResolvers.usable(system: [], fallback: []) == [])
    // Whatever the machine that runs the test uses, the call must not crash.
    _ = SystemResolvers.read()
}

@Test func fallbackResolversAreAddresses() {
    #expect(FallbackResolvers.parse("1.1.1.1, 2606:4700:4700::1111") == ["1.1.1.1", "2606:4700:4700::1111"])
    #expect(FallbackResolvers.parse("") == [])
    #expect(FallbackResolvers.parse("one.one.one.one") == nil)
}

@Test func tunnelSettingsRouteEverythingIn() {
    let s = TunnelSettings.make()
    #expect(s.ipv4Settings?.addresses == ["198.18.0.1"])
    #expect(s.ipv4Settings?.includedRoutes?.count == 1)
    #expect(s.ipv6Settings?.includedRoutes?.count == 1)
    #expect(s.dnsSettings?.servers == ["198.18.0.2", "fd53:6e61:6b65::2"])
    #expect(s.dnsSettings?.matchDomains == [""])
    #expect(TunnelSettings.family(of: Data([0x45, 0])) == AF_INET)
    #expect(TunnelSettings.family(of: Data([0x60, 0])) == AF_INET6)
}

/// 1, Work [2, 3], 4.
private func listConfig() -> ClientConfig {
    var c = ClientConfig()
    c.policies = (1...4).map { Policy(id: $0, name: "P\($0)") }
    c.policies[1].folder = "Work"
    c.policies[2].folder = "Work"
    c.folders = [Folder(name: "Work")]
    return c
}

private func order(_ c: ClientConfig) -> [Int] { c.policies.map(\.id) }

@Test func listMovePastAFolder() {
    var c = listConfig()
    // Rows: 1, Work, 2, 3, 4. Policy 1 into the gap in front of 4: after Work.
    let r1 = c.listMove(from: 0, to: 4, closed: [])
    #expect(r1)
    #expect(order(c) == [2, 3, 1, 4])
    #expect(c.policies[2].folder == nil)
}

@Test func listMoveUnderAFolderHeaderGoesIn() {
    var c = listConfig()
    // Policy 4 right under Work's header: Work's first row.
    let r2 = c.listMove(from: 4, to: 2, closed: [])
    #expect(r2)
    #expect(order(c) == [1, 4, 2, 3])
    #expect(c.policies[1].folder == "Work")
}

@Test func listMoveBackInPlaceChangesNothing() {
    var c = listConfig()
    let r3 = c.listMove(from: 0, to: 1, closed: [])
    #expect(!r3)
    let r4 = c.listMove(from: 2, to: 2, closed: [])
    #expect(!r4)
    #expect(c == listConfig())
}

@Test func listMoveFolderAsOneBlock() {
    var c = listConfig()
    let r5 = c.listMove(from: 1, to: 5, closed: [])
    #expect(r5)
    #expect(order(c) == [1, 4, 2, 3])
    #expect(c.policies.filter { $0.folder == "Work" }.map(\.id) == [2, 3])
    // Into its own rows: refused.
    var d = listConfig()
    let r6 = d.listMove(from: 1, to: 3, closed: [])
    #expect(!r6)
    #expect(d == listConfig())
}

@Test func listMoveWithAClosedFolder() {
    var c = listConfig()
    // Rows: 1, Work (closed), 4. Policy 4 in front of Work.
    #expect(c.listRows(closed: ["Work"]).count == 3)
    let r7 = c.listMove(from: 2, to: 1, closed: ["Work"])
    #expect(r7)
    #expect(order(c) == [1, 4, 2, 3])
    #expect(c.policies[1].folder == nil)
}

@Test func moveToTheEndOfAFolder() {
    var c = listConfig()
    let r8 = c.move(.policy(1), toEndOf: "Work")
    #expect(r8)
    #expect(order(c) == [2, 3, 1, 4])
    #expect(c.policies[2].folder == "Work")
    c.folders.append(Folder(name: "Inner"))
    let r9 = c.move(.folder("Inner"), toEndOf: "Work")
    #expect(r9)
    #expect(c.folders.first { $0.name == "Inner" }?.parent == "Work")
    #expect(c.folders(for: .folder("Work")).isEmpty)
    #expect(c.folders(for: .policy(4)) == ["Work", "Inner"])
}

/// Writes down the calls and answers them all the same way.
private actor Recorder: CoreTransport {
    var calls: [(request: CoreRequest, timeout: Int)] = []
    let reply: CoreReply
    init(_ status: Int, _ body: String) { reply = CoreReply(status: status, body: Data(body.utf8)) }
    func call(_ request: CoreRequest, timeout: Int) async throws -> CoreReply {
        calls.append((request, timeout))
        return reply
    }
}

@Test func callsForAnotherComputerNameIt() async throws {
    let core = Recorder(200, "[]")
    let here = TransportHelper(transport: core)
    let there = try #require(here.remote("a/b"))
    _ = try await here.computers()
    _ = try await there.policies()
    _ = try await there.setPolicy(3, on: true)
    let calls = await core.calls
    #expect(calls.map(\.request.path) == ["/v1/computers", "/v1/remote/a%2Fb/policies", "/v1/remote/a%2Fb/policies/3"])
    // The computer gets the call's own time, and the core some more.
    #expect(calls[1].timeout == calls[0].timeout + 10)
}

@Test func savesNameTheRevisionTheyWereMadeFrom() async throws {
    let read = Recorder(200, #"{"version":1,"mode":"isolated","revision":"a b"}"#)
    var config = try await #require(TransportHelper(transport: read).remote("x")).config()
    #expect(config.revision == "a b")
    let save = Recorder(200, #"{"version":"1","mode":"isolated","interface":"","stats":{"Direct":0,"Tunnel":0,"Blocked":0,"Failed":0,"DNS":0},"revision":"c"}"#)
    let there = try #require(TransportHelper(transport: save).remote("x"))
    #expect(try await there.setConfig(config).revision == "c")
    #expect(await save.calls.map(\.request.path) == ["/v1/remote/x/config?revision=a%20b"])
    let body = try #require(await save.calls.first?.request.body)
    #expect(!String(decoding: body, as: UTF8.self).contains("revision"))
    // One that would lose what a newer Snake there set is not sent.
    config.newer = true
    await #expect(throws: HelperError.self) { try await there.setConfig(config) }
    #expect(await save.calls.count == 1)
}

@Test func refusalOfAnotherComputerIsItsReason() async throws {
    // "refused" comes beside "error" there.
    let core = Recorder(502, #"{"error":"no such tunnel","refused":true}"#)
    let there = try #require(TransportHelper(transport: core).remote("x"))
    await #expect(throws: HelperError.refused("no such tunnel")) { try await there.restartTunnel(id: "t") }
}
