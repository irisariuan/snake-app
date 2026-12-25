import Foundation
import SnakeMobile

/// A check the app runs on itself when started with SNAKE_SELFTEST
/// (CI does, in the Simulator): the app's own core must read, check and
/// save a configuration. With SNAKE_SELFTEST=core the real routing core
/// has to be inside; then it also has to refuse a wrong configuration
/// and say where a connection would go. The result is written to
/// Documents/selftest.txt.
enum SelfTest {
    static var wanted: String? { ProcessInfo.processInfo.environment["SNAKE_SELFTEST"] }

    // Keys made for this test only; no server knows them.
    static let wireGuard = """
        [Interface]
        PrivateKey = YAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=
        Address = 10.9.0.2/32
        DNS = 10.9.0.1

        [Peer]
        PublicKey = xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=
        AllowedIPs = 0.0.0.0/0
        Endpoint = 192.0.2.1:51820
        """

    /// The core in this process, without the extension around it.
    private struct Direct: CoreTransport {
        let core: TunnelCore
        func call(_ request: CoreRequest, timeout: Int) async throws -> CoreReply {
            let core = core
            return await Task.detached { core.call(request) }.value
        }
    }

    /// Collects the core's log lines from any thread.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
    }

    /// With SNAKE_SELFTEST_OVPN (an OpenVPN profile, base64): the core
    /// routes in this process and has to connect that tunnel. CI gives
    /// the profile of an OpenVPN server it runs on the Mac itself, which
    /// the Simulator reaches at 127.0.0.1 through "lo0". The server
    /// wants the user alice with the password secret.
    private static func openVPN(profile: String) async -> (ok: Bool, detail: String, log: [String]) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-ovpn-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let log = Log()
        func notes() -> [String] { log.all.suffix(25).map { "    core: \($0)" } }
        do {
            let core = try TunnelCore.open(directory: dir) { log.add($0) }
            let helper = TransportHelper(transport: Direct(core: core))
            var c = try await helper.config()
            var t = c.addTunnel(fileName: "Work.ovpn", text: profile)
            t.username = "alice"
            t.password = "secret"
            c.tunnels[c.tunnels.count - 1] = t
            var p = c.newPolicy()
            p.name = "Work"
            p.tunnels = [t.id]
            p.cidrs = ["10.77.0.0/24"]
            c.policies = [p]
            _ = try await helper.setConfig(c)
            core.setNetwork(name: "lo0", index: Int(if_nametoindex("lo0")), resolvers: ["127.0.0.1"])
            try await Task.detached { try core.start { _ in } }.value
            var last: TunnelStatus?
            for _ in 0..<60 {
                last = try await helper.status().tunnels.first
                if last?.running == true { break }
                try await Task.sleep(for: .milliseconds(500))
            }
            core.stop()
            return (last?.running == true, last?.error ?? "", notes())
        } catch {
            return (false, "\(error)", notes())
        }
    }

    static func run() async {
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            lines.append("\(ok ? "ok  " : "FAIL") \(name)\(detail.isEmpty ? "" : ": \(detail)")")
            if !ok { failed = true }
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let real = TunnelCore.available
        lines.append("core: \(real ? "built in, version \(TunnelCore.version)" : "not built in")")
        lines.append("app group container: \(SnakeShared.hasGroupContainer ? "yes" : "no")")
        if wanted == "core" { check("the routing core is inside the app", real) }
        let helper = TransportHelper(transport: LocalCore.make(directory: dir))
        do {
            let first = try await helper.status()
            lines.append("openvpn: \(first.openvpn == true ? "built in" : "not built in")")
            let empty = try await helper.config()
            check("a new configuration is empty", empty.tunnels.isEmpty && empty.policies.isEmpty)

            var c = empty
            let t = c.addTunnel(fileName: "Tokyo.conf", text: wireGuard)
            var p = c.newPolicy()
            p.name = "Work"
            p.tunnels = [t.id]
            p.domains = ["example.org"]
            c.policies = [p]
            let status = try await helper.setConfig(c)
            check("a configuration is saved", status.tunnels.map(\.id) == ["tokyo"], "\(status.tunnels.map(\.id))")
            check("nothing runs while the VPN is off", status.tunnels.allSatisfy { !$0.running })
            let back = try await helper.config()
            check("the saved configuration reads back", back.policies.first?.domains == ["example.org"]
                && back.policies.first?.killSwitch == true && back.tunnels.first?.conf == wireGuard)

            if real {
                let v = try await helper.test(appPath: "", name: "www.example.org", address: "")
                check("the core matches a site to its policy", v.matched && v.policyName == "Work" && v.tunnels == ["tokyo"],
                      "\(v)")
                let other = try await helper.test(appPath: "", name: "example.com", address: "")
                check("another site matches no policy", !other.matched)
                var bad = c
                bad.policies[0].tunnels = ["nowhere"]
                do {
                    _ = try await helper.setConfig(bad)
                    check("the core refuses an unknown tunnel", false, "it was accepted")
                } catch {
                    check("the core refuses an unknown tunnel", true, error.localizedDescription)
                }
                let kept = try await helper.config()
                check("a refused configuration changes nothing", kept == back)

                // What the core adds to settings with rules for sites must
                // not keep the app from saving them again.
                var sites = kept
                sites.policies[0].mitm = ["example.org"]
                _ = try await helper.setConfig(sites)
                for on in [true, false] {
                    sites = try await helper.config()
                    sites.intercepts.isOn = on
                    sites.policies[0].enabled = !on
                    _ = try await helper.setConfig(sites)
                }
                sites = try await helper.config()
                check("settings with rules for sites are saved again", !sites.intercepts.isOn
                    && sites.policies[0].enabled && sites.policies[0].mitm == ["example.org"])
            }
        } catch {
            check("the core answers", false, "\(error)")
        }
        if real, let text = ProcessInfo.processInfo.environment["SNAKE_SELFTEST_OVPN"], !text.isEmpty,
           let data = Data(base64Encoded: text), let profile = String(data: data, encoding: .utf8) {
            let r = await openVPN(profile: profile)
            check("an OpenVPN tunnel connects", r.ok, r.detail)
            lines.append(contentsOf: r.log)
        }
        lines.append("RESULT \(failed ? "fail" : "pass")")
        let out = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("selftest.txt")
        try? (lines.joined(separator: "\n") + "\n").write(to: out, atomically: true, encoding: .utf8)
    }
}
