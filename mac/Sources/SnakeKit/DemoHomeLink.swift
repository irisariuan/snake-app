import Foundation

/// A sample of this Mac as the link between iCloud and a home device.
extension DemoHelper {
    /// For pictures: SNAKE_TEST_LINK=on, key (another device has to hand over
    /// its key) or other (only another Mac can go on). Else it is off.
    static func sampleHomeLink() -> HomeLinkView {
        var v = HomeLinkView()
        guard let state = ProcessInfo.processInfo.environment["SNAKE_TEST_LINK"] else { return v }
        (v.home, v.addr, v.on, v.hasKey) = ("Home PC", "192.168.50.20:7447", true, true)
        v.last = Date(timeIntervalSinceNow: -240)
        switch state {
        case "key":
            (v.hasKey, v.last) = (false, nil)
            (v.problem, v.needs, v.keyFrom) = ("this device does not have the key for what your devices share", "key", "Pixel")
        case "other":
            (v.problem, v.needs, v.linkName) = ("another device is the link to iCloud", "link", "Studio")
        default:
            (v.here, v.home) = (true, "Mac")
            v.notes = [.init(id: "1", at: Date(timeIntervalSinceNow: -3600), kind: "policy_twice", name: "Work", copy: "Work (Pixel)")]
        }
        return v
    }

    public func homeLinkCall(_ method: String, _ path: String, body: Data?, timeout: Int) async throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        func linked(_ home: String, here: Bool = false) {
            homeLinkView = HomeLinkView()
            (homeLinkView.home, homeLinkView.on, homeLinkView.hasKey, homeLinkView.here) = (home, true, true, here)
            if !here { homeLinkView.addr = "192.168.50.20:7447" }
        }
        switch (method, path) {
        case ("GET", "/nearby"):
            return try e.encode([PairServer(name: "Home PC", addr: "192.168.50.20:7447")])
        case ("POST", "/pair"), ("POST", "/key/take"):
            return try e.encode(PairJoin(id: "demo", enter: true))
        case ("POST", "/key/give"):
            homeKeyAsked = 0
            var p = try await serverPairStart(name: "")
            (p.addresses, p.qr, p.nearby) = ([], nil, false)
            pairing = p
            return try e.encode(p)
        case ("GET", "/key/give"):
            homeKeyAsked += 1
            var p = pairing ?? ServerPairing(id: "", state: .canceled)
            if p.state == .waiting, homeKeyAsked >= 6 { (p.state, p.device) = (.done, "Surface") }
            pairing = p
            return try e.encode(p)
        case ("POST", let p) where p.hasPrefix("/key/give/"):
            pairing?.state = .canceled
            return try e.encode(pairing ?? ServerPairing(id: "", state: .canceled))
        case ("POST", let p) where p.hasSuffix("/answer"):
            linked("Home PC")
        case ("POST", "/here"):
            linked("Mac", here: true)
        case ("PUT", "/link"):
            (homeLinkView.problem, homeLinkView.needs, homeLinkView.linkName) = (nil, nil, nil)
        case ("PUT", _):
            struct Q: Decodable { var on: Bool?, addr: String? }
            let q = try JSONDecoder().decode(Q.self, from: body ?? Data("{}".utf8))
            if let on = q.on { homeLinkView.on = on }
            if let addr = q.addr { homeLinkView.addr = addr }
        case ("DELETE", _):
            homeLinkView = HomeLinkView()
        case ("POST", "/notes/clear"):
            homeLinkView.notes = []
        case ("POST", "/link/join"):
            guard homeLinkView.needs == nil else { break }
            homeLinkView.last = Date()
            var said = try JSONDecoder().decode(SyncFields.self, from: e.encode(homeLinkView))
            said["joined"] = .bool(true)
            return try e.encode(said)
        default: break
        }
        return try e.encode(homeLinkView)
    }
}
