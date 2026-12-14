import Darwin
import Foundation
import Testing

@testable import SnakeKit

// The fixtures were written by snake-core's own Go types, so these
// tests fail when the two sides stop agreeing on the JSON.
func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

@Suite struct Decoding {
    @Test func status() throws {
        let s = try GoTime.decoder().decode(HelperStatus.self, from: fixture("status"))
        #expect(s.interface == "utun7")
        #expect(s.tunnels.count == 2)
        #expect(s.tunnels[0].running)
        #expect(s.tunnels[0].rx == 1_234_567)
        #expect(s.tunnels[1].error == "OpenVPN tunnels are not supported yet")
        #expect(s.tunnels[1].lastHandshake == nil)
        #expect(s.stats.direct == 3 && s.stats.tunnel == 1 && s.stats.blocked == 2 && s.stats.dns == 2)
        #expect(s.unsupported == ["if:port=443 example.org"])
        let hs = try #require(s.tunnels[0].lastHandshake)
        // 2026-12-12T09:40:01.123456789Z
        #expect(abs(hs.timeIntervalSince1970 - 1_797_068_401.123456789) < 0.001)
    }

    @Test func homeStatus() throws {
        let s = try GoTime.decoder().decode(HelperStatus.self, from: fixture("status-home"))
        let home = try #require(s.home)
        #expect(home.state == HomeStatus.home)
        #expect(home.router == "192.168.50.1")
        #expect(home.fingerprint == "3b6a 27bc ceb6 a42d")
        #expect(home.marking == "tag")
        #expect(home.policies.count == 2)
        #expect(home.policies[1].name == "Work" && home.policies[1].tag == 5)
        #expect(home.policies[1].tunnels == ["wgx2", "wgc1"] && home.policies[1].restricted == true)
        #expect(home.missing == ["Old one"])
        // An older helper says nothing about home; isolated mode says "off".
        let old = try GoTime.decoder().decode(HelperStatus.self, from: fixture("status"))
        #expect(old.home == nil)
        let off = try JSONDecoder().decode(HomeStatus.self, from: Data(#"{"state":"off","policies":[],"checked":"0001-01-01T00:00:00Z"}"#.utf8))
        #expect(off.state == HomeStatus.off && off.policies.isEmpty && off.marking == nil)
    }

    @Test func menuSummary() throws {
        let none = MenuSummary(status: nil)
        #expect(none.symbol == "shield.slash" && none.title == "Helper Not Running" && none.tunnels.isEmpty)
        // The fixture has one tunnel running and one with an error.
        let s = try GoTime.decoder().decode(HelperStatus.self, from: fixture("status"))
        let m = MenuSummary(status: s)
        #expect(m.title == "Isolated" && m.symbol == "exclamationmark.shield")
        #expect(m.tunnels.count == 2 && m.tunnels[1].hasSuffix(": OpenVPN tunnels are not supported yet"))
        var ok = s
        ok.tunnels.removeLast()
        #expect(MenuSummary(status: ok).symbol == "checkmark.shield")
        #expect(MenuSummary(status: ok).tunnels[0].hasSuffix(": Connected"))
        var stopped = s
        stopped.stopped = true
        #expect(MenuSummary(status: stopped).title == "Routing Stopped")
        #expect(MenuSummary(status: stopped).symbol == "shield.slash" && MenuSummary(status: stopped).tunnels.isEmpty)
        #expect(s.stopped == nil)
        let home = try GoTime.decoder().decode(HelperStatus.self, from: fixture("status-home"))
        #expect(MenuSummary(status: home).title == "Connected, at Home")
        #expect(MenuSummary(status: home).symbol == "checkmark.shield")
        // The state the menu bar icon shows.
        #expect(none.state == .noHelper && m.state == .trouble && MenuSummary(status: ok).state == .routing)
        #expect(MenuSummary(status: stopped).state == .off && MenuSummary(status: home).state == .atHome)
        var waiting = ok
        waiting.tunnels[0].lastHandshake = nil
        #expect(MenuSummary(status: waiting).state == .connecting)
        var paused = ok
        paused.paused = PauseStatus()
        #expect(MenuSummary(status: paused).state == .paused && MenuSummary.State.paused.dimmed)
        var restarting = ok
        restarting.tunnels[0].error = "restarting"
        #expect(MenuSummary(status: restarting).state == .connecting && restarting.tunnels[0].isRestarting)
        #expect(MenuSummary(status: restarting).tunnels[0].hasSuffix(": Restarting"))
    }

    @Test func connectedConfig() throws {
        let c = try JSONDecoder().decode(ClientConfig.self, from: fixture("config-connected"))
        #expect(c.mode == Mode.connected)
        #expect(c.router == RouterLink(key: "O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik=", name: "Home"))
        // An older helper's one router moves into the list, group Home.
        var moved = c
        moved.moveOldRouter()
        #expect(moved.router == nil && moved.routers == [RouterLink(key: "O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik=", name: "Home", group: oldRouterGroup)])
        #expect(c.policies[0].routerPolicy == "Tokyo apps" && c.policies[0].tunnels.isEmpty)
        let text = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        #expect(text.contains("\"router_policy\":\"Tokyo apps\""))
        #expect(!text.contains("\"port\""))
    }

    @Test func emptyListsAreNull() throws {
        let s = try GoTime.decoder().decode(HelperStatus.self, from: fixture("status-empty"))
        #expect(s.tunnels.isEmpty && s.unsupported.isEmpty)
        let c = try JSONDecoder().decode(ClientConfig.self, from: fixture("config-empty"))
        #expect(c.mode == "isolated" && c.tunnels.isEmpty && c.policies.isEmpty && c.ruleLists.isEmpty)
        let r = try GoTime.decoder().decode([FlowRecord]?.self, from: fixture("records-empty"))
        #expect(r == nil)
    }

    @Test func configRoundTrip() throws {
        let c = try JSONDecoder().decode(ClientConfig.self, from: fixture("config"))
        #expect(c.policies.count == 2)
        #expect(c.policies[0].kind == .tunnel && c.policies[0].killSwitch == true)
        #expect(c.policies[0].apps == ["/Applications/Safari.app"])
        #expect(c.policies[0].asns == [13335])
        #expect(c.policies[1].kind == .block && !c.policies[1].enabled)
        let again = try JSONDecoder().decode(ClientConfig.self, from: JSONEncoder().encode(c))
        #expect(again == c)
        // Names the helper reads.
        let text = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        #expect(text.contains("\"kill_switch\":true"))
        #expect(text.contains("\"rule_lists\":[]"))
        #expect(!text.contains("\"action\":\"tunnel\""))
    }

    @Test func records() throws {
        let r = try GoTime.decoder().decode([FlowRecord].self, from: fixture("records"))
        #expect(r.count == 2)
        #expect(r[0].app.displayName == "Safari")
        #expect(r[0].verdict.policyName == "Browser" && r[0].via == "home")
        #expect(r[1].app.path == nil && r[1].app.displayName == "")
        #expect(r[1].verdict.matched == false && r[1].error == "timeout")
    }

    @Test func abandonedAttempt() throws {
        let json = #"[{"time":"2026-12-13T13:00:00Z","network":"tcp","app":{},"dst":"203.0.113.9:443","verdict":{"action":"tunnel","matched":true},"via":"tokyo","abandoned":true,"took_ms":1234}]"#
        let r = try GoTime.decoder().decode([FlowRecord].self, from: Data(json.utf8))
        #expect(r.first?.isAbandoned == true)
        #expect(r.first?.error == nil)
        #expect(r.first?.tookText == "1.2 s")
    }

    @Test func times() {
        #expect(GoTime.parse("2026-12-12T09:40:02Z")?.timeIntervalSince1970 == 1_797_068_402)
        #expect(GoTime.parse("2026-12-12T17:40:02.5+08:00")?.timeIntervalSince1970 == 1_797_068_402.5)
        #expect(GoTime.parse("yesterday") == nil)
    }
}

@Suite struct Editing {
    @Test func tunnelIDs() {
        var c = ClientConfig()
        #expect(c.tunnelID(for: "Home Office (WG)") == "home-office-wg")
        #expect(c.tunnelID(for: "東京") == "tunnel")
        let t = c.addTunnel(fileName: "/tmp/Home Office.conf", text: "[Interface]\n")
        #expect(t.id == "home-office" && t.type == "wireguard" && t.name == "Home Office")
        let u = c.addTunnel(fileName: "home office.ovpn", text: "client\n")
        #expect(u.id == "home-office-2" && u.type == "openvpn")
        #expect(c.nextPolicyID == 1)
        let p = c.newPolicy()
        #expect(p.id == 1 && p.killSwitch == true && p.kind == .tunnel)
        #expect(p.leak?.blockDoT == true && p.leak?.blockDoH == true)
        #expect(String(decoding: try! JSONEncoder().encode(p), as: UTF8.self).contains("\"kill_switch\":true"))
    }

    @Test func demoLookup() async throws {
        let records = try await DemoHelper().records()
        #expect(records.first?.isLookup == true)
        #expect(records.first?.answers == ["140.82.112.3"])
        #expect(records.dropFirst().allSatisfy { !$0.isLookup })
    }

    @Test func splitApps() throws {
        let text = "app:/Applications/Safari.app\n!app:name:softwareupdated\n\nexample.com\nasn:13335"
        let split = PolicyRules.splitApps(text)
        #expect(split.apps == "app:/Applications/Safari.app\n!app:name:softwareupdated")
        #expect(split.rest == "example.com\nasn:13335")
        var p = Policy(id: 1, name: "x")
        #expect(PolicyRules.apply(PolicyRules.parse(split.apps + "\n" + split.rest), to: &p))
        #expect(p.apps == ["/Applications/Safari.app"])
        #expect(p.excludeApps == ["name:softwareupdated"])
        #expect(p.domains == ["example.com"])
        #expect(p.asns == [13335])
        // File location rules are app lines too.
        let located = PolicyRules.splitApps("app:folder:/Users/me/Tools\napp:where:/Users/*/Downloads/**\nexample.com")
        #expect(located.apps == "app:folder:/Users/me/Tools\napp:where:/Users/*/Downloads/**")
    }

    @Test func encryptedDNS() throws {
        var c = ClientConfig()
        #expect(c.dotMode == .policy && c.dohMode == .policy && c.canaryOn)
        var json = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        #expect(!json.contains("block_dot") && !json.contains("doh_canary"))
        c.dotMode = .always
        c.dohMode = .never
        c.canaryOn = false
        json = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        #expect(json.contains("\"block_dot\":\"always\"") && json.contains("\"block_doh\":\"never\"") && json.contains("\"doh_canary\":false"))
        let back = try JSONDecoder().decode(ClientConfig.self, from: Data(json.utf8))
        #expect(back.dotMode == .always && back.dohMode == .never && !back.canaryOn)
        #expect(EncryptedDNS.summary(back).contains("DoT blocked for all apps"))
        c.dotMode = .policy
        #expect(c.blockDoT == nil)
    }

    @Test func lines() {
        #expect(Lines.split(" a.example \n\n  b.example\r\n") == ["a.example", "b.example"])
        #expect(Lines.asns("13335, AS15169 as32934") == [13335, 15169, 32934])
        #expect(Lines.asns("13335, cloudflare") == nil)
        #expect(Lines.asns("") == [])
    }

    @Test func startedBy() async throws {
        let records = try await DemoHelper().records()
        let curl = try #require(records.first { $0.app.path == "/usr/bin/curl" })
        #expect(curl.app.parents.count == 2 && curl.app.startedBy == "iTerm")
        // Safari's connections come from a service macOS runs for it.
        let safari = try #require(records.first { $0.app.shownName == "Safari" })
        #expect(safari.app.parents.isEmpty && safari.app.startedBy == nil)
        #expect(safari.app.displayName == "com.apple.WebKit.Networking" && safari.app.worksFor == "Safari")
        #expect(safari.app.shownDetail == "by its helper com.apple.WebKit.Networking")
        #expect(curl.app.shownName == "curl" && curl.app.shownDetail == "started by iTerm")
        #expect(curl.app.owners.isEmpty && curl.app.worksFor == nil)
        // A helper inside the app's own bundle is not "started by" the app.
        let helper = try JSONDecoder().decode(AppInfo.self, from: Data(#"{"path":"/Applications/A.app/Contents/Frameworks/H.app/Contents/MacOS/H","parents":["/Applications/A.app/Contents/MacOS/A"]}"#.utf8))
        #expect(helper.startedBy == nil)
        let tool = try JSONDecoder().decode(AppInfo.self, from: Data(#"{"path":"/usr/bin/git","parents":["/bin/sh"]}"#.utf8))
        #expect(tool.startedBy == "sh")
    }

    @Test func appChildren() {
        let rules = ["/Applications/iTerm.app", "children:name:code", " Children: /usr/bin/make"]
        #expect(!AppRules.allHaveChildren(rules) && !AppRules.allHaveChildren([]))
        let on = AppRules.setChildren(rules, true)
        #expect(on == ["children:/Applications/iTerm.app", "children:name:code", "children:/usr/bin/make"])
        #expect(AppRules.allHaveChildren(on))
        #expect(AppRules.setChildren(on, false) == ["/Applications/iTerm.app", "name:code", "/usr/bin/make"])
    }

    @Test func adminCommand() {
        #expect(AdminCommand.shellQuote("it's") == #"'it'\''s'"#)
        let s = AdminCommand.appleScript(["/Applications/My \"App\".app/Contents/Resources/snaked", "install"])
        #expect(s == #"do shell script "'/Applications/My \"App\".app/Contents/Resources/snaked' 'install'" with administrator privileges"#)
    }
}

/// A unix socket that answers one request with a fixed reply and keeps
/// what it was sent.
final class OneShotServer: @unchecked Sendable {
    let path: String
    private let fd: Int32
    private let lock = NSLock()
    private var got = Data()

    var request: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: got, as: UTF8.self)
    }

    init(reply: String) throws {
        path = "/tmp/snake-test-\(getpid())-\(UInt32.random(in: 0..<UInt32.max)).sock"
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0, listen(fd, 1) == 0 else { throw HelperError.notRunning("test socket") }
        let listener = self.fd
        Thread.detachNewThread { [self] in
            let c = accept(listener, nil, nil)
            guard c >= 0 else { return }
            var buf = [UInt8](repeating: 0, count: 65536)
            var seen = Data()
            // Read the header, then as much body as Content-Length says.
            while true {
                let n = read(c, &buf, buf.count)
                if n <= 0 { break }
                seen.append(contentsOf: buf[0..<n])
                if let end = seen.range(of: Data("\r\n\r\n".utf8)) {
                    let head = String(decoding: seen[..<end.lowerBound], as: UTF8.self).lowercased()
                    var want = 0
                    for line in head.components(separatedBy: "\r\n") where line.hasPrefix("content-length:") {
                        want = Int(line.dropFirst(15).trimmingCharacters(in: .whitespaces)) ?? 0
                    }
                    if seen.count - end.upperBound >= want { break }
                }
            }
            lock.lock()
            got = seen
            lock.unlock()
            let out = Array(reply.utf8)
            _ = write(c, out, out.count)
            close(c)
        }
    }

    deinit {
        close(fd)
        unlink(path)
    }
}

@Suite struct Client {
    @Test func readsStatus() async throws {
        let body = String(decoding: try fixture("status"), as: UTF8.self)
        let server = try OneShotServer(reply: "HTTP/1.0 200 OK\r\nContent-Type: application/json\r\n\r\n" + body)
        let s = try await HelperClient(socketPath: server.path).status()
        #expect(s.tunnels.count == 2)
        #expect(server.request.hasPrefix("GET /v1/status HTTP/1.0\r\n"))
    }

    @Test func sendsConfigAndReportsRefusal() async throws {
        let server = try OneShotServer(
            reply: "HTTP/1.0 400 Bad Request\r\nContent-Type: application/json\r\n\r\n{\"error\":\"policy \\\"Browser\\\": no tunnel chosen\"}\n")
        var c = ClientConfig()
        c.policies = [Policy(id: 1, name: "Browser")]
        await #expect(throws: HelperError.refused("policy \"Browser\": no tunnel chosen")) {
            _ = try await HelperClient(socketPath: server.path).setConfig(c)
        }
        let sent = server.request
        #expect(sent.hasPrefix("PUT /v1/config HTTP/1.0\r\n"))
        #expect(sent.contains("\"name\":\"Browser\""))
        let body = try #require(sent.components(separatedBy: "\r\n\r\n").last)
        #expect(sent.contains("Content-Length: \(body.utf8.count)\r\n"))
    }

    @Test func nullRecordsAreEmpty() async throws {
        let server = try OneShotServer(reply: "HTTP/1.0 200 OK\r\n\r\nnull\n")
        #expect(try await HelperClient(socketPath: server.path).records().isEmpty)
    }

    @Test func missingSocket() async {
        do {
            _ = try await HelperClient(socketPath: "/tmp/snake-no-such.sock").status()
            Issue.record("no error")
        } catch let e as HelperError {
            guard case .notRunning = e else {
                Issue.record("wrong error \(e)")
                return
            }
        } catch {
            Issue.record("wrong error \(error)")
        }
    }

    @Test func demoHelper() async throws {
        let d = DemoHelper()
        let s = try await d.status()
        #expect(s.tunnels.count == 4)
        #expect(try await d.records().count == 5)
        var c = try await d.config()
        c.policies[1].tunnels = []
        await #expect(throws: HelperError.self) { _ = try await d.setConfig(c) }
    }

    @Test func demoHome() async throws {
        let d = DemoHelper()
        var s = try await d.status()
        #expect(s.home?.state == HomeStatus.home && s.home?.marking == "tag")
        #expect(s.home?.policies.map(\.name) == ["Tokyo Apps", "Work"])
        var c = try await d.config()
        // At home a policy needs no tunnel of its own when it names a router policy.
        c.policies[0].tunnels = []
        c.policies[0].atRouters = [c.routers[0].key: Place(action: .routerPolicy, routerPolicy: "Gone")]
        s = try await d.setConfig(c)
        #expect(s.home?.missing == ["Gone"])
        // Without the router a tunnel policy needs a tunnel of its own again.
        c.policies[0].tunnels = ["tokyo"]
        c.routers = []
        s = try await d.setConfig(c)
        #expect(s.home?.state == HomeStatus.found && s.home?.key != nil)
        c.mode = Mode.isolated
        s = try await d.checkHome()
        s = try await d.setConfig(c)
        #expect(s.home?.state == HomeStatus.off)
    }

    @Test func openVPNSignIn() throws {
        var c = ClientConfig()
        let plain = c.addTunnel(fileName: "home.conf", text: "[Interface]\nauth-user-pass\n")
        #expect(!plain.isOpenVPN && !plain.asksForSignIn && !plain.missesSignIn)
        var asks = c.addTunnel(fileName: "Office.ovpn", text: "client\n  auth-user-pass  \nremote vpn.example 1194\n")
        #expect(asks.isOpenVPN && asks.asksForSignIn && asks.missesSignIn)
        asks.username = "alice"
        #expect(asks.missesSignIn)
        asks.password = "secret"
        #expect(!asks.missesSignIn)
        // A profile that names a file for the sign-in, or has none, does not ask.
        let file = c.addTunnel(fileName: "a.ovpn", text: "client\nauth-user-pass login.txt\n")
        #expect(!file.asksForSignIn)
        let certs = c.addTunnel(fileName: "b.ovpn", text: "client\n# auth-user-pass\nauth-nocache\n")
        #expect(!certs.asksForSignIn)
        // The sign-in is written the way the helper reads it.
        let json = String(decoding: try JSONEncoder().encode(asks), as: UTF8.self)
        #expect(json.contains("\"username\":\"alice\"") && json.contains("\"password\":\"secret\""))
        // An older helper does not say whether it has OpenVPN.
        let old = try GoTime.decoder().decode(HelperStatus.self, from: fixture("status"))
        #expect(old.openvpn == nil)
    }
}

@Test func saveWaitsLongerThanTheSlowestTunnel() {
    // snake-core opens tunnels side by side; an OpenVPN tunnel may take
    // up to 30 s before the helper answers a save.
    #expect(HelperClient.saveTimeout > 30)
}

@Suite struct HelperUpdates {
    private func status(build: String?) throws -> HelperStatus {
        var s = try GoTime.decoder().decode(HelperStatus.self, from: fixture("status"))
        s.build = build
        return s
    }

    @Test func buildOfFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("snake-build-\(getpid())")
        try Data("abc".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        // SHA-256("abc"), FIPS 180-2 appendix B.1: the value snake-core's test checks too.
        #expect(HelperUpdate.build(of: file) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(HelperUpdate.build(of: file.appendingPathExtension("missing")) == nil)
    }

    @Test func needed() throws {
        let same = try status(build: "AA11")
        #expect(!HelperUpdate.needed(running: same, bundled: "aa11"))
        #expect(HelperUpdate.needed(running: same, bundled: "bb22"))
        // An older helper says nothing about itself.
        #expect(HelperUpdate.needed(running: try status(build: nil), bundled: "aa11"))
        // No helper running, or an app without a helper inside: nothing to offer.
        #expect(!HelperUpdate.needed(running: nil, bundled: "aa11"))
        #expect(!HelperUpdate.needed(running: same, bundled: nil))
    }
}

@Suite struct SnakeyTunnels {
    @Test func inviteInPastedText() {
        #expect(Snakey.invite(in: "snakey-invite:eyJ2IjoxfQ") == "snakey-invite:eyJ2IjoxfQ")
        // Copied with the words around it, and broken by a mail program.
        #expect(Snakey.invite(in: "Here it is:\n  snakey-invite:eyJ2Ijo\n  xfQ-_ \n") == "snakey-invite:eyJ2IjoxfQ-_")
        #expect(Snakey.invite(in: "snakey-invite:abc. Thanks") == "snakey-invite:abc")
        #expect(Snakey.invite(in: "snakey-invite:") == nil)
        #expect(Snakey.invite(in: "[Interface]\nPrivateKey = x") == nil)
    }

    @Test func tunnelNames() async throws {
        let made = try await DemoHelper().importSnakey(invite: "snakey-invite:eyJ2IjoxfQ", deviceName: "Work Mac")
        var c = ClientConfig()
        let a = c.addSnakey(name: "Tokyo", made: made)
        let b = c.addSnakey(name: " tokyo ", made: made)
        let w = c.addTunnel(fileName: "Tokyo.conf", text: "[Interface]")
        #expect(a.label == "Tokyo (Snakey)" && b.label == "tokyo 2 (Snakey)" && w.label == "Tokyo (WireGuard)")
        #expect(c.tunnelNameTaken("TOKYO", type: TunnelType.snakey))
        #expect(!c.tunnelNameTaken("Tokyo", type: TunnelType.snakey, except: a.id))
        #expect(!c.tunnelNameTaken("Tokyo", type: TunnelType.openVPN))
        #expect(!c.tunnelNameTaken("tokyo 2", type: TunnelType.snakey, except: b.id))
    }

    @Test func tunnelFromInvite() async throws {
        let made = try await DemoHelper().importSnakey(invite: "snakey-invite:eyJ2IjoxfQ", deviceName: "Work Mac")
        var c = ClientConfig()
        let t = c.addSnakey(name: "My Server", made: made)
        #expect(t.id == "my-server" && t.isSnakey && !t.isOpenVPN && t.kindName == "Snakey")
        #expect(c.tunnels == [t])
        #expect(t.snakeyDevice?.name == "Work Mac")
        #expect(t.snakeyDevice?.pin == made.pin)
        #expect(!t.asksForSignIn)
        // What the helper writes (snake-core snakey.Conf): the pin sits beside the keys.
        let real = Tunnel(id: "s", name: "S", type: TunnelType.snakey,
                          conf: #"{"name":"mac","pin":"sha256:ab","cert":"-----BEGIN","key":"k","server_pin":"sha256:cd","transports":["quic","ws"]}"#)
        #expect(real.snakeyDevice?.pin == "sha256:ab")
        #expect(Tunnel(id: "w", name: "W", type: TunnelType.wireGuard, conf: "{}").snakeyDevice == nil)
        #expect(Tunnel(id: "w", name: "W", type: TunnelType.wireGuard, conf: "").kindName == "WireGuard")
    }

    @Test func bbrToggle() throws {
        var t = Tunnel(id: "s", name: "S", type: TunnelType.snakey,
                       conf: #"{"name":"mac","pin":"sha256:ab","quic":{"addr":"a:443","knock_key":"k"},"ws":{"url":"wss://x/y"}}"#)
        #expect(t.snakeyUsesBBR == false)
        let on = t.setSnakeyBBR(true)
        #expect(on && t.snakeyUsesBBR == true)
        #expect(t.conf.contains(#""congestion" : "bbr""#) && t.conf.contains("wss://x/y") && t.snakeyDevice?.pin == "sha256:ab")
        let off = t.setSnakeyBBR(false)
        #expect(off && t.snakeyUsesBBR == false && !t.conf.contains("congestion"))
        // No fast path, or not snakey: nothing to switch.
        var ws = Tunnel(id: "w", name: "W", type: TunnelType.snakey, conf: #"{"ws":{"url":"wss://x"}}"#)
        let switched = ws.setSnakeyBBR(true)
        #expect(ws.snakeyUsesBBR == nil && !switched)
        #expect(Tunnel(id: "g", name: "G", type: TunnelType.wireGuard, conf: "[Interface]").snakeyUsesBBR == nil)
    }

    @Test func snakeyProtocolPicker() throws {
        var t = Tunnel(id: "s", name: "S", type: TunnelType.snakey,
                       conf: #"{"pin":"sha256:ab","quic":{"addr":"a:443","knock_key":"k"},"ws":{"url":"wss://x/y"},"mamba":{"addr":"a:7443","server_key":"s","key":"k","pub":"P"},"transports":["mamba","quic","ws"]}"#)
        #expect(t.snakeyProtocols == [.mamba, .quic, .ws])
        #expect(t.snakeyProtocol == nil && t.snakeyMambaKey == "P")
        #expect(t.setSnakeyProtocol(.ws) && t.snakeyProtocol == .ws)
        #expect(t.conf.contains("wss://x/y") && t.snakeyDevice?.pin == "sha256:ab")
        #expect(t.setSnakeyProtocol(nil) && t.snakeyProtocol == nil && !t.conf.contains("transports"))
        // Snake names written by hand read the same.
        let hand = Tunnel(id: "h", name: "H", type: TunnelType.snakey, conf: #"{"ws":{"url":"x"},"transports":["Boa"]}"#)
        #expect(hand.snakeyProtocol == .ws && hand.snakeyProtocols == [.ws] && hand.snakeyMambaKey == nil)
        #expect(SnakeyProtocol.quic.name == "Viper" && SnakeyProtocol(name: "viper") == .quic)
        #expect(Tunnel(id: "g", name: "G", type: TunnelType.wireGuard, conf: "[Interface]").snakeyProtocols.isEmpty)
        let made = try JSONDecoder().decode(SnakeyImport.self, from: Data(#"{"conf":"{}","pin":"p","mamba_key":"M"}"#.utf8))
        #expect(made.mambaKey == "M")
    }

    @Test func demoRefusesWhatIsNoInvite() async {
        await #expect(throws: HelperError.self) {
            _ = try await DemoHelper().importSnakey(invite: "hello", deviceName: "Mac")
        }
    }

    @Test func statusSaysWhetherTheHelperRunsSnakey() async throws {
        #expect(try await DemoHelper().status().snakey == true)
        // An older helper says nothing.
        #expect(try GoTime.decoder().decode(HelperStatus.self, from: fixture("status-empty")).snakey == nil)
    }
}

@Test func editedProfileIsTidied() {
    #expect(TunnelProfile.tidied("[Interface]\r\nPrivateKey = x\r\n\r\n\n") == "[Interface]\nPrivateKey = x\n")
    #expect(TunnelProfile.tidied("remote \u{201C}vpn.example\u{201D} 1194") == "remote \"vpn.example\" 1194\n")
    #expect(TunnelProfile.tidied("auth\u{2014}user\u{2014}pass") == "auth--user--pass\n")
    #expect(TunnelProfile.tidied("") == "")
    // Nothing else changes: keys and blank lines inside stay as typed.
    let conf = "[Interface]\nPrivateKey = aGVsbG8=\n\n[Peer]\nAllowedIPs = 0.0.0.0/0\n"
    #expect(TunnelProfile.tidied(conf) == conf)
}

@Suite struct SavedRouters {
    @Test func groupsTagsAndChoices() throws {
        var c = ClientConfig()
        c.saveRouter(RouterLink(key: "k1", name: " Flat ", group: " Home ", tags: ["a"]))
        c.saveRouter(RouterLink(key: "k2", name: "", group: "Work"))
        c.saveRouter(RouterLink(key: "k3", group: "Home"))
        c.saveRouter(RouterLink(key: "k4"))
        #expect(c.routers.count == 4 && c.routers[0].name == "Flat" && c.routers[0].group == "Home")
        #expect(c.routers[1].name == nil)
        #expect(c.routerGroups == ["Home", "Work"])
        // Saving the same key again changes it, not a second entry.
        c.saveRouter(RouterLink(key: "k2", name: "Office", group: "Work", tags: ["5 GHz"]))
        #expect(c.routers.count == 4 && c.savedRouter(key: "k2")?.name == "Office")
        c.forgetRouter(key: "k3")
        #expect(c.routers.map(\.key) == ["k1", "k2", "k4"])

        var p = Policy(id: 1, name: "p")
        p.routerPolicy = "Tokyo"
        p.groupPolicies = ["Work": "", "Cafe": "Work VPN"]
        #expect(p.routerPolicy(forGroup: "Home") == "Tokyo")
        #expect(p.routerPolicy(forGroup: "Work") == "")
        #expect(p.routerPolicy(forGroup: "Cafe") == "Work VPN")
        #expect(p.routerPolicy(forGroup: nil) == "Tokyo")
        #expect(p.usesRouter)
        p.routerPolicy = nil
        p.groupPolicies = ["Work": ""]
        #expect(!p.usesRouter)

        // What the helper reads (snake-core config: routers, router_port, router_policies).
        c.policies = [p]
        c.routerPort = 9000
        let text = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        #expect(text.contains(#""router_policies":{"Work":""}"#) && text.contains(#""router_port":9000"#))
        #expect(text.contains(#""tags":["5 GHz"]"#) && text.contains(#""routers":["#))
        let back = try JSONDecoder().decode(ClientConfig.self, from: Data(text.utf8))
        #expect(back.routers == c.routers && back.policies[0].groupPolicies == ["Work": ""])
    }

    @Test func tagsAndFingerprints() {
        #expect(Tags.split(" living room, Wi-Fi 7 ,, living room ") == ["living room", "Wi-Fi 7"])
        #expect(Tags.join(["a", "b"]) == "a, b")
        // The same short form as snake-core router.Fingerprint and the router's page.
        #expect(RouterLink.fingerprint(of: "O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik=") == "3b6a 27bc ceb6 a42d")
        #expect(RouterLink.fingerprint(of: "not base64") == nil)
    }

    @Test func demoKnowsWhichRouterIsHere() async throws {
        let d = DemoHelper()
        let s = try await d.status()
        #expect(s.home?.state == HomeStatus.home && s.home?.name == "Flat" && s.home?.group == "Home")
        let c = try await d.config()
        #expect(c.routerGroups == ["Home", "Work"])
    }

    @Test func demoStopsAndStartsRouting() async throws {
        let demo = DemoHelper()
        let off = try await demo.stopRouting()
        #expect(off.stopped == true)
        let on = try await demo.startRouting()
        #expect(on.stopped == false)
    }

    @Test func appInfoParentPIDs() throws {
        let json = #"{"pid":977,"path":"/usr/bin/curl","parents":["/bin/zsh","/sbin/launchd"],"parent_pids":[901,1]}"#
        let a = try JSONDecoder().decode(AppInfo.self, from: Data(json.utf8))
        #expect(a.pid == 977 && a.parentPIDs == [901, 1])
        let old = try JSONDecoder().decode(AppInfo.self, from: Data(#"{"pid":5,"parent_pids":null}"#.utf8))
        #expect(old.parentPIDs.isEmpty)
        let none = try JSONDecoder().decode(AppInfo.self, from: Data(#"{"pid":5}"#.utf8))
        #expect(none.parentPIDs.isEmpty)
    }

    @Test func linkToolScript() {
        let s = AdminCommand.linkTool("/Applications/Snake.app/Contents/Resources/snake")
        #expect(s.hasPrefix("do shell script \"'/bin/sh' '-c' "))
        #expect(s.contains("ln -sfn '\\\\''/Applications/Snake.app/Contents/Resources/snake'\\\\'' /usr/local/bin/snake"))
        #expect(s.hasSuffix("with administrator privileges"))
        #expect(AdminCommand.unlinkTool().contains("[ -L /usr/local/bin/snake ] && rm /usr/local/bin/snake"))
    }

    @Test func routerChoicesMoveToPolicies() throws {
        var c = ClientConfig()
        c.saveRouter(RouterLink(key: "k1", group: "Home"))
        c.saveRouter(RouterLink(key: "k2", group: "Work"))
        var p = Policy(id: 7, name: "p")
        p.routerPolicy = "Tokyo"
        p.groupPolicies = ["Work": "Office VPN"]
        c.policies = [p]
        c.movePoliciesToRouters()
        #expect(c.policies[0].atRouters?["k1"] == Place(action: .routerPolicy, routerPolicy: "Tokyo"))
        #expect(c.policies[0].atRouters?["k2"]?.routerPolicy == "Office VPN")
        #expect(c.policies[0].routerPolicy == nil && c.policies[0].groupPolicies == nil && c.routerCarries(c.policies[0]))
        // A router's own list (older app) is the latest word, "" leaves it to the router.
        c.routers[0].policies = ["7": ""]
        c.movePoliciesToRouters()
        #expect(c.policies[0].atRouters?["k1"] == nil && c.routers[0].policies == nil)
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        let text = String(decoding: try enc.encode(c), as: UTF8.self)
        #expect(text.contains(#""at_routers":{"k2":{"action":"router_policy","router_policy":"Office VPN"}}"#))
        // The helper writes router lists with string keys (Go map[int]string).
        let back = try JSONDecoder().decode(RouterLink.self, from: Data(#"{"key":"k","policies":{"7":"A"},"offered":["A","B"],"tunnel":"t"}"#.utf8))
        #expect(back.policy(for: 7) == "A" && back.offered == ["A", "B"] && back.tunnel == "t")
    }

    @Test func places() {
        var c = ClientConfig()
        c.saveRouter(RouterLink(key: "H", name: "Home"))
        c.saveRouter(RouterLink(key: "O", name: "Office"))
        var via = Policy(id: 1, name: "hand over")
        via.awayAction = .via
        via.via = "H"
        var plain = Policy(id: 2, name: "plain")
        plain.tunnels = ["t"]
        var placed = Policy(id: 3, name: "placed")
        placed.atRouters = ["H": Place(action: .routerPolicy, routerPolicy: "Tokyo")]
        placed.otherRouters = Place(action: .block)
        #expect(c.place(of: via, at: nil) == Place(action: .via, via: "H"))
        #expect(c.place(of: via, at: "H").kind == .routerDecides)
        #expect(c.place(of: via, at: "O") == Place(action: .via, via: "H"))
        #expect(c.place(of: plain, at: nil).kind == .tunnel)
        #expect(c.place(of: plain, at: "O").kind == .routerDecides)
        #expect(c.place(of: placed, at: "H").routerPolicy == "Tokyo")
        #expect(c.place(of: placed, at: "O").kind == .block)
        var json = String(decoding: try! JSONEncoder().encode(via), as: UTF8.self)
        #expect(json.contains(#""action":"via""#) && json.contains(#""via":"H""#))
        via.awayAction = .direct
        json = String(decoding: try! JSONEncoder().encode(via), as: UTF8.self)
        #expect(!json.contains(#""via""#))
    }

    @Test func settingsLayers() {
        var c = ClientConfig()
        var g = PolicySettings()
        g.tunnels = ["g"]
        g.killSwitch = true
        var gl = Leak()
        gl.blockDoT = true
        gl.dnsServer = "10.0.0.53"
        g.leak = gl
        c.global = g
        var f = Folder(name: "Work")
        f.tunnels = ["f"]
        f.killSwitch = false
        var fl = Leak()
        fl.blockQUIC = true
        f.leak = fl
        c.folders = [f, { var o = Folder(name: "Off"); o.off = true; return o }()]
        let plain = Policy(id: 1, name: "plain")
        var work = Policy(id: 2, name: "work")
        work.folder = "Work"
        var wl = Leak()
        wl.blockDoT = false
        work.leak = wl
        var off = Policy(id: 3, name: "off")
        off.folder = "Off"
        var e = c.effective(plain)
        #expect(e.tunnels == ["g"] && e.killSwitch == true && e.leak?.blockDoT == true && e.leak?.dnsServer == "10.0.0.53")
        e = c.effective(work)
        #expect(e.tunnels == ["f"] && e.killSwitch == false && e.leak?.blockDoT == false && e.leak?.blockQUIC == true)
        #expect(!c.effective(off).enabled)
        // Folders stay together in the list.
        var a = Policy(id: 4, name: "a"); a.folder = "Work"
        c.policies = [work, plain, a, off]
        c.groupFolders()
        #expect(c.policies.map(\.id) == [2, 4, 1, 3])
        #expect(c.folderOrder == ["Work", "Off"])
    }

    @Test func movePolicyPastFolders() {
        var c = ClientConfig()
        var w1 = Policy(id: 1, name: "w1"); w1.folder = "Work"
        var w2 = Policy(id: 2, name: "w2"); w2.folder = "Work"
        let u = Policy(id: 3, name: "u")
        var h = Policy(id: 4, name: "h"); h.folder = "Home"
        c.folders = [Folder(name: "Work"), Folder(name: "Home")]
        c.policies = [w1, w2, u, h]
        // Out of a folder, past it, to the loose policy below.
        c.movePolicy(1, folder: nil, after: 3)
        #expect(c.policies.map(\.id) == [2, 3, 1, 4] && c.policies[2].folder == nil)
        // Into another folder, in front of its first policy.
        c.movePolicy(3, folder: "Home", before: 4)
        #expect(c.policies.map(\.id) == [2, 1, 3, 4] && c.policies[2].folder == "Home")
        // To the end of an empty, new folder.
        c.movePolicy(2, folder: "Games")
        #expect(c.policies.map(\.id) == [1, 3, 4, 2] && c.folders.contains { $0.name == "Games" })
    }

    @Test func demoRestart() async throws {
        let d = DemoHelper()
        let s = try await d.restartTunnel(id: "home")
        #expect(s.tunnels.first { $0.id == "home" }?.isRestarting == true)
        #expect(s.tunnels.first { $0.id == "tokyo" }?.isRestarting == false)
        await #expect(throws: HelperError.self) { try await d.restartTunnel(id: "nope") }
    }

    @Test func demoCopies() async throws {
        let d = DemoHelper()
        let got = try await d.copies()
        #expect(got.router == "Flat" && got.policies.map(\.name) == ["Streaming", "Office Network"])
        let pols = try await d.copyPolicies(names: ["Office Network"])
        #expect(pols.count == 1 && pols[0].awayAction == .via && pols[0].folder == "Flat")
        var c = try await d.config()
        c.addCopies(pols)
        #expect(c.folders.contains { $0.name == "Flat" } && c.policies.last?.name == "Office Network")
    }

    @Test func policyRules() {
        var p = Policy(id: 1, name: "p")
        p.apps = ["/Applications/Safari.app", "name:Chrome*"]
        p.excludeApps = ["name:softwareupdated"]
        p.domains = ["example.com", "!ads.example.com"]
        p.asns = [13335]
        p.cidrs = ["203.0.113.0/24"]
        let text = PolicyRules.text(of: p)
        #expect(text == "app:/Applications/Safari.app\napp:name:Chrome*\n!app:name:softwareupdated\n\nexample.com\n!ads.example.com\n\nasn:13335\n\ncidr:203.0.113.0/24")
        var back = Policy(id: 1, name: "p")
        let lines = PolicyRules.parse(text + "\n# note\n2001:db8::/32\n10.0.0.1")
        #expect(PolicyRules.apply(lines, to: &back))
        #expect(back.apps == p.apps && back.excludeApps == p.excludeApps && back.domains == p.domains)
        #expect(back.asns == [13335] && back.cidrs == ["203.0.113.0/24", "2001:db8::/32", "10.0.0.1"])
        #expect(PolicyRules.summary(lines) == "2 apps · 1 app left out · 2 site rules · 1 network · 3 address ranges")
        let bad = PolicyRules.parse("asn:cloudflare\ncidr:10.0.0.0/33\napp:")
        #expect(PolicyRules.problems(bad).count == 3)
        #expect(!PolicyRules.apply(bad, to: &back))
        #expect(PolicyRules.adding(apps: ["pid:42"], to: "example.com\n") == "example.com\napp:pid:42")
        let swapped = PolicyRules.replacingAppRules(in: "app:a\nsite.example\napp:b", with: ["children:a", "children:b"])
        #expect(swapped == "app:children:a\nsite.example\napp:children:b")
    }

    @Test func leakJSON() throws {
        var l = Leak()
        #expect(l.isEmpty)
        l.blockDoH = true
        l.ipv6 = "block"
        l.dnsServer = "10.64.0.1"
        let text = String(decoding: try JSONEncoder().encode(l), as: UTF8.self)
        #expect(text.contains(#""block_doh":true"#) && text.contains(#""ipv6":"block""#) && text.contains(#""dns_server":"10.64.0.1""#))
    }

    @Test func profiles() throws {
        var c = ClientConfig()
        c.policies = [Policy(id: 1, name: "A"), Policy(id: 2, name: "B")]
        let home = c.addProfile(name: "Home")
        let away = c.addProfile(name: "Away")
        #expect(home.id == 1 && away.id == 2)
        c.setProfiles([home.id, away.id], for: 1)
        c.setProfiles([away.id], for: 2)
        #expect(c.profiles(using: 1) == [1, 2] && c.profiles(using: 2) == [2])
        c.link(router: "k", to: home.id)
        c.link(router: "k", to: away.id)
        #expect(c.profiles[0].routers.isEmpty && c.profiles[1].routers == ["k"])
        c.link(router: "k", to: home.id)
        c.defaultProfile = away.id
        #expect(c.profileAt(router: "k")?.name == "Home" && c.profileAt(router: nil)?.name == "Away")
        c.profilePick = away.id
        #expect(c.profileAt(router: "k")?.name == "Away")
        c.removeProfile(id: away.id)
        #expect(c.profilePick == nil && c.defaultProfile == nil && c.profileAt(router: nil) == nil)
        // The keys the helper reads.
        let text = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        #expect(text.contains(#""profiles""#) && text.contains(#""routers":["k"]"#))
        let back = try JSONDecoder().decode(ClientConfig.self, from: Data(#"{"version":1,"mode":"isolated","profiles":[{"id":3,"name":"X","policies":null}],"default_profile":3,"profile_pick":3}"#.utf8))
        #expect(back.profiles.first?.policies == [] && back.defaultProfile == 3 && back.profilePick == 3)
        let st = try JSONDecoder().decode(ProfileStatus.self, from: Data(#"{"id":3,"name":"X","why":"router"}"#.utf8))
        #expect(st.reason.contains("router"))
    }

    @Test func pause() async throws {
        let demo = DemoHelper()
        var s = try await demo.pause(minutes: 5)
        let until = try #require(s.paused?.until)
        #expect(until.timeIntervalSinceNow > 240 && s.paused?.text.hasPrefix("Paused Until ") == true)
        #expect(MenuSummary(status: s).symbol == "pause.circle")
        s = try await demo.pause(minutes: 0)
        #expect(s.paused != nil && s.paused?.until == nil && s.paused?.text == "Paused Until Resumed")
        s = try await demo.resume()
        #expect(s.paused == nil)
        let st = try GoTime.decoder().decode(PauseStatus.self, from: Data(#"{"until":"2026-12-13T12:05:00.123456789Z"}"#.utf8))
        #expect(st.until != nil)
    }

    @Test func removeTunnelUnlinks() {
        var c = ClientConfig()
        c.tunnels = [Tunnel(id: "snakey", name: "S", type: TunnelType.snakey, conf: "{}")]
        c.routers = [RouterLink(key: "k", name: "Flat")]
        c.routers[0].tunnel = "snakey"
        c.otherDNS = "snakey"
        c.removeTunnel(id: "snakey")
        #expect(c.tunnels.isEmpty && c.routers[0].tunnel == nil && c.otherDNS == nil)
    }

    /// The core's rule check (POST /v1/rules/check) reads as RuleCheck;
    /// the local check marks the same kind of mistakes.
    @Test func ruleCheck() throws {
        let r = try JSONDecoder().decode(RuleCheck.self, from: fixture("rules-check"))
        #expect(r.lines.count == 3 && r.errors == 1)
        #expect(r.lines[1].parts.map(\.kind) == ["wildcard", "domain", "comment"])
        #expect(r.lines[2].error?.contains("invalid domain") == true && r.lines[2].mark?.len == 12)
        #expect(r.completion?.start == 4 && r.completion?.items.first?.text == "folder:")

        let local = RuleCheck.local("app:folder:Tools\napp:pid:0\nexample.com\napp:na", mode: .apps, cursor: 45)
        #expect(local.lines[0].error != nil && local.lines[1].error != nil)
        #expect(local.lines[2].error?.contains("app:") == true)
        #expect(local.lines[3].error == nil && local.lines[3].parts.first?.kind == "keyword")
        #expect(local.completion?.items.first?.text == "name:" && local.completion?.start == 43)
    }
}

@Suite struct PolicyListMoves {
    /// 1, folder F (2, 3), 4, folder G (5), empty folder E.
    func sample() -> ClientConfig {
        var c = ClientConfig()
        var p2 = Policy(id: 2, name: "2"); p2.folder = "F"
        var p3 = Policy(id: 3, name: "3"); p3.folder = "F"
        var p5 = Policy(id: 5, name: "5"); p5.folder = "G"
        c.policies = [Policy(id: 1, name: "1"), p2, p3, Policy(id: 4, name: "4"), p5]
        c.folders = [Folder(name: "F"), Folder(name: "G"), Folder(name: "E")]
        return c
    }

    /// The levels a drop of `item` in front of `before` (nil: the end) can take.
    func levels(_ c: ClientConfig, _ item: PolicyListRow, before: PolicyListRow?, closed: Set<String> = []) -> ClosedRange<Int> {
        let d = c.dropRows(c.policyRows(closed: closed), dragging: item)
        return c.dropLevels(d, gap: before.flatMap { d.firstIndex(of: $0) } ?? d.count, closed: closed)
    }

    /// Drops `item` in front of `before` (nil: the end), `level` levels in.
    func move(_ c: inout ClientConfig, _ item: PolicyListRow, before: PolicyListRow?, level: Int,
              closed: Set<String> = []) {
        let rows = c.policyRows(closed: closed)
        let d = c.dropRows(rows, dragging: item)
        let gap = before.flatMap { d.firstIndex(of: $0) } ?? d.count
        #expect(c.dropLevels(d, gap: gap, closed: closed).contains(level), "level \(level) in front of \(String(describing: before))")
        c.drop(item, rows: rows, at: PolicyDrop(gap: gap, depth: level), closed: closed)
    }

    /// Rows as text: a folder by its path ("G.F"), a policy by its
    /// folder's path and id ("G.F.2").
    func shape(_ c: ClientConfig) -> String {
        func path(_ folder: String?) -> String {
            c.folderChain(folder).reversed().map(\.name).joined(separator: ".")
        }
        return c.policyRows().map {
            switch $0 {
            case .folder(let f): return path(f)
            case .policy(let id):
                let p = path(c.policies.first { $0.id == id }?.folder)
                return (p.isEmpty ? "" : p + ".") + String(id)
            }
        }.joined(separator: " ")
    }

    @Test func rows() {
        let c = sample()
        #expect(shape(c) == "1 F F.2 F.3 4 G G.5 E")
        #expect(c.policyRows(closed: ["F"]) == [.policy(1), .folder("F"), .policy(4), .folder("G"), .policy(5), .folder("E")])
    }

    // Below a folder's last row there are two levels: in and out.
    @Test func levelsAtGaps() {
        let c = sample()
        #expect(levels(c, .policy(1), before: .policy(4)) == 0...1)       // under F.3
        #expect(levels(c, .policy(1), before: .policy(4), closed: ["F"]) == 0...1)  // under closed F
        #expect(levels(c, .policy(1), before: .policy(2)) == 1...1)       // under F's header
        #expect(levels(c, .policy(1), before: nil) == 0...1)              // under empty E
        #expect(levels(c, .policy(4), before: .folder("G")) == 0...1)     // 4 dragged: under F.3
        #expect(levels(c, .policy(1), before: .folder("F")) == 0...0)
    }

    // The person's sketch: just under a folder's last row the line is
    // indented (in); a little lower it is not (out).
    @Test func pointerHeightPicksLevel() {
        let c = sample()
        let rows = c.policyRows()
        // Lower half of 3: the gap under it, the inner band.
        #expect(c.dropTarget(rows: rows, dragging: .policy(1), over: .policy(3), y: 0.7)
                == PolicyDrop(gap: 3, depth: 1))
        // Upper half of 4: the same gap, the outer band.
        #expect(c.dropTarget(rows: rows, dragging: .policy(1), over: .policy(4), y: 0.2)
                == PolicyDrop(gap: 3, depth: 0))
        // Upper half of 3: between 2 and 3, only F.
        #expect(c.dropTarget(rows: rows, dragging: .policy(1), over: .policy(3), y: 0.2)
                == PolicyDrop(gap: 2, depth: 1))
        // The last row (empty E): upper part of its lower half in, lower part out.
        #expect(c.dropTarget(rows: rows, dragging: .policy(1), over: .folder("E"), y: 0.6)
                == PolicyDrop(gap: 7, depth: 1))
        #expect(c.dropTarget(rows: rows, dragging: .policy(1), over: .folder("E"), y: 0.9)
                == PolicyDrop(gap: 7, depth: 0))
        // Over the dragged row itself (3, last in F): its own gap, in or out.
        #expect(c.dropTarget(rows: rows, dragging: .policy(3), over: .policy(3), y: 0.3)
                == PolicyDrop(gap: 3, depth: 1))
        #expect(c.dropTarget(rows: rows, dragging: .policy(3), over: .policy(3), y: 0.8)
                == PolicyDrop(gap: 3, depth: 0))
        // Three levels: G inside F, 5 last in G, then 4 at the top.
        var n = sample()
        n.folders[1].parent = "F"
        n.groupFolders()
        #expect(shape(n) == "1 F F.2 F.3 F.G F.G.5 4 E")
        let nr = n.policyRows()
        #expect(n.dropTarget(rows: nr, dragging: .policy(1), over: .policy(5), y: 0.6).depth == 2)
        #expect(n.dropTarget(rows: nr, dragging: .policy(1), over: .policy(5), y: 0.9).depth == 1)
        #expect(n.dropTarget(rows: nr, dragging: .policy(1), over: .policy(4), y: 0.3).depth == 0)
    }

    // The person's 11:02 and 12:42 reports.
    @Test func policyPastFolder() {
        var c = sample()
        move(&c, .policy(1), before: .policy(4), level: 0)
        #expect(shape(c) == "F F.2 F.3 1 4 G G.5 E")
        move(&c, .policy(1), before: .policy(4), level: 1)
        #expect(shape(c) == "F F.2 F.3 F.1 4 G G.5 E")
        // Closed folder: in front of 4 is past the folder.
        c = sample()
        move(&c, .policy(1), before: .policy(4), level: 0, closed: ["F"])
        #expect(shape(c) == "F F.2 F.3 1 4 G G.5 E")
        // Into the closed folder, as its last row.
        var d = sample()
        move(&d, .policy(1), before: .policy(4), level: 1, closed: ["F"])
        #expect(shape(d) == "F F.2 F.3 F.1 4 G G.5 E")
        // Back up past the folder, in front of its header.
        move(&c, .policy(1), before: .folder("F"), level: 0)
        #expect(shape(c) == "1 F F.2 F.3 4 G G.5 E")
    }

    @Test func policyIntoAndOutOfFolder() {
        var c = sample()
        move(&c, .policy(1), before: .policy(3), level: 1)
        #expect(shape(c) == "F F.2 F.1 F.3 4 G G.5 E")
        // Last in its folder, staying in.
        move(&c, .policy(2), before: .policy(4), level: 1)
        #expect(shape(c) == "F F.1 F.3 F.2 4 G G.5 E")
        // Out, past 4.
        move(&c, .policy(5), before: .policy(4), level: 0)
        #expect(shape(c) == "F F.1 F.3 F.2 5 4 G E")
        // The very end: out of E, or into E.
        move(&c, .policy(1), before: nil, level: 0)
        #expect(shape(c) == "F F.3 F.2 5 4 G E 1")
        move(&c, .policy(1), before: nil, level: 1)
        #expect(shape(c) == "F F.3 F.2 5 4 G E E.1")
    }

    // The person's case: an empty folder takes policies and moves.
    @Test func emptyFolder() {
        var c = sample()
        // Dropped where it is: nothing.
        move(&c, .policy(5), before: .folder("E"), level: 1)
        #expect(shape(c) == "1 F F.2 F.3 4 G G.5 E")
        // 5 out of G, in front of it: G is empty.
        move(&c, .policy(5), before: .folder("G"), level: 0)
        #expect(shape(c) == "1 F F.2 F.3 4 5 G E")
        // Into the empty folder G.
        move(&c, .policy(1), before: .folder("E"), level: 1)
        #expect(shape(c) == "F F.2 F.3 4 5 G G.1 E")
        // The empty folder E moves up, and keeps its place after a save.
        move(&c, .folder("E"), before: .policy(5), level: 0)
        #expect(shape(c) == "F F.2 F.3 4 E 5 G G.1")
        c.groupFolders()
        #expect(shape(c) == "F F.2 F.3 4 E 5 G G.1")
        let data = try! JSONEncoder().encode(c)
        #expect(shape(try! JSONDecoder().decode(ClientConfig.self, from: data)) == "F F.2 F.3 4 E 5 G G.1")
        // 5 into E (not the last folder) where it is.
        move(&c, .policy(5), before: .folder("G"), level: 1)
        #expect(shape(c) == "F F.2 F.3 4 E E.5 G G.1")
        // And 4, right under E's header.
        move(&c, .policy(4), before: .policy(5), level: 1)
        #expect(shape(c) == "F F.2 F.3 E E.4 E.5 G G.1")
    }

    // A folder's first policy, dragged just above its own header.
    @Test func firstPolicyAboveOwnHeader() {
        var c = sample()
        move(&c, .policy(2), before: .folder("F"), level: 0)
        #expect(shape(c) == "1 2 F F.3 4 G G.5 E")
        move(&c, .policy(5), before: .folder("G"), level: 0)
        #expect(shape(c) == "1 2 F F.3 4 5 G E")
    }

    // Dropped right where it is at its own level: nothing changes.
    @Test func dropInPlace() {
        for row in sample().policyRows() {
            var c = sample()
            let rows = c.policyRows()
            let d = c.dropRows(rows, dragging: row)
            let gap = rows[..<rows.firstIndex(of: row)!].filter { d.contains($0) }.count
            c.drop(row, rows: rows, at: PolicyDrop(gap: gap, depth: c.depth(of: row)))
            #expect(c == sample(), "\(row)")
        }
    }

    @Test func folderAsUnit() {
        var c = sample()
        move(&c, .folder("F"), before: .folder("G"), level: 0)
        #expect(shape(c) == "1 4 F F.2 F.3 G G.5 E")
        move(&c, .folder("F"), before: .policy(1), level: 0)
        #expect(shape(c) == "F F.2 F.3 1 4 G G.5 E")
        c.moveFolder("F", before: .folder("E"))
        #expect(shape(c) == "1 4 G G.5 F F.2 F.3 E")
    }

    @Test func nestedFolders() {
        var c = sample()
        // F into G, in front of 5.
        move(&c, .folder("F"), before: .policy(5), level: 1)
        #expect(shape(c) == "1 4 G G.F G.F.2 G.F.3 G.5 E")
        // Closed G moves with all in it.
        move(&c, .folder("G"), before: .policy(1), level: 0, closed: ["G"])
        #expect(shape(c) == "G G.F G.F.2 G.F.3 G.5 1 4 E")
        // G (holding F) into the empty E.
        move(&c, .folder("G"), before: nil, level: 1, closed: ["G"])
        #expect(shape(c) == "1 4 E E.G E.G.F E.G.F.2 E.G.F.3 E.G.5")
        // Out of F but still in G: under F's last row, one level out.
        #expect(levels(c, .policy(2), before: .policy(5)) == 2...3)
        move(&c, .policy(2), before: .policy(5), level: 2)
        #expect(shape(c) == "1 4 E E.G E.G.F E.G.F.3 E.G.2 E.G.5")
        // E cannot go into G, which is inside it: its rows are not there to drop on.
        #expect(!c.dropRows(c.policyRows(), dragging: .folder("E")).contains(.policy(5)))
        // Settings come from the innermost folder out; off covers all inside.
        c.folders[c.folders.firstIndex { $0.name == "E" }!].killSwitch = true
        c.folders[c.folders.firstIndex { $0.name == "G" }!].tunnels = ["g"]
        var p3 = c.effective(c.policies.first { $0.id == 3 }!)
        #expect(p3.tunnels == ["g"] && p3.killSwitch == true && p3.enabled)
        c.folders[c.folders.firstIndex { $0.name == "E" }!].off = true
        p3 = c.effective(c.policies.first { $0.id == 3 }!)
        #expect(!p3.enabled)
        // Out to the top level with the folder menu.
        c.setParent(of: "F", to: nil)
        #expect(shape(c) == "1 4 E E.G E.G.2 E.G.5 F F.3")
    }
}
