import Foundation

/// The sample router lets this device follow it a few seconds after it asks.
extension DemoHelper {
    struct SampleFollow {
        var asked = Date()
        var name = "MacBook"
        var profile: Int?
        var choices: [String: String] = [:]
        /// The router's policies that the person made their own, by its numbers.
        var own: [Int: Policy] = [:]
    }

    private static let theirs = [("wgc1", "Tokyo"), ("wgc2", "Company")]

    /// SNAKE_TEST_FOLLOW: followed from the start (for pictures);
    /// "waiting": only asked.
    static func sampleFollows() -> [String: SampleFollow] {
        guard let test = ProcessInfo.processInfo.environment["SNAKE_TEST_FOLLOW"] else { return [:] }
        return [routerKey: SampleFollow(asked: test == "waiting" ? .distantFuture : .distantPast)]
    }

    /// The router's owner decided meanwhile.
    func followAllowed() {
        for (key, f) in sampleFollows where f.profile == nil && Date().timeIntervalSince(f.asked) > 4 {
            var prof = cfg.addProfile(name: cfg.savedRouter(key: key)?.name ?? "Router")
            prof.from = Origin(router: key)
            var list = RuleList(name: "Router's Video Sites")
            list.domains = ["**.video.example"]
            list.from = Origin(router: key, name: "Video Sites")
            if !cfg.ruleLists.contains(where: { $0.name == list.name }) { cfg.ruleLists.append(list) }
            let script = ExtensionCode(name: "after-work", code: """
                // Rule: extension:after-work
                function connection(c) {
                  return c.hour >= 18 && c.names.some(n => n.endsWith("video.example"));
                }

                """, from: Origin(router: key, name: "after-work"))
            if !cfg.extensions.contains(where: { $0.name == script.name }) { cfg.extensions.append(script) }
            for (id, name, sites) in [(4, "Tokyo Apps", ["news.example", "shop.example", "extension:after-work"]), (6, "Work", ["intranet.example"])] {
                var p = Policy(id: cfg.nextPolicyID, name: name, enabled: false)
                p.from = Origin(router: key, id: id)
                p.folder = "Flat"
                p.domains = sites
                p.killSwitch = true
                p.leak = Leak()
                p.leak?.dnsServer = "announced"
                p.leak?.blockDoH = true
                p.leak?.blockDoT = true
                p.leak?.blockQUIC = false
                p.leak?.webRTC = true
                p.leak?.ipv6 = "tunnel"
                p.atRouters = [key: Place(action: .routerDecides)]
                if id == 4 {
                    p.tunnels = ["tokyo"]
                    p.lists = [list.name]
                } else {
                    p.awayAction = .via
                    p.via = key
                    p.viaFallback = "block"
                }
                cfg.policies.append(p)
                prof.policies.append(p.id)
            }
            if !cfg.folders.contains(where: { $0.name == "Flat" }) { cfg.folders.append(Folder(name: "Flat")) }
            for i in cfg.folders.indices where cfg.folders[i].name == "Flat" { cfg.folders[i].from = Origin(router: key) }
            if let i = cfg.profiles.firstIndex(where: { $0.id == prof.id }) { cfg.profiles[i] = prof }
            cfg.groupFolders()
            sampleFollows[key]?.profile = prof.id
            revision += 1
        }
    }

    func sampleFollowing() -> [FollowStatus] {
        sampleFollows.sorted { $0.key < $1.key }.map { key, f in
            var s = FollowStatus(router: key, state: f.profile == nil ? "waiting" : "ok")
            guard f.profile != nil else { return s }
            s.profile = f.profile
            s.mayEdit = true
            (s.checked, s.changed) = (started, started.addingTimeInterval(-90_000))
            return s
        }
    }

    public func followCall(_ method: String, _ path: String, body: Data?) async throws -> Data {
        struct Question: Decodable {
            var router: String?, name: String?, remove: Bool?, tunnels: [String: String]?, base: Policy?, policy: Policy?
            var id: Int?, keep: Bool?
        }
        let q = try body.map { try JSONDecoder().decode(Question.self, from: $0) }
        let key = q?.router ?? ""
        switch path {
        case "/v1/follow" where method == "GET":
            let list = sampleFollows.map { key, f -> [String: Any] in
                let tunnels = Self.theirs.map { id, name -> [String: Any] in
                    let choice = f.choices[id] ?? ""
                    let now = choice.isEmpty ? cfg.tunnels.first { $0.name == name }?.id ?? FollowDetail.Tunnel.via : choice
                    return ["id": id, "name": name, "choice": choice, "now": now]
                }
                let notes = cfg.policies(from: key).filter { $0.tunnels.isEmpty }.map { p -> [String: Any] in
                    ["id": p.id, "notes": ["None of its tunnels is on this device: away from the router, its connections go through the router."]]
                }
                let own = f.own.sorted { $0.key < $1.key }.map { ["id": $0.key, "name": $0.value.name] as [String: Any] }
                return ["router": key, "others": 2, "tunnels": f.profile == nil ? [] : tunnels, "policies": notes, "own": own]
            }
            return try JSONSerialization.data(withJSONObject: ["name": sampleFollows.values.first?.name ?? "MacBook", "code": "4F7K-92QD", "follows": list])
        case "/v1/follow":
            sampleFollows[key] = SampleFollow(name: [q?.name, sampleFollows[key]?.name].compactMap { $0 }.first { !$0.isEmpty } ?? "MacBook", profile: sampleFollows[key]?.profile)
        case "/v1/follow/stop":
            sampleFollows[key] = nil
            cfg.stopFollowing(key, remove: q?.remove ?? false)
            revision += 1
        case "/v1/follow/tunnels":
            sampleFollows[key]?.choices = q?.tunnels ?? [:]
        case "/v1/follow/own":
            guard let p = cfg.policies.first(where: { $0.id == q?.id }), let from = p.from, let id = from.id else {
                throw HelperError.refused("this device does not follow that router")
            }
            cfg.makeOwn(p.id, keep: q?.keep ?? false)
            if q?.keep != true { sampleFollows[from.router]?.own[id] = p }
            revision += 1
        case "/v1/follow/back":
            if var p = sampleFollows[key]?.own.removeValue(forKey: q?.id ?? 0) {
                p.id = cfg.nextPolicyID
                cfg.policies.append(p)
                if let i = cfg.profiles.firstIndex(where: { $0.id == sampleFollows[key]?.profile }) { cfg.profiles[i].policies.append(p.id) }
                cfg.groupFolders()
            }
            revision += 1
        case "/v1/follow/edit":
            guard let new = q?.policy, let i = cfg.policies.firstIndex(where: { $0.id == new.id && $0.from != nil }) else {
                throw HelperError.refused("the router does not have this policy any more")
            }
            guard q?.base == cfg.policies[i] else {
                throw HelperError.refused("the policy was changed on the router meanwhile: look at it again and redo the change")
            }
            cfg.policies[i] = new
            revision += 1
        default:
            throw HelperError.refused("no such call")
        }
        let s = try await status()
        // As the helper's JSON: its times are not Swift's.
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return try e.encode(s)
    }
}
