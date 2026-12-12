import Foundation

/// A stand-in helper with sample data, for previews, screenshots and
/// trying the app without the helper (SNAKE_DEMO=1).
public actor DemoHelper: HelperAPI {
    private var cfg: ClientConfig
    private let started = Date()

    public init() {
        var c = ClientConfig()
        c.tunnels = [
            Tunnel(id: "home", name: "Home", type: TunnelType.wireGuard, conf: "[Interface]\n"),
            Tunnel(id: "tokyo", name: "Tokyo", type: TunnelType.wireGuard, conf: "[Interface]\n"),
            Tunnel(id: "office", name: "Office", type: TunnelType.openVPN, conf: "client\nauth-user-pass\n",
                   username: "alice", password: "secret"),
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
        cfg = c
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
            {"version":"demo","mode":"\(cfg.mode)","interface":"utun7","openvpn":true,"tunnels":[\(tunnels)],\
            "stats":{"Direct":1284,"Tunnel":342,"Blocked":17,"Failed":2,"DNS":911}}
            """
        return try GoTime.decoder().decode(HelperStatus.self, from: Data(json.utf8))
    }

    public func config() async throws -> ClientConfig { cfg }

    public func setConfig(_ config: ClientConfig) async throws -> HelperStatus {
        let ids = Set(config.tunnels.map(\.id))
        for p in config.policies where p.kind == .tunnel {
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
            {"time":"\(now)","network":"tcp","app":{"pid":412,"path":"/Applications/Safari.app/Contents/MacOS/Safari"},\
            "dst":"140.82.112.3:443","name":"github.com","verdict":{"action":"tunnel","policy":1,\
            "policy_name":"Browsers","tunnels":["tokyo","home"],"kill_switch":true,"rule":"app","matched":true},"via":"tokyo"},
            {"time":"\(now)","network":"tcp","app":{"pid":977,"path":"/usr/bin/curl"},\
            "dst":"93.184.215.14:443","name":"example.org","verdict":{"action":"tunnel","policy":2,\
            "policy_name":"Work Sites","tunnels":["home"],"rule":"example.org","matched":true},"via":"home"},
            {"time":"\(now)","network":"tcp","app":{"pid":88,"path":"/usr/libexec/softwareupdated"},\
            "dst":"17.253.144.10:443","name":"swscan.apple.com","verdict":{"action":"block","policy":3,\
            "policy_name":"No Updates on Hotspot","rule":"app","matched":true},"via":"block"}]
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
