import Foundation

/// A stand-in helper with sample data, for previews, screenshots and
/// trying the app without the helper (SNAKE_DEMO=1).
public actor DemoHelper: HelperAPI {
    private var cfg: ClientConfig
    private let started = Date()
    private var stopped = false

    public init() {
        var c = ClientConfig()
        c.tunnels = [
            Tunnel(id: "home", name: "Home", type: TunnelType.wireGuard,
                   conf: "[Interface]\nPrivateKey = (sample)\nAddress = 10.8.0.2/32\nDNS = 10.8.0.1\n\n[Peer]\nPublicKey = (sample)\nAllowedIPs = 0.0.0.0/0\nEndpoint = home.example.org:51820\n"),
            Tunnel(id: "tokyo", name: "Tokyo", type: TunnelType.wireGuard, conf: "[Interface]\n"),
            Tunnel(id: "office", name: "Office", type: TunnelType.openVPN, conf: "client\nauth-user-pass\n",
                   username: "alice", password: "secret"),
            Tunnel(id: "my-server", name: "My Server", type: TunnelType.snakey,
                   conf: #"{"name":"MacBook","pin":"sha256:9f2c41d07a6be8351c0d5e7fa2b4c69810e3d7f5a4b2c6e8091a3b5c7d9e1f20","quic":{"addr":"203.0.113.7:443","knock_key":"(sample)"}}"#),
        ]
        var browser = Policy(id: 1, name: "Browsers")
        browser.tunnels = ["tokyo", "home"]
        browser.killSwitch = true
        browser.apps = ["/Applications/Safari.app", "name:Google Chrome*"]
        var work = Policy(id: 2, name: "Work Sites")
        work.tunnels = ["home"]
        work.killSwitch = false
        work.domains = ["example.org", "*.example.net"]
        work.cidrs = ["10.20.0.0/16"]
        var games = Policy(id: 3, name: "No Updates on Hotspot", enabled: false)
        games.kind = .block
        games.apps = ["name:softwareupdated"]
        c.policies = [browser, work, games]
        c.mode = Mode.connected
        c.routers = [
            RouterLink(key: DemoHelper.routerKey, name: "Flat", group: "Home", tags: ["Wi-Fi 7", "living room"]),
            RouterLink(key: "dGhlIG9mZmljZSByb3V0ZXIncyBrZXkgKHNhbXBsZSk=", name: "Office", group: "Work", tags: ["5 GHz"]),
        ]
        c.routers[0].policies = ["1": "Tokyo Apps"]
        c.routers[0].offered = ["Tokyo Apps", "Work"]
        c.routers[1].offered = ["Office VPN"]
        c.policies[0].leak = {
            var l = Leak()
            l.blockDoH = true
            l.blockQUIC = true
            return l
        }()
        cfg = c
    }

    static let routerKey = "O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik="

    /// The sample network has one snake router; it is home when its key is the saved one.
    private var home: String {
        guard cfg.mode == Mode.connected else { return #"{"state":"off","policies":[]}"# }
        let router = """
            "router":"192.168.50.1","key":"\(DemoHelper.routerKey)","fingerprint":"3b6a 27bc ceb6 a42d","version":"v1.4.0",\
            "policies":[{"id":4,"name":"Tokyo Apps","tag":27,"tunnels":["wgc1"],"restricted":false},\
            {"id":6,"name":"Work","tag":5,"tunnels":["wgc2","wgc1"],"restricted":true}]
            """
        guard let saved = cfg.savedRouter(key: DemoHelper.routerKey) else { return "{\"state\":\"found\",\(router)}" }
        let offered: Set = ["Tokyo Apps", "Work"]
        let missing = cfg.policies.map { saved.policy(for: $0.id) }.filter { !$0.isEmpty && !offered.contains($0) }
        let list = missing.map { "\"\($0)\"" }.joined(separator: ",")
        let who = "\"name\":\"\(saved.name ?? "")\",\"group\":\"\(saved.group ?? "")\""
        return "{\"state\":\"home\",\"marking\":\"tag\",\"missing\":[\(list)],\(who),\(router)}"
    }

    public func checkHome() async throws -> HelperStatus { try await status() }

    public func startRouting() async throws -> HelperStatus {
        stopped = false
        return try await status()
    }

    public func stopRouting() async throws -> HelperStatus {
        stopped = true
        return try await status()
    }

    public func importSnakey(invite: String, deviceName: String) async throws -> SnakeyImport {
        guard Snakey.invite(in: invite) != nil else {
            throw HelperError.refused("an invite starts with \(Snakey.invitePrefix)")
        }
        let pin = "sha256:9f2c41d07a6be8351c0d5e7fa2b4c69810e3d7f5a4b2c6e8091a3b5c7d9e1f20"
        return SnakeyImport(conf: #"{"name":"\#(deviceName)","pin":"\#(pin)"}"#, pin: pin)
    }

    public func status() async throws -> HelperStatus {
        let tunnels = cfg.tunnels.map { t in
            """
            {"id":"\(t.id)","name":"\(t.name)","type":"\(t.type)","running":\(t.enabled),\
            "last_handshake":"\(ISO8601DateFormatter().string(from: Date().addingTimeInterval(-42)))",\
            "rx":48234567,"tx":3912345}
            """
        }.joined(separator: ",")
        let json = """
            {"version":"demo","mode":"\(cfg.mode)","interface":"utun7","openvpn":true,"snakey":true,"stopped":\(stopped),"home":\(home),"tunnels":[\(tunnels)],\
            "stats":{"Direct":1284,"Tunnel":342,"Blocked":17,"Failed":2,"DNS":911}}
            """
        return try GoTime.decoder().decode(HelperStatus.self, from: Data(json.utf8))
    }

    public func config() async throws -> ClientConfig { cfg }

    public func setConfig(_ config: ClientConfig) async throws -> HelperStatus {
        let ids = Set(config.tunnels.map(\.id))
        for p in config.policies where p.kind == .tunnel {
            if p.tunnels.isEmpty, config.mode == Mode.connected, config.routerCarries(p) { continue }
            if p.tunnels.isEmpty { throw HelperError.refused("policy \"\(p.name)\": no tunnel chosen") }
            for t in p.tunnels where !ids.contains(t) {
                throw HelperError.refused("policy \"\(p.name)\": unknown tunnel \"\(t)\"")
            }
        }
        cfg = config
        return try await status()
    }

    public func records() async throws -> [FlowRecord] {
        let now = ISO8601DateFormatter().string(from: Date())
        let json = """
            [{"time":"\(now)","network":"udp","app":{"pid":301,"path":"/usr/sbin/mDNSResponder"},\
            "dst":"192.168.1.1:53","name":"github.com","verdict":{"action":"direct","matched":false},"via":"direct"},
            {"time":"\(now)","network":"tcp","app":{"pid":412,"path":"/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.Networking.xpc/Contents/MacOS/com.apple.WebKit.Networking",\
            "owners":["/Applications/Safari.app/Contents/MacOS/Safari"]},\
            "dst":"140.82.112.3:443","name":"github.com","verdict":{"action":"tunnel","policy":1,\
            "policy_name":"Browsers","tunnels":["tokyo","home"],"kill_switch":true,"rule":"app","matched":true},"via":"tokyo"},
            {"time":"\(now)","network":"tcp","app":{"pid":977,"path":"/usr/bin/curl","parents":["/bin/zsh","/Applications/iTerm.app/Contents/MacOS/iTerm2"],"parent_pids":[951,602]},\
            "dst":"93.184.215.14:443","name":"example.org","verdict":{"action":"tunnel","policy":2,\
            "policy_name":"Work Sites","tunnels":["home"],"rule":"example.org","matched":true},"via":"home"},
            {"time":"\(now)","network":"tcp","app":{"pid":88,"path":"/usr/libexec/softwareupdated"},\
            "dst":"17.253.144.10:443","name":"swscan.apple.com","verdict":{"action":"block","policy":3,\
            "policy_name":"No Updates on Hotspot","rule":"app","matched":true},"via":"block"},
            {"time":"\(now)","network":"tcp","app":{"pid":1203,"path":"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"},\
            "dst":"[2606:4700::6810:84e5]:443","name":"a-very-long-host-name-for-the-activity-page.example.net","verdict":{"action":"tunnel","policy":1,\
            "policy_name":"Browsers","tunnels":["tokyo","home"],"kill_switch":true,"rule":"app","matched":true},"via":"tokyo",\
            "error":"no tunnel is usable and the kill switch is on: tokyo has no IPv6 address, home is not connected"}]
            """
        return try GoTime.decoder().decode([FlowRecord].self, from: Data(json.utf8))
    }

    public func test(appPath: String, name: String, address: String) async throws -> Verdict {
        if appPath.isEmpty, name.isEmpty, address.isEmpty {
            throw HelperError.refused("give a name, an address or an app")
        }
        let json = #"{"action":"tunnel","policy":2,"policy_name":"Work Sites","tunnels":["home"],"rule":"example.org","matched":true}"#
        return try JSONDecoder().decode(Verdict.self, from: Data(json.utf8))
    }
}
