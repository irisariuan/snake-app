import Foundation

/// A stand-in helper with sample data, for previews, screenshots and
/// trying the app without the helper (SNAKE_DEMO=1).
public actor DemoHelper: HelperAPI {
    var cfg: ClientConfig
    var revision = 1
    let started = Date()
    private var stopped = false
    private var pausedUntil: Date?
    private var pausedForever = false
    /// Tunnels being restarted, until when.
    private var restarting: [String: Date] = [:]
    /// What the checks asked for found.
    private var health: [String: TunnelHealth] = [:]
    /// The server's setup, and the pairing under way.
    var serverConfig = DemoHelper.sampleServer()
    var pairing: ServerPairing?
    var pairingAsked = 0
    /// The computers to manage, and who may manage this one.
    var sampleComputers = [
        Computer(id: "studio", name: "Studio", addr: "192.168.50.20:7446", system: "darwin", serverPin: "sha256:Hx2mKc0pV7rT9sW1yZ3bN5dF8gJ4lQ6eA0uI2oP7vXk"),
        Computer(id: "nas", name: "Home Server", addr: "homeserver.local:7446", system: "linux"),
    ]
    var controlView = DemoHelper.sampleControl()
    /// What Windows and Android devices keep here (DemoSyncHome.swift).
    var syncHomeView = DemoHelper.sampleSyncHome()
    /// This Mac as the link to iCloud (DemoHomeLink.swift).
    var homeLinkView = DemoHelper.sampleHomeLink()
    var homeKeyAsked = 0
    /// HTTPS interception (DemoInterception.swift).
    var sampleAuthority = 0
    var samplePassed = true
    var sampleContent = false
    var sampleCleared = false
    /// The sites whose requests wait, and what became of the one that did.
    var sampleHold = HoldOrder(sites: [])
    var sampleHeld: String?
    var sampleHeldAnswer: String?
    var sampleAgain = false
    /// Counts the changes of the requests.
    var sampleChanges = 0
    /// The followed routers (DemoFollow.swift).
    var sampleFollows = DemoHelper.sampleFollows()
    /// The extensions (DemoExtensions.swift).
    var sampleAllowed = DemoHelper.sampleAllowed
    var sampleOpen: Set<String> = ["storage", "download list"]
    var sampleWatching: Set<String> = []
    var sampleStorage = DemoHelper.sampleStorages
    var sampleLogCleared = false
    var samplePagesCleared = false
    /// For tests: what becomes of the storages in iCloud.
    var sampleMeet: (@Sendable (String) async -> String?)?
    var sampleAsksCloud = false

    public init() {
        var c = ClientConfig()
        c.tunnels = [
            Tunnel(id: "home", name: "Home", type: TunnelType.wireGuard,
                   conf: "[Interface]\nPrivateKey = (sample)\nAddress = 10.8.0.2/32\nDNS = 10.8.0.1\n\n[Peer]\nPublicKey = (sample)\nAllowedIPs = 0.0.0.0/0\nEndpoint = home.example.org:51820\n"),
            Tunnel(id: "tokyo", name: "Tokyo", type: TunnelType.wireGuard, conf: "[Interface]\n"),
            Tunnel(id: "office", name: "Office", type: TunnelType.openVPN, conf: "client\nauth-user-pass\n",
                   username: "alice", password: "secret"),
            Tunnel(id: "my-server", name: "My Server", type: TunnelType.snakey,
                   conf: #"{"name":"MacBook","pin":"sha256:nyxB0Hpr6DUcDV5+orTGmBDj1/Wkssjoiq7nn2eHyIA","quic":{"addr":"203.0.113.7:443","knock_key":"(sample)"},"ws":{"url":"wss://cdn.example.com/a"},"mamba":{"addr":"203.0.113.7:7443","server_key":"(sample)","key":"(sample)","pub":"q3V9mJ0pWc2nT8yR4bL6eA1sD7fG5hK0jZ2xC9vB8nM="}}"#),
        ]
        var browser = Policy(id: 1, name: "Browsers")
        browser.tunnels = ["tokyo", "home"]
        browser.killSwitch = true
        browser.apps = ["/Applications/Safari.app", "name:Google Chrome*"]
        var work = Policy(id: 2, name: "Work Sites")
        work.tunnels = ["home"]
        work.killSwitch = false
        work.domains = ["example.org", "*.example.net", "redirect:old.example.com;to:new.example.com"]
        work.mitmAuto = true
        work.cidrs = ["10.20.0.0/16"]
        work.folder = "Work"
        var games = Policy(id: 3, name: "No Updates on Hotspot", enabled: false)
        games.kind = .block
        games.apps = ["name:softwareupdated"]
        // The fallback: everything no policy above took goes home, where
        // the router's own rules decide.
        var rest = Policy(id: 4, name: "Everything Else")
        rest.allTraffic = true
        rest.awayAction = .via
        rest.via = DemoHelper.routerKey
        rest.viaFallback = "block"
        rest.tunnels = ["home"]
        c.policies = [browser, work, games, rest]
        c.folders = [Folder(name: "Work")]
        var ads = RuleList(name: "Trackers")
        ads.source = "https://lists.example.org/trackers.rules"
        ads.domains = ["# Made by example.org", "ads.example.com", "*.track.example.net", "~telemetry"]
        ads.cidrs = ["203.0.113.0/24"]
        var video = RuleList(name: "Video Sites")
        video.domains = ["video.example", "**.stream.example"]
        video.asns = [64496]
        c.ruleLists = [ads, video]
        c.policies[1].lists = ["Video Sites"]
        c.mitmLists = DemoHelper.sampleMITMLists
        c.policies[1].mitmLists = [c.mitmLists[0].name]
        // SNAKE_TEST_FOLDERS=1: a folder in a folder and an empty one, for
        // trying drags: 1, Work[2, Clients[5]], 3, Later[], 4.
        if ProcessInfo.processInfo.environment["SNAKE_TEST_FOLDERS"] == "1" {
            var client = Policy(id: 5, name: "Client Sites")
            client.tunnels = ["office"]
            client.domains = ["client.example"]
            client.folder = "Clients"
            var inner = Folder(name: "Clients")
            inner.parent = "Work"
            var later = Folder(name: "Later")
            later.at = 4
            c.policies = [browser, work, client, games, rest]
            c.folders = [Folder(name: "Work"), inner, later]
        }
        c.mode = Mode.connected
        c.routers = [
            RouterLink(key: DemoHelper.routerKey, name: "Flat", group: "Home", tags: ["Wi-Fi 7", "living room"]),
            RouterLink(key: "dGhlIG9mZmljZSByb3V0ZXIncyBrZXkgKHNhbXBsZSk=", name: "Office", group: "Work", tags: ["5 GHz"]),
        ]
        c.routers[0].tunnel = "my-server"
        c.policies[0].atRouters = [DemoHelper.routerKey: Place(action: .routerPolicy, routerPolicy: "Tokyo Apps")]
        c.policies[0].otherRouters = Place(action: .tunnel)
        c.routers[0].offered = ["Tokyo Apps", "Work"]
        c.routers[1].offered = ["Office VPN"]
        let ids = c.policies.map(\.id)
        var home = c.addProfile(name: "Home")
        home.routers = [DemoHelper.routerKey]
        home.policies = Array(ids.prefix(2))
        var away = c.addProfile(name: "Away")
        away.policies = ids
        c.profiles = [home, away]
        c.defaultProfile = away.id
        // Each profile keeps its own switches ("No Updates on Hotspot",
        // switched off, leaves Away).
        c.adoptProfileSwitches()
        c.policies[0].leak = {
            var l = Leak()
            l.blockDoH = true
            l.blockQUIC = true
            return l
        }()
        Self.sampleExits(&c)
        c.mitm = DemoHelper.sampleInterception()
        c.extensions = DemoHelper.sampleExtensions
        c.policies[0].mitm = ["example.com", "!bank.example.com", "news.example", "drop:news.example/ads"]
        c.policies[0].content = DemoHelper.sampleContentRules()
        cfg = c
    }

    static let routerKey = "O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik="

    /// The sample network has one snake router; it is home when its key is the saved one.
    private var home: String {
        guard cfg.mode == Mode.connected else { return #"{"state":"away","policies":[]}"# }
        let router = """
            "router":"192.168.50.1","key":"\(DemoHelper.routerKey)","fingerprint":"3b6a 27bc ceb6 a42d","version":"v1.4.0",\
            "policies":[{"id":4,"name":"Tokyo Apps","tag":27,"tunnels":["wgc1","wgc3"],"restricted":false,\
            "active":"wgc1","choices":[{"id":8,"tunnel":"wgc1","name":"Tokyo","active":"wgc1"},\
            {"id":9,"tunnel":"wgc3","name":"Osaka","active":"wgc3"}]},\
            {"id":6,"name":"Work","tag":5,"tunnels":["wgc2","wgc1"],"restricted":true}]
            """
        guard let saved = cfg.savedRouter(key: DemoHelper.routerKey) else { return "{\"state\":\"found\",\(router)}" }
        let offered: Set = ["Tokyo Apps", "Work"]
        let missing = cfg.policies.compactMap { p -> String? in
            let pl = cfg.place(of: p, at: saved.key)
            return pl.kind == .routerPolicy ? pl.routerPolicy : nil
        }.filter { !$0.isEmpty && !offered.contains($0) }
        let list = missing.map { "\"\($0)\"" }.joined(separator: ",")
        let who = "\"name\":\"\(saved.name ?? "")\",\"group\":\"\(saved.group ?? "")\""
        return "{\"state\":\"home\",\"marking\":\"tag\",\"missing\":[\(list)],\(who),\(router)}"
    }

    public func checkHome() async throws -> HelperStatus { try await status() }

    private static let copyable = [
        CopyPolicy(name: "Streaming", enabled: true, tunnels: ["Tokyo"], killSwitch: true, domains: ["**.video.example"]),
        CopyPolicy(name: "Office Network", enabled: true, tunnels: ["wgc2"], cidrs: ["10.30.0.0/16"]),
    ]

    public func copies() async throws -> RouterCopies {
        guard let saved = cfg.savedRouter(key: DemoHelper.routerKey) else {
            throw HelperError.refused("the router of this network is not saved: save it first")
        }
        return RouterCopies(router: saved.name, key: saved.key, enter: 4)
    }

    /// Any four icons are the right ones, but not four times the first.
    public func copies(icons: [Int]) async throws -> RouterCopies {
        var c = try await copies()
        if icons.count != 4 || icons.allSatisfy({ $0 == 0 }) {
            c.problem = "those are not the icons the router shows: check them and their order, and enter them again"
            return c
        }
        (c.enter, c.id, c.policies) = (nil, "demo", DemoHelper.copyable)
        return c
    }

    public func copyPolicies(names: [String], id: String?) async throws -> [Policy] {
        let saved = cfg.savedRouter(key: DemoHelper.routerKey)
        var next = cfg.nextPolicyID
        return DemoHelper.copyable.filter { names.isEmpty || names.contains($0.name) }.map { c in
            var p = Policy(id: next, name: c.name, enabled: c.enabled)
            next += 1
            p.folder = saved?.name ?? "Router"
            p.domains = c.domains
            p.cidrs = c.cidrs
            p.killSwitch = c.killSwitch
            p.tunnels = c.tunnels.compactMap { name in cfg.tunnels.first { $0.name == name }?.id }
            p.atRouters = [DemoHelper.routerKey: Place(action: .routerDecides)]
            if p.tunnels.isEmpty {
                p.awayAction = .via
                p.via = DemoHelper.routerKey
            }
            return p
        }
    }

    /// Roughly what the helper says of JavaScript and JSON, for sample data.
    public func colours(_ text: String, type: String) async throws -> CodeColours {
        type.isEmpty ? CodeColours() : CodeColours(parts: Self.parts(ofCode: text))
    }

    static func parts(ofCode text: String) -> [RulePart] {
        let kinds = ["comment", "string", "word", "call", "number"]
        let code = #"(//.*)|("(?:\\.|[^"\\\n])*")|\b(function|return|if|const|let|true|false|null|delete|new)\b|\b(\w+)(?=\()|\b(\d+)\b"#
        guard let reader = try? NSRegularExpression(pattern: code) else { return [] }
        return reader.matches(in: text, range: NSRange(location: 0, length: text.utf16.count)).compactMap { m in
            kinds.indices.first { m.range(at: $0 + 1).location != NSNotFound }
                .map { RulePart(start: m.range.location, len: m.range.length, kind: kinds[$0]) }
        }
    }

    public func formatRules(_ text: String) async throws -> String {
        text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
    }

    /// The simple lines of the helper's converter, for sample data.
    public func convertRules(_ q: RulesToConvert) async throws -> RuleConversion {
        var out = RuleConversion(apps: q.apps, text: Hiss.head + "\n")
        for l in PolicyRules.parse(q.text, mode: .sites) {
            let drop = l.value.hasPrefix("drop:") ? String(l.value.dropFirst(5)) : nil
            switch l.kind {
            case .asn: out.text += "\nAS\(l.value)"
            case .site where drop != nil: out.text += "\n\(drop ?? "") -> drop"
            case .site where l.value.contains(":"):
                out.text += "\n# \(l.value)"
                out.notes.append(.init(rule: l.value, text: tr("The sample data cannot convert this."), lost: true))
                out.lost += 1
            default: out.text += "\n" + l.value
            }
        }
        out.text += "\n"
        return out
    }

    public func upgradeRules(_ text: String, tab: String) async throws -> RuleUpgrade {
        let own = text.components(separatedBy: "\n").filter { !Hiss.isHiss([$0]) }, sites = tab.components(separatedBy: "\n").filter { Hiss.isRule($0) }
        let lines = [Hiss.newHead] + own
        return RuleUpgrade(text: (sites.isEmpty ? lines : Hiss.addingMITM(sites, to: lines)).joined(separator: "\n"))
    }

    /// The simple lines of the helper's reader, for sample data.
    public func readList(_ text: String) async throws -> RuleListImport {
        var list = RuleList(name: ""), rules: [String] = []
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("@name ") {
                list.name = String(line.dropFirst(6))
            } else if line.hasPrefix("||"), line.hasSuffix("^") {
                rules.append(String(line.dropFirst(2).dropLast()))
            } else {
                rules.append(line)
            }
        }
        if let problem = list.setText(rules.joined(separator: "\n")) { throw HelperError.refused(problem) }
        return RuleListImport(list: list)
    }

    public func lookup(_ question: LookupQuestion) async throws -> LookupAnswer {
        let q = question.trimmed
        let tunnel = cfg.tunnels.first { $0.id == q.via }
        return LookupAnswer(name: q.name, type: q.type, server: q.server.isEmpty ? (tunnel == nil ? "192.168.50.1:53" : "10.0.0.1:53") : q.server,
                            via: q.via.isEmpty ? LookupQuestion.direct : q.via, rcode: "NOERROR", tookMs: 18,
                            records: q.type == "A" ? [.init(name: q.name, type: "A", ttl: 300, data: "203.0.113.7")] : [])
    }

    public func logs(after seq: Int64) async throws -> [LogLine] {
        let said = ["routing started through utun7 in 41ms (interface and routes 22ms); tunnels connect in the background",
                    "tunnel home: ready after 312ms", "connected mode: home", "network changed: refreshing 2 tunnel(s)"]
        let now = Date()
        return said.enumerated().map { LogLine(seq: Int64($0.offset + 1), time: now.addingTimeInterval(Double($0.offset - 4) * 75), text: $0.element) }
            .filter { $0.seq > seq }
    }

    public func listText(_ list: RuleList) async throws -> String { "# snake rules v1\n@name \(list.name)\n\n\(list.text)\n" }

    public func startRouting() async throws -> HelperStatus {
        stopped = false
        return try await status()
    }

    public func pause(minutes: Int) async throws -> HelperStatus {
        pausedForever = minutes == 0
        pausedUntil = minutes == 0 ? nil : Date().addingTimeInterval(TimeInterval(minutes * 60))
        return try await status()
    }

    /// Sample data: nothing to restart.
    public func restartHelper() async throws {}

    public func checkTunnel(id: String) async throws -> TunnelHealth {
        try await Task.sleep(for: .milliseconds(700))
        var h = TunnelHealth()
        (h.rttMs, h.exitIP, h.country) = (23, "203.0.113.9", "JP")
        health[id] = h
        return h
    }

    /// A router and two servers behind it, for policies, exits and snakey tunnels.
    public func path(of what: PathOf) async throws -> NetworkPath {
        try await Task.sleep(for: .milliseconds(400))
        var tunnel: Tunnel?
        switch what {
        case .policy(let id):
            let way = try await status().way(of: id)
            guard let way, way.state != "off", way.state != "paused", way.state != "block" else { return NetworkPath(text: way?.text ?? "") }
            tunnel = cfg.tunnels.first { $0.id == way.tunnel }
        case .exit(let id):
            let exit = cfg.exits.first { $0.id == id }
            tunnel = exit?.kind == .router ? nil : cfg.tunnels.first { $0.id == exit?.tunnels.first }
        case .tunnel(let id):
            tunnel = cfg.tunnels.first { $0.id == id }
        }
        if let tunnel, !tunnel.isSnakey {
            var hop = NetworkPath.Hop(kind: tunnel.type, name: tunnel.name, state: "passed")
            hop.ms = 23
            hop.notes = ["This kind of tunnel does not say what comes after its server."]
            return NetworkPath(text: "Connected to tunnel “\(tunnel.name)”", hops: [hop])
        }
        let fast = tunnel == nil || tunnel?.fastHop == true
        var first = NetworkPath.Hop(kind: "router", name: tunnel?.name ?? "Home", state: fast ? "skipped" : "passed")
        var second = NetworkPath.Hop(kind: "server", name: "Tokyo", state: fast ? "straight" : "passed")
        var last = NetworkPath.Hop(kind: "server", name: "Osaka", state: "passed")
        if fast {
            (second.ms, second.protocol) = (41, "Mamba")
        } else {
            (first.ms, first.protocol, first.canSkip) = (12, "Mamba", true)
            first.notes = ["Fast hop can skip it. It is off for this tunnel."]
        }
        last.notes = ["This device cannot connect straight to it: passes are off here for “Tokyo”."]
        return NetworkPath(text: tunnel.map { "Connected to tunnel “\($0.name)”" } ?? "Connected straight to the server of “Tokyo Apps”", hops: [first, second, last])
    }

    public func restartTunnel(id: String) async throws -> HelperStatus {
        guard cfg.tunnels.contains(where: { $0.id == id }) else { throw HelperError.refused("no tunnel \"\(id)\"") }
        restarting[id] = Date().addingTimeInterval(2)
        return try await status()
    }

    public func resume() async throws -> HelperStatus {
        pausedForever = false
        pausedUntil = nil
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
        let pin = "sha256:nyxB0Hpr6DUcDV5+orTGmBDj1/Wkssjoiq7nn2eHyIA"
        return SnakeyImport(conf: #"{"name":"\#(deviceName)","pin":"\#(pin)","server_pin":"sha256:Hx2mKc0pV7rT9sW1yZ3bN5dF8gJ4lQ6eA0uI2oP7vXk"}"#, pin: pin)
    }

    public func pairNearby() async throws -> [PairServer] {
        try await Task.sleep(for: .milliseconds(600))
        return [PairServer(name: "home-router", addr: "192.168.50.1:7445"),
                PairServer(name: "lab", addr: "192.168.50.20:7445")]
    }

    public func pairJoin(where: String, deviceName: String) async throws -> PairJoin {
        try await Task.sleep(for: .milliseconds(500))
        guard Snakey.pairTarget(in: `where`) != nil else {
            throw HelperError.refused("enter the server's address, or scan its QR code")
        }
        if `where`.contains("unreachable") {
            throw HelperError.refused("could not reach \(`where`)")
        }
        // "older": a server that compares icons.
        if `where`.contains("older") { return PairJoin(id: "demo", icons: DemoHelper.pairIcons([0, 9, 21, 28, 37, 48, 62])) }
        return PairJoin(id: "demo", enter: true)
    }

    static func pairIcons(_ numbers: [Int]) -> [PairJoin.Icon] {
        numbers.map { .init(n: $0, name: PairingIcon.all[$0].name) }
    }

    /// Any icons are right.
    public func pairAnswer(id: String, _ answer: PairAnswer) async throws -> PairResult {
        try await Task.sleep(for: .milliseconds(800))
        guard answer != .stop else { return PairResult(error: "the icons differed, so nothing was paired") }
        let pin = "sha256:S34ZwNJajzNh4LnXxKL1gQPm2belxOLxkI07anxenwI"
        return PairResult(conf: #"{"name":"Mac","pin":"\#(pin)"}"#, pin: pin, listed: "Mac")
    }

    public func status() async throws -> HelperStatus {
        followAllowed()
        let tunnels = cfg.tunnels.map { t in
            let error = (restarting[t.id].map { $0 > Date() } ?? false) ? #""error":"restarting","# : ""
            // A snakey tunnel says which protocol carries it.
            let over = t.type == TunnelType.snakey && error.isEmpty ? #""protocol":"Mamba","# : ""
            return """
            {"id":"\(t.id)","name":"\(t.name)","type":"\(t.type)","running":\(t.enabled),\(error)\(over)\
            "last_handshake":"\(ISO8601DateFormatter().string(from: Date().addingTimeInterval(-42)))",\
            "rx":48234567,"tx":3912345}
            """
        }.joined(separator: ",")
        let running = cfg.profileAt(router: cfg.mode == Mode.connected ? DemoHelper.routerKey : nil)
        let why = cfg.profilePick != nil ? "picked" : (running?.routers.isEmpty == false && cfg.mode == Mode.connected ? "router" : "default")
        let profile = running.map { #","profile":{"id":\#($0.id),"name":"\#($0.name)","why":"\#(why)"}"# } ?? ""
        var paused = ""
        if pausedForever {
            paused = #","paused":{}"#
        } else if let until = pausedUntil, until > Date() {
            paused = #","paused":{"until":"\#(ISO8601DateFormatter().string(from: until))"}"#
        }
        let ways = (try? String(data: JSONEncoder().encode(demoWays(running: running?.id)), encoding: .utf8)) ?? "[]"
        let json = """
            {"version":"demo","features":["hiss","hiss_mitm","named_stars","site_groups","mitm_accept","exits","country","selection","selection_speed","dns_protocol","own_dns","dns_lists","sniff_sni","drop_mode","webrtc","path","mitm","mitm_rules","mitm_activity","mitm_requests","policy_mitm","mitm_ech","open_ech","fake","mitm_edit","mitm_where","mitm_rewrite","mitm_rewrite_site","mitm_again","mitm_answers","keep_bodies","all_private","missing","follow_router","follow_own","extensions","extensions_cloud","extensions_watch","extensions_timer","extensions_websocket","policy_content","only_here","mitm_lists","mitm_try","mitm_auto","browser_pages"],"config_revision":"demo-\(revision)","mode":"\(cfg.mode)"\(profile)\(paused),"policies":\(ways),"interface":"utun7","openvpn":true,"snakey":true,"stopped":\(stopped),"home":\(home),"tunnels":[\(tunnels)],\
            "stats":{"Direct":1284,"Tunnel":342,"Blocked":17,"Failed":2,"DNS":911}}
            """
        var status = try GoTime.decoder().decode(HelperStatus.self, from: Data(json.utf8))
        for i in status.tunnels.indices { status.tunnels[i].health = health[status.tunnels[i].id] }
        if !sampleFollows.isEmpty { status.follows = sampleFollowing() }
        return status
    }

    /// Sample live ways in the helper's phrases (snake-core daemon/way.go):
    /// at the sample router when connected, else away; the Browsers' router
    /// policy goes straight to its server.
    private func demoWays(running: Int?) -> [PolicyWay] {
        let at = cfg.mode == Mode.connected ? cfg.savedRouter(key: DemoHelper.routerKey) : nil
        let routerName = at?.name ?? "Router"
        let tunnelName = { (id: String) in self.cfg.tunnels.first { $0.id == id }?.name ?? id }
        return cfg.policies.map { own in
            let p = cfg.effective(own, in: running)
            guard cfg.folderOn(own), cfg.isOn(own.id, in: running) else { return PolicyWay(id: own.id, state: "off", text: "Off") }
            let pl = cfg.place(of: p, at: at?.key)
            switch pl.kind {
            case .block: return PolicyWay(id: p.id, state: "block", text: "Blocked")
            case .direct: return PolicyWay(id: p.id, state: "direct", text: "Not tunnelled")
            case .routerDecides: return PolicyWay(id: p.id, state: "router", text: "Connected through router “\(routerName)”")
            case .routerPolicy:
                let picked = ["wgc1": " · Tokyo", "wgc3": " · Osaka"][pl.routerTunnel ?? ""] ?? ""
                let rp = (pl.routerPolicy ?? "") + picked
                if p.id == 1 { return PolicyWay(id: p.id, state: "server", text: "Connected straight to the server of “\(rp)”") }
                return PolicyWay(id: p.id, state: "router", text: "Connected through router “\(routerName)” to “\(rp)”")
            case .via:
                let name = cfg.savedRouter(key: pl.via ?? "")?.name ?? "Router"
                return PolicyWay(id: p.id, state: "router", text: "Connected through router “\(name)”")
            default:
                guard let first = p.tunnels.first else { return PolicyWay(id: p.id, state: "block", text: "Blocked: no tunnel is chosen") }
                return PolicyWay(id: p.id, state: "tunnel", text: "Connected to tunnel “\(tunnelName(first))”")
            }
        }
    }

    public func config() async throws -> ClientConfig {
        var c = cfg
        c.revision = "demo-\(revision)"
        return c
    }

    public func setConfig(_ config: ClientConfig) async throws -> HelperStatus {
        if let was = config.revision, was != "demo-\(revision)" {
            throw HelperError.refused("the settings changed meanwhile: read them again and redo the change")
        }
        let ids = Set(config.tunnels.map(\.id))
        for id in Set(config.policies.compactMap(\.exit) + config.profiles.flatMap { ($0.exits ?? [:]).values }) {
            guard let e = config.exit(id) else { throw HelperError.refused("unknown exit \"\(id)\"") }
            if e.kind == .tunnels, e.tunnels.isEmpty, (e.missing ?? []).isEmpty { throw HelperError.refused("its exit \"\(e.name)\" has no tunnel") }
        }
        for own in config.policies where own.awayAction == .tunnel && (own.exit ?? "").isEmpty {
            let p = config.effective(own)
            if p.tunnels.isEmpty, config.mode == Mode.connected, config.routerCarries(p) { continue }
            // Blocked, as the core does it.
            if p.tunnels.isEmpty, !(p.missing ?? []).isEmpty { continue }
            if p.tunnels.isEmpty { throw HelperError.refused("policy \"\(p.name)\": no tunnel chosen") }
            for t in p.tunnels where !ids.contains(t) {
                throw HelperError.refused("policy \"\(p.name)\": unknown tunnel \"\(t)\"")
            }
        }
        cfg = config
        cfg.revision = nil
        // A followed profile that was deleted is not followed any more.
        for (key, f) in sampleFollows where f.profile != nil && !cfg.profiles.contains(where: { $0.id == f.profile }) {
            sampleFollows[key] = nil
            cfg.stopFollowing(key, remove: true)
        }
        revision += 1
        var s = try await status()
        s.revision = s.configRevision
        return s
    }

    public func records() async throws -> [FlowRecord] {
        // The same moment on every poll: a record does not change once
        // it is made, and the Activity list keeps its selection by it.
        let now = ISO8601DateFormatter().string(from: started)
        let json = """
            [{"time":"\(now)","network":"udp","app":{"pid":301,"path":"/usr/sbin/mDNSResponder"},\
            "dst":"192.168.1.1:53","name":"github.com","verdict":{"action":"direct","matched":false},"via":"direct",\
            "lookup":true,"answers":["140.82.112.3"]},
            {"time":"\(now)","network":"tcp","app":{"pid":412,"path":"/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.Networking.xpc/Contents/MacOS/com.apple.WebKit.Networking",\
            "owners":["/Applications/Safari.app/Contents/MacOS/Safari"]},\
            "dst":"140.82.112.3:443","name":"github.com","verdict":{"action":"tunnel","policy":1,\
            "policy_name":"Browsers","tunnels":["tokyo","home"],"kill_switch":true,"rule":"app","matched":true},"via":"router:Tokyo Apps","straight":true,"way":"Connected straight to the server of “Tokyo Apps”","took_ms":182},
            {"time":"\(now)","network":"tcp","app":{"pid":412,"path":"/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.Networking.xpc/Contents/MacOS/com.apple.WebKit.Networking",\
            "owners":["/Applications/Safari.app/Contents/MacOS/Safari"]},\
            "dst":"203.0.113.40:443","name":"news.example","verdict":{"action":"tunnel","policy":1,\
            "policy_name":"Browsers","tunnels":["tokyo","home"],"kill_switch":true,"rule":"app","matched":true},"via":"tokyo","way":"Connected to tunnel “Tokyo”","took_ms":95,"intercepted":true,"conn":1},
            {"time":"\(now)","network":"tcp","app":{"pid":977,"path":"/usr/bin/curl","parents":["/bin/zsh","/Applications/iTerm.app/Contents/MacOS/iTerm2"],"parent_pids":[951,602]},\
            "dst":"93.184.215.14:443","name":"example.org","verdict":{"action":"tunnel","policy":2,\
            "policy_name":"Work Sites","tunnels":["home"],"rule":"example.org","matched":true},"via":"home","way":"Connected to tunnel “Home”","took_ms":1460},
            {"time":"\(now)","network":"tcp","app":{"pid":1450,"path":"/Applications/Antigravity.app/Contents/MacOS/Antigravity"},\
            "dst":"142.250.196.106:443","name":"www.googleapis.com","verdict":{"action":"router","policy":4,\
            "policy_name":"Everything Else","router_policy":"Tokyo Apps","place":"Flat","rule":"all","matched":true},"via":"router:Tokyo Apps",\
            "way":"Connected through router “Flat” to “Tokyo Apps”","took_ms":62},
            {"time":"\(now)","network":"tcp","app":{"pid":88,"path":"/usr/libexec/softwareupdated"},\
            "dst":"17.253.144.10:443","name":"swscan.apple.com","verdict":{"action":"block","policy":3,\
            "policy_name":"No Updates on Hotspot","rule":"app","matched":true},"via":"block","way":"Blocked"},
            {"time":"\(now)","network":"tcp","app":{"pid":1203,"path":"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"},\
            "dst":"[2606:4700::6810:84e5]:443","name":"a-very-long-host-name-for-the-activity-page.example.net","verdict":{"action":"tunnel","policy":1,\
            "policy_name":"Browsers","tunnels":["tokyo","home"],"kill_switch":true,"rule":"app","matched":true},"via":"tokyo",\
            "error":"no tunnel is usable and the kill switch is on (tokyo has no IPv6 address; home is not connected)"}]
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

extension DemoHelper {
    /// The exits that do what the sample policies' older settings say.
    static func sampleExits(_ c: inout ClientConfig) {
        func leak(_ edit: (inout Leak) -> Void) -> Leak {
            var l = Leak()
            edit(&l)
            return l
        }
        var tokyo = Exit(id: "e1", name: "Tokyo First")
        (tokyo.tunnels, tokyo.killSwitch) = (["tokyo", "home"], true)
        tokyo.leak = leak { ($0.blockDoH, $0.blockQUIC) = (true, true) }
        var apps = Exit(id: "e2", name: "Flat: Tokyo Apps", kind: .router)
        (apps.router, apps.routerPolicy, apps.killSwitch, apps.leak) = (routerKey, "Tokyo Apps", true, tokyo.leak)
        apps.tunnels = tokyo.tunnels
        var home = Exit(id: "e3", name: "Home")
        home.tunnels = ["home"]
        var flat = Exit(id: "e4", name: "Flat", kind: .router)
        (flat.router, flat.fallback) = (routerKey, "block")
        var office = Exit(id: "e5", name: "Office")
        (office.tunnels, office.killSwitch) = (["office"], true)
        c.exits = [tokyo, apps, home, flat, office]
        c.useExits = true
        let exits = [1: "e1", 2: "e3", 3: Exit.blockID, 4: "e4", 5: "e5"]
        for i in c.policies.indices { c.policies[i].exit = exits[c.policies[i].id] }
        for i in c.profiles.indices where c.profiles[i].name == "Home" { c.profiles[i].exits = ["1": "e2"] }
    }
}
