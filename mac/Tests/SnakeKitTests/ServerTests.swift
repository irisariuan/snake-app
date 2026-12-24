import Foundation
import Testing

@testable import SnakeKit

@Suite struct ServerConfigs {
    /// Every field of the helper's answer comes back in a save: one that
    /// is missing would be switched off (config.Server replaces it all).
    @Test func aSaveSendsBackEverythingTheHelperSent() throws {
        let sent = try Data(contentsOf: #require(Bundle.module.url(forResource: "server", withExtension: "json", subdirectory: "Fixtures")))
        let view = try GoTime.decoder().decode(ServerView.self, from: sent)
        let config = try #require(view.config)
        let back = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])
        let was = try #require((JSONSerialization.jsonObject(with: sent) as? [String: Any])?["config"] as? [String: Any])
        for (key, value) in was where !["gateway", "openvpn", "wireguard"].contains(key) {
            #expect((back[key] as? NSObject) == (value as? NSObject), "\(key)")
        }
        for part in ["gateway", "openvpn", "wireguard"] {
            let b = try #require(back[part] as? [String: Any]), w = try #require(was[part] as? [String: Any])
            // These are the helper's own: it keeps them whatever is sent.
            for (key, value) in w where key != "revoked" && key != "last_address" {
                #expect((b[key] as? NSObject) == (value as? NSObject), "\(part).\(key)")
            }
        }
        #expect(view.status.sessions.first?.text == "Connected over Mamba")
        #expect(view.gateway.dns == "198.18.0.2")
        #expect(view.serving.awake)
        #expect(view.wireGuard?.connected.map(\.name) == ["Reader"])
        #expect(config.clients(of: .wireGuard) == [VPNClient(vpn: .wireGuard, key: "PUB", name: "Reader", address: "10.96.0.2")])
        #expect(config.nameTaken("reader"))
    }

    @Test func aHelperWithoutAServerAnswersNull() throws {
        let v = try JSONDecoder().decode(ServerView.self, from: Data(#"{"config":null,"status":{"on":false,"running":false,"sessions":null}}"#.utf8))
        #expect(v.config == nil && v.status.sessions.isEmpty && v.wireGuard == nil)
        // It would start with Mamba and Viper.
        #expect(ServerConfig().protocols.map(\.portText) == ["UDP 7443", "UDP 4443"])
    }

    @Test func words() {
        #expect(ServerView.state(on: true, statusOn: false, running: false, error: nil) == "Starting…")
        #expect(ServerView.state(on: true, statusOn: true, running: false, error: "port in use") == "Port in use")
        #expect(ServerView.state(on: false, statusOn: true, running: true, error: nil) == "Off")
        #expect(VPNProfile(vpn: .openVPN, name: "../a:b", profile: "").fileName == "-a-b.ovpn")
        #expect(VPNProfile(vpn: .openVPN, name: " . ", profile: "").fileName == "client.ovpn")
        // As snake-core's tunnelName.
        for (name, file) in ["Tab": "Tab", "Old TV": "Old-TV", "Johns-Android-Phone": "Johns-Android-P", "Müller": "M-ller",
                             "電視": "client", "..a/b": "a-b", "Living room TV 2": "Living-room-TV"] {
            #expect(VPNProfile(vpn: .wireGuard, name: name, profile: "").fileName == file + ".conf")
        }
    }

    @Test func aProfileFileIsItsOwnersOnly() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "snake-\(UUID().uuidString).ovpn")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(FileManager.default.createFile(atPath: url.path, contents: Data("a longer text from before".utf8), attributes: [.posixPermissions: 0o644]))
        try VPNProfile(vpn: .openVPN, name: "a", profile: "key").write(to: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == "key")
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
    }

    @Test func namesAreOneSet() {
        var c = ServerConfig()
        c.gateway.devices = [GatewayDevice(name: "TV", address: "192.168.1.5")]
        #expect(c.nameTaken(" tv "))
        #expect(!c.nameTaken("Phone"))
    }

    @Test func pairingStates() throws {
        let d = JSONDecoder()
        let p = try d.decode(ServerPairing.self, from: Data(#"{"id":"a","state":"icons","icons":[{"n":3,"name":"Sidewinder"}],"nearby":true,"until":1766300000000}"#.utf8))
        #expect(p.state == .icons && p.icons.count == 1 && p.nearby)
        #expect(try d.decode(ServerPairing.self, from: Data(#"{"id":"a","state":"new","nearby":false}"#.utf8)).state == .failed)
        #expect(p.enter.isEmpty && p.older == nil && !p.olderRefused)
        let new = try d.decode(ServerPairing.self, from: Data(#"{"id":"a","state":"waiting","enter":[{"n":3,"color":2,"name":"Green Sidewinder"}],"older":{"from":"10.0.0.9","icons":[{"n":0,"name":"Fork"}]},"older_refused":true,"older_again":true,"nearby":true}"#.utf8))
        #expect(new.enter == [.init(n: 3, color: 2, name: "Green Sidewinder")] && new.olderRefused && new.olderAgain)
        #expect(new.older == .init(from: "10.0.0.9", icons: [.init(n: 0, name: "Fork")]))
    }

    @Test func deviceCodes() async throws {
        let pin = "sha256:" + Data(repeating: 7, count: 32).base64EncodedString().dropLast()
        func code(_ json: String) -> String {
            Snakey.devicePrefix + Data(json.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let full = code(#"{"v":1,"name":"Phone??>","pin":"\#(pin)","mamba_key":"k"}"#)
        #expect(Snakey.device(in: "Here: \(full.prefix(30))\n\(full.dropFirst(30)) ") == ServerDevice(name: "Phone??>", pin: pin, mambaKey: "k"))
        #expect(Snakey.device(in: pin) == ServerDevice(name: "", pin: pin))
        #expect(Snakey.device(in: code(#"{"v":2,"pin":"\#(pin)"}"#)) == nil)
        #expect(Snakey.device(in: code(#"{"v":1,"pin":"sha256:short"}"#)) == nil)
        #expect(Snakey.device(in: "snakey-invite:abc") == nil)
        // The code a tunnel shows is one the other side reads.
        let tunnel = Tunnel(id: "t", name: "T", type: TunnelType.snakey, conf: #"{"name":"Ann's Mac??>","pin":"\#(pin)","krait":{"pub":"k="}}"#)
        let shown = try #require(tunnel.snakeyDeviceCode)
        #expect(!shown.contains { "+/= ".contains($0) })
        #expect(Snakey.device(in: shown) == ServerDevice(name: "Ann's Mac??>", pin: pin, mambaKey: "k="))
        #expect(Snakey.device(in: Snakey.deviceCode(name: "", pin: pin, mambaKey: nil) ?? "") == ServerDevice(name: "", pin: pin))
        #expect(Snakey.deviceCode(name: "a", pin: "sha256:short", mambaKey: nil) == nil)
        // The demo's tunnels show theirs too.
        #expect(try await DemoHelper().config().tunnels.filter { $0.type == TunnelType.snakey }.allSatisfy { $0.snakeyDeviceCode != nil })
    }
}

@Suite struct ServerForms {
    @Test func untouchedFormChangesNothing() throws {
        var c = ServerConfig()
        c.on = true
        c.cert = "x"
        c.port = 4443
        c.mambaPort = 7443
        c.congestion = "none"
        c.routes = ["192.168.1.0/24", "10.0.0.0/8"]
        var after = c
        ServerSettings(c).apply(to: &after)
        #expect(after == c)
        #expect(ServerSettings(c).problem == nil)
    }

    @Test func aNewServersFormShowsItsDefaults() {
        var c = ServerConfig()
        let s = ServerSettings(c)
        #expect(s.mamba && s.viper && !s.cobra && !s.boa && s.problem == nil)
        s.apply(to: &c)
        #expect(c.port == 4443 && c.mambaPort == 7443 && c.cobraPort == 0)
    }

    /// The port of a server that is off is free for another one.
    @Test func portsOfServersThatAreOff() {
        var c = ServerConfig()
        c.wireGuard.port = ServerOpenVPN.defaultPort
        c.mambaPort = ServerOpenVPN.defaultPort
        #expect(ServerSettings(c).problem == nil)
        c.wireGuard.on = true
        #expect(ServerSettings(c).problem == nil)
        c.on = true
        #expect(ServerSettings(c).problem == "Mamba already uses UDP port 1194. Give WireGuard another.")
        c.on = false
        c.openVPN.on = true
        #expect(ServerSettings(c).problem == "OpenVPN already uses UDP port 1194. Give WireGuard another.")
        c.wireGuard.on = false
        c.on = true
        #expect(ServerSettings(c).problem == "Mamba already uses UDP port 1194. Give OpenVPN another.")
    }

    @Test func problems() {
        var s = ServerSettings(ServerConfig())
        s.port = "7443"
        #expect(s.problem == "Mamba already uses UDP port 7443. Give Viper another.")
        s.viper = false
        s.boa = true // TCP: no clash with Mamba
        #expect(s.problem == nil)
        s.cobra = true
        #expect(s.problem == "Boa already uses TCP port 7443. Give Cobra another.")
        s.cobraPort = "7445"
        #expect(s.problem == "Pairing already uses TCP port 7445. Give Cobra another.")
        s.cobraPort = "+5"
        #expect(s.problem == "Cobra needs a port from 1 to 65535.")
        s.cobra = false
        s.mtu = "9000"
        #expect(s.problem?.contains("576") == true)
        s.mtu = ""
        s.host = "home.example.org:7443"
        #expect(s.problem != nil)
        s.host = "2001:db8::1"
        #expect(s.problem == nil)
        s.mamba = false
        s.boa = false
        #expect(s.problem == "Turn on at least one protocol.")
    }

    /// Krait alone: no host, no port, but a meeting point.
    @Test func krait() {
        var c = ServerConfig()
        var s = ServerSettings(c)
        #expect(!s.krait)
        s.mamba = false
        s.viper = false
        s.krait = true
        #expect(s.problem == "Krait needs a meeting point. Enter its address, such as https://meet.example.org.")
        for bad in ["meet.example.org", "https://", "https://a b", "ftp://meet.example.org"] {
            s.kraitMeet = bad
            #expect(s.problem?.contains("whole address") == true)
        }
        s.kraitMeet = " https://meet.example.org "
        s.kraitSTUN = "stun.example.org:3478, "
        #expect(s.problem == nil)
        s.apply(to: &c)
        #expect(c.krait && c.kraitMeet == "https://meet.example.org" && c.kraitSTUN == ["stun.example.org:3478"])
        #expect(!c.isNew && c.protocols == [ServerProtocol(kind: .krait, port: nil)])
        #expect(c.portsNote(here: "this Mac").contains("no port"))
        c.mambaPort = 7443
        #expect(c.portsNote(here: "this Mac").contains("router: UDP 7443. Krait"))
        // Switched off, the meeting point is kept for the next time.
        s.krait = false
        s.mamba = true
        s.apply(to: &c)
        #expect(!c.krait && !c.kraitMeet.isEmpty)
    }
}

/// A helper for ServerEdits that adds a device by itself (a pairing) and
/// refuses hosts called "bad".
@MainActor
private final class Far {
    struct Refusal: Error { let why: String }
    var config = ServerConfig()
    var screen: ServerView?
    var writes = 0
    /// Saved, but it does not start.
    var portTaken = false
    var down = false
    /// Runs while the helper reads or writes.
    var meanwhile: (() -> Void)?
    /// Counts the setups, as the helper does. nil: an older one.
    var revision: Int?
    private func view() -> ServerView {
        var v = ServerView(config: config)
        v.revision = revision.map { "r\($0)" }
        return v
    }

    lazy var edits = ServerEdits(
        show: { [unowned self] in self.screen = $0 },
        read: { [unowned self] in
            let v = self.view()
            self.meanwhile?()
            await Task.yield()
            if self.down { throw Refusal(why: "down") }
            return v
        },
        write: { [unowned self] c, from in
            self.writes += 1
            await Task.yield()
            if self.down { throw Refusal(why: "down") }
            if let from, from != self.view().revision {
                throw HelperError.refused("the server's settings changed meanwhile: read them again and redo the change")
            }
            if c.host == "bad" { throw Refusal(why: "bad host") }
            self.config = c
            self.revision? += 1
            if self.portTaken { throw Refusal(why: "port in use") }
            return self.view()
        },
        remove: { [unowned self] vpn, name in
            await Task.yield()
            for c in self.config.clients(of: vpn) where c.name == name { self.config.remove(c) }
            return ServerView(config: self.config)
        },
        explain: { ($0 as? Refusal)?.why ?? "\($0)" })
}

@Suite @MainActor struct ServerEditing {
    @Test func aChangeShowsAtOnceAndKeepsWhatTheHelperAdded() async throws {
        let far = Far()
        try await far.edits.refresh()
        // Paired since the app last read.
        far.config.devices = [ServerDevice(name: "Phone", pin: "p")]
        far.edits.add { $0.on = true }
        #expect(far.screen?.config?.on == true && !far.config.on)
        await far.edits.last?.value
        #expect(far.config.on && far.config.devices.count == 1)
        #expect(far.screen?.config == far.config)
        #expect(far.edits.waiting == 0)
    }

    /// A device pairs just after the app has read the setup it changes.
    @Test func aDevicePairedMeanwhileStays() async throws {
        let far = Far()
        far.revision = 1
        try await far.edits.refresh()
        var once = true
        far.meanwhile = {
            guard once else { return }
            once = false
            far.config.devices.append(ServerDevice(name: "Phone", pin: "p"))
            far.revision = 2
        }
        var end: ServerEdits.Outcome?
        far.edits.add({ $0.on = true }, done: { end = $0 })
        await far.edits.last?.value
        #expect(end == .saved && far.writes == 2)
        #expect(far.config.on && far.config.devices.map(\.name) == ["Phone"])
        #expect(far.screen?.config == far.config)
    }

    /// One that never keeps still is told, not asked for ever.
    @Test func aSetupThatKeepsChanging() async throws {
        let far = Far()
        far.revision = 1
        try await far.edits.refresh()
        far.meanwhile = { far.revision? += 1 }
        var end: ServerEdits.Outcome?
        far.edits.add({ $0.on = true }, done: { end = $0 })
        await far.edits.last?.value
        guard case .refused = end else { Issue.record("\(String(describing: end))"); return }
        #expect(far.writes == ServerEdits.tries && far.screen?.config?.on == false)
    }

    @Test func whereASetupGoes() {
        #expect(HelperClient.serverTarget(nil) == "/v1/server")
        #expect(HelperClient.serverTarget("a b-1") == "/v1/server?revision=a%20b%2D1")
    }

    @Test func aRefusalTakesOnlyItsOwnChangeAway() async throws {
        let far = Far()
        try await far.edits.refresh()
        var ends: [ServerEdits.Outcome] = []
        far.edits.add({ $0.host = "bad" }, done: { ends.append($0) })
        far.edits.add({ $0.on = true }, done: { ends.append($0) })
        #expect(far.screen?.config?.host == "bad")
        await far.edits.last?.value
        #expect(ends == [.refused("bad host"), .saved])
        #expect(far.screen?.config?.host == "" && far.screen?.config?.on == true && far.config.on)
    }

    @Test func savedButNotStarted() async throws {
        let far = Far()
        try await far.edits.refresh()
        far.portTaken = true
        var end: ServerEdits.Outcome?
        far.edits.add({ $0.on = true }, done: { end = $0 })
        await far.edits.last?.value
        #expect(end == .trouble("port in use"))
        #expect(far.screen?.config?.on == true)
    }

    @Test func aReadingOlderThanAChangeIsNotShown() async throws {
        let far = Far()
        try await far.edits.refresh()
        var once = true
        far.meanwhile = {
            guard once else { return }
            once = false
            far.edits.add { $0.on = true }
        }
        try await far.edits.refresh()
        #expect(far.screen?.config?.on == true)
        await far.edits.last?.value
        #expect(far.screen?.config?.on == true && far.writes == 1)
    }

    @Test func aHelperThatWentAway() async throws {
        let far = Far()
        try await far.edits.refresh()
        far.down = true
        var end: ServerEdits.Outcome?
        far.edits.add({ $0.on = true }, done: { end = $0 })
        await far.edits.last?.value
        #expect(end == .unknown("down"))
        #expect(far.screen?.config?.on == false)
        await #expect(throws: Far.Refusal.self) { try await far.edits.refresh() }
        #expect(far.screen == nil)
    }

    /// A quit holds the main thread and sends what waits by itself.
    @Test func aQuitSendsWhatWaits() async throws {
        let helper = StrictHelper()
        let edits = helper.edits()
        #expect(edits.saveHeld(until: .now() + 60, helper: helper) == .done)
        edits.add { $0.on = true }
        // The name is free only once the client is gone.
        edits.removeClient(VPNClient(vpn: .openVPN, key: "c1", name: "TV"))
        edits.removeClient(VPNClient(vpn: .wireGuard, key: "c2", name: "Gone"))
        edits.add { $0.gateway.devices = [GatewayDevice(name: "TV", address: "192.168.1.5")] }
        #expect(edits.saveHeld(until: .now() + 60, helper: helper) == .done)
        let has = await helper.config
        #expect(has.on && has.openVPN.clients.isEmpty && has.gateway.devices.map(\.name) == ["TV"])
    }

    /// A device pairs while a quit reads and saves.
    @Test func aQuitKeepsADevicePairedMeanwhile() async throws {
        let helper = StrictHelper()
        await helper.pairAfterRead()
        let edits = helper.edits()
        edits.add { $0.on = true }
        #expect(edits.saveHeld(until: .now() + 60, helper: helper) == .done)
        let has = await helper.config
        #expect(has.on && has.devices.map(\.name) == ["Phone"])
    }

    /// The helper refuses, and cannot be asked what it has: not saved.
    @Test func aQuitTellsARefusalWithoutAReading() async throws {
        let helper = StrictHelper()
        await helper.leaveAfterRead()
        let edits = helper.edits()
        edits.add { $0.host = "bad" }
        #expect(edits.saveHeld(until: .now() + 60, helper: helper) == .refused("bad host"))
    }

    /// The helper fills in what a new server lacks, saves it, and only
    /// then cannot start: that is saved.
    @Test func aQuitKnowsSavedFromRefused() async throws {
        let helper = StrictHelper()
        await helper.takePort()
        let edits = helper.edits()
        edits.add { $0.on = true }
        edits.removeClient(VPNClient(vpn: .openVPN, key: "c1", name: "TV"))
        #expect(edits.saveHeld(until: .now() + 60, helper: helper) == .done)
        #expect(await helper.config.on)
        #expect(await helper.config.openVPN.clients.isEmpty)
        await edits.last?.value
        edits.add { $0.host = "bad" }
        #expect(edits.saveHeld(until: .now() + 60, helper: helper) == .refused("bad host"))
        await helper.goSlow()
        #expect(edits.saveHeld(until: .now() + 0.2, helper: helper) == .unanswered)
    }

    @Test func aCallOfItsOwn() async throws {
        let far = Far()
        far.config.openVPN.clients = [OpenVPNClient(name: "A", cn: "c1", address: "10.99.0.2")]
        try await far.edits.refresh()
        far.edits.removeClient(far.config.clients(of: .openVPN)[0])
        #expect(far.screen?.config?.openVPN.clients.isEmpty == true)
        await far.edits.last?.value
        #expect(far.writes == 0 && far.screen?.config?.openVPN.clients.isEmpty == true)
    }
}

/// A helper that refuses what the real one refuses (daemon/server.go).
private actor StrictHelper: HelperAPI {
    var config: ServerConfig
    private var portTaken = false
    private var slow = false
    private let demo = DemoHelper()

    init() {
        config = ServerConfig()
        config.openVPN.clients = [OpenVPNClient(name: "TV", cn: "c1", address: "10.99.0.2")]
    }

    func takePort() { portTaken = true }
    func goSlow() { slow = true }
    func pairAfterRead() { pairs = true }
    func leaveAfterRead() { readings = 1 }
    /// Readings answered before it goes away (nil: it stays).
    private var readings: Int?
    private var pairs = false
    private var revision = 1

    @MainActor func edits() -> ServerEdits {
        ServerEdits(show: { _ in }, read: { try await self.server() }, write: { try await self.setServer($0, revision: $1) },
                    remove: { try await self.removeVPNClient($0, name: $1) }, explain: { $0.localizedDescription })
    }

    func server() async throws -> ServerView {
        if slow { try await Task.sleep(for: .seconds(1)) }
        if let left = readings {
            guard left > 0 else { throw HelperError.notRunning("gone") }
            readings = left - 1
        }
        let v = view()
        if pairs {
            pairs = false
            config.devices.append(ServerDevice(name: "Phone", pin: "p"))
            revision += 1
        }
        return v
    }

    private func view() -> ServerView {
        var v = ServerView(config: config)
        v.revision = "r\(revision)"
        return v
    }

    func setServer(_ new: ServerConfig, revision from: String?) async throws -> ServerView {
        guard from == "r\(revision)" else {
            throw HelperError.refused("the server's settings changed meanwhile: read them again and redo the change")
        }
        var c = new
        c.openVPN.clients = config.openVPN.clients
        if c.host == "bad" { throw HelperError.refused("bad host") }
        guard Set(c.deviceNames).count == c.deviceNames.count else { throw HelperError.refused("a device is already called so") }
        if c.on, c.cert.isEmpty {
            c.cert = "new"
            c.port = 4443
        }
        config = c
        revision += 1
        if portTaken { throw HelperError.refused("port in use") }
        return view()
    }

    func removeVPNClient(_ vpn: ServerVPN, name: String) async throws -> ServerView {
        guard let client = config.clients(of: vpn).first(where: { $0.name == name }) else {
            throw HelperError.refused("no client is called \"\(name)\"")
        }
        config.remove(client)
        revision += 1
        return view()
    }

    func status() async throws -> HelperStatus { try await demo.status() }
    func config() async throws -> ClientConfig { ClientConfig() }
    func setConfig(_ config: ClientConfig) async throws -> HelperStatus { try await demo.status() }
    func records() async throws -> [FlowRecord] { [] }
    func test(appPath: String, name: String, address: String) async throws -> Verdict {
        try await demo.test(appPath: appPath, name: name, address: address)
    }
    func checkHome() async throws -> HelperStatus { try await demo.status() }
    func importSnakey(invite: String, deviceName: String) async throws -> SnakeyImport {
        try await demo.importSnakey(invite: invite, deviceName: deviceName)
    }
}
