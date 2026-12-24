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
        #expect(m.title == "Alone" && m.symbol == "exclamationmark.shield")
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
        #expect(MenuSummary(status: home).title == "With My Router, at Home")
        #expect(MenuSummary(status: home).symbol == "checkmark.shield")
        // The state the menu bar icon shows.
        #expect(none.state == .noHelper && m.state == .trouble && MenuSummary(status: ok).state == .routing)
        #expect(MenuSummary(status: stopped).state == .off && MenuSummary(status: home).state == .atHome)
        // Alone, the Mac's own tunnels work at a saved router too.
        var alone = home
        alone.mode = Mode.isolated
        #expect(MenuSummary(status: alone).state != .atHome)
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

    @Test func noAnswer() throws {
        let json = #"[{"time":"2026-12-16T08:00:00Z","network":"tcp","app":{},"dst":"203.0.113.9:443","verdict":{"action":"router","matched":true},"via":"router:Home","no_answer":true},{"time":"2026-12-16T08:00:00Z","network":"tcp","app":{},"dst":"203.0.113.9:443","verdict":{"action":"direct","matched":false},"via":"direct"}]"#
        let r = try GoTime.decoder().decode([FlowRecord].self, from: Data(json.utf8))
        #expect(r[0].hasNoAnswer)
        #expect(!r[1].hasNoAnswer)
    }

    @Test func ways() throws {
        let rec = #"[{"time":"2026-12-16T08:00:00Z","network":"tcp","app":{},"dst":"203.0.113.9:443","verdict":{"action":"router","matched":true},"via":"router:Snakey Tunnel","straight":true,"way":"Connected straight to the server of “Snakey Tunnel”"},{"time":"2026-12-16T08:00:00Z","network":"udp","app":{},"dst":"192.168.1.1:53","verdict":{"action":"direct","matched":false},"via":"direct","lookup":true},{"time":"2026-12-16T08:00:00Z","network":"tcp","app":{},"dst":"203.0.113.9:443","verdict":{"action":"tunnel","matched":true},"via":"wg","way":"Connected to tunnel “WG”","error":"no answer"}]"#
        let r = try GoTime.decoder().decode([FlowRecord].self, from: Data(rec.utf8))
        #expect(r[0].straight == true)
        #expect(PolicyWayText.went(r[0]) == "Connected straight to the server of “Snakey Tunnel”")
        #expect(PolicyWayText.went(r[1]) == nil)
        #expect(PolicyWayText.went(r[2]) == nil)

        let st = #"{"version":"t","mode":"connected","interface":"utun7","tunnels":[],"policies":[{"id":1,"state":"router","router":"Home","router_policy":"Snakey Tunnel","text":"Connected through router “Home” to “Snakey Tunnel”"},{"id":2,"state":"off","text":"Off"}],"stats":{"Direct":0,"Tunnel":0,"Blocked":0,"Failed":0,"DNS":0}}"#
        var status = try GoTime.decoder().decode(HelperStatus.self, from: Data(st.utf8))
        #expect(status.way(of: 1)?.routerPolicy == "Snakey Tunnel")
        var c = ClientConfig()
        c.policies = [Policy(id: 1, name: "A"), Policy(id: 2, name: "B"), Policy(id: 3, name: "C", enabled: false)]
        #expect(PolicyWayText.line(c.policies[0], config: c, status: status, profile: nil) == "Connected through router “Home” to “Snakey Tunnel”")
        // Just switched on here: the helper has not said yet.
        #expect(PolicyWayText.line(c.policies[1], config: c, status: status, profile: nil) == "Connecting")
        // Switched off here: off at once.
        #expect(PolicyWayText.line(c.policies[2], config: c, status: status, profile: nil) == "Off")
        status.paused = PauseStatus()
        #expect(PolicyWayText.line(c.policies[0], config: c, status: status, profile: nil) == "Paused")
        #expect(PolicyWayText.line(c.policies[0], config: c, status: nil, profile: nil) == nil)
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
        #expect(c.tunnelID(for: "Direct") == "direct-2" && c.tunnelID(for: "block") == "block-2")
        let t = c.addTunnel(fileName: "/tmp/Home Office.conf", text: "[Interface]\n")
        #expect(t.id == "home-office" && t.type == "wireguard" && t.name == "Home Office")
        let u = c.addTunnel(fileName: "home office.ovpn", text: "client\n")
        #expect(u.id == "home-office-2" && u.type == "openvpn")
        #expect(c.nextPolicyID == 1)
        let p = c.newPolicy()
        #expect(p.id == 1 && p.killSwitch == true && p.kind == .tunnel)
        #expect(p.leak?.blockDoT == true && p.leak?.blockDoH == true && p.leak?.webRTC == true)
        #expect(String(decoding: try! JSONEncoder().encode(p), as: UTF8.self).contains("\"kill_switch\":true"))
    }

    @Test func demoLookup() async throws {
        let records = try await DemoHelper().records()
        #expect(records.first?.isLookup == true)
        #expect(records.first?.answers == ["140.82.112.3"])
        #expect(records.dropFirst().allSatisfy { !$0.isLookup })
    }

    /// What Route All Traffic hides in the policy editor stays as typed.
    @Test func hiddenRules() {
        #expect(PolicyRules.hiddenNote(PolicyRules.parse("app:/Applications/Safari.app\n# a note"), lists: 0) == nil)
        let note = PolicyRules.hiddenNote(PolicyRules.parse("app:name:curl\ndrop:ads.example\ncidr:192.168.1.0/24"), lists: 1)
        #expect(note?.contains(": 1 site rule · 1 address range · 1 rule list.") == true)

        let text = "example.com\napp:name:curl\nif:a.example\nthen:route:(\nb.example\n)\nelse:drop:(\nb.example\n)\n"
        #expect(PolicyRules.replacingApps(in: text, with: "app:name:curl") == text)
        let rest = "example.com\nif:a.example\nthen:route:(\nb.example\n)\nelse:drop:(\nb.example\n)"
        #expect(PolicyRules.replacingApps(in: text, with: "app:name:git") == "app:name:git\n\n" + rest)
        #expect(PolicyRules.replacingApps(in: text, with: "") == rest)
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

    /// As TestEncryptedDNSOwnChoice in snake-core (decide/leak_test.go).
    @Test func encryptedDNSOwnChoice() throws {
        var c = ClientConfig()
        c.folders = [Folder(name: "F")]
        var p = Policy(id: 1, name: "P")
        p.folder = "F"
        func dot() -> Bool? { c.effective(p).leak?.blockDoT }
        func above() -> (dot: Bool, doh: Bool, canary: Bool) {
            var q = p
            q.leak = nil
            return c.inheritedDNS(c.effective(q).leak ?? Leak())
        }
        // A value nobody chose for this policy counts only while policies decide.
        var l = Leak()
        l.blockDoT = true
        p.leak = l
        #expect(dot() == true && above().dot == false)
        c.dotMode = .never
        #expect(dot() == nil && above().dot == false)
        c.dotMode = .always
        l.blockDoT = false
        p.leak = l
        #expect(dot() == nil && above().dot == true)
        // One chosen wins, and is saved so.
        l.choose(dot: false)
        p.leak = l
        #expect(dot() == false)
        let json = String(decoding: try JSONEncoder().encode(l), as: UTF8.self)
        #expect(json.contains(#""own_dot":true"#) && json.contains(#""block_dot":false"#))
        l.choose(dot: nil)
        #expect(l.isEmpty)
        // The folder's own choice comes next, also past a value of the
        // policy that nobody chose.
        c.folders[0].leak = Leak()
        c.folders[0].leak?.choose(dot: false)
        c.folders[0].leak?.dohCanary = false
        l.blockDoT = true
        p.leak = l
        #expect(dot() == false && above().dot == false && above().canary == false)
        // The global settings cannot win over the device-wide mode.
        c.folders[0].leak = nil
        c.global = PolicySettings()
        c.global?.leak = Leak()
        c.global?.leak?.choose(dot: false)
        c.global?.leak?.dohCanary = false
        #expect(dot() == nil && above().dot == true && above().canary == true)
    }

    @Test func encryptedDNS() throws {
        var c = ClientConfig()
        #expect(c.dotMode == .policy && c.dohMode == .policy && c.canaryOn)
        var json = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        #expect(!json.contains("block_dot") && !json.contains("doh_canary") && !json.contains("sniff_sni"))
        c.readsServerNames = true
        json = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        #expect(json.contains("\"sniff_sni\":true"))
        #expect(try JSONDecoder().decode(ClientConfig.self, from: Data(json.utf8)).readsServerNames)
        c.readsServerNames = false
        #expect(c.sniffSNI == nil)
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
        // The switch keeps a depth that was written.
        let deep = ["children[depth=2]:name:code", "[tag=a]:Children[depth=1]: name:x"]
        #expect(AppRules.allHaveChildren(deep))
        #expect(AppRules.setChildren(deep, true) == ["children[depth=2]:name:code", "[tag=a]:Children[depth=1]:name:x"])
        #expect(AppRules.setChildren(deep, false) == ["name:code", "[tag=a]:name:x"])
        #expect(!AppRules.hasChildren("children[ab]") && !AppRules.hasChildren("children"))
        #expect(!PolicyRules.isAppSite("app[tag=a]:children[depth=2]:code", mode: .any))
        #expect(PolicyRules.isAppSite("app[tag=a]:children[0-9].example.com", mode: .any))
        let line = RuleCheck.local("app:children[depth=2]:name:code", mode: .apps, cursor: nil).lines[0]
        #expect(line.error == nil && line.parts.map(\.len) == [4, 18, 5, 4])
    }

    /// Options of app lines, and sites for one app.
    @Test func appSites() {
        var p = Policy(id: 1, name: "p")
        p.apps = ["[route=false,tag=web]:/Applications/Safari.app", "[tag=web]:Google Chrome", "name:git"]
        p.excludeApps = ["curl"]
        p.domains = ["app[tag=web]:youtube.com", "app:(name:ssh):192.0.2.1", "app[tag=web]:/^a/", "app[tag=web]:cidr:192.0.2.0/24", "example.com"]
        p.cidrs = ["203.0.113.0/24"]

        // Two boxes (Mac): kept as written.
        let apps = PolicyRules.appsText(of: p), sites = PolicyRules.sitesText(of: p)
        #expect(apps == "app[route=false,tag=web]:/Applications/Safari.app\napp[tag=web]:Google Chrome\napp:name:git\n!app:curl")
        #expect(sites.hasPrefix("app[tag=web]:youtube.com\napp:(name:ssh):192.0.2.1\n"))
        var back = Policy(id: 1, name: "p")
        #expect(PolicyRules.apply(PolicyRules.parse(apps, mode: .apps) + PolicyRules.parse(sites, mode: .sites), to: &back))
        #expect(back.apps == p.apps && back.excludeApps == p.excludeApps && back.domains == p.domains && back.cidrs == p.cidrs)

        // One text (iPhone): the same rules, written so neither kind reads as the other.
        back = Policy(id: 1, name: "p")
        #expect(PolicyRules.apply(PolicyRules.parse(PolicyRules.text(of: p)), to: &back))
        #expect(back.apps == ["[route=false,tag=web]:/Applications/Safari.app", "[tag=web]:name:Google Chrome", "name:git"])
        #expect(back.domains == ["app[tag=web]:youtube.com", "app:(name:ssh):192.0.2.1", "app[tag=web]:re:^a", "app[tag=web]:cidr:192.0.2.0/24", "example.com"])
        // Saving again changes nothing more.
        #expect(PolicyRules.text(of: back) == PolicyRules.text(of: p))

        #expect(PolicyRules.parse("app:(old) tool")[0].kind == .app)
        #expect(PolicyRules.parse("app[tag=a;route=false]:Safari")[0].kind == .app)
        #expect(PolicyRules.parse("app[tag=a").allSatisfy { $0.kind == .site })
        #expect(PolicyRules.parse("!app[tag=a]:curl", mode: .apps)[0].kind == .leftOut)
        #expect(PolicyRules.parse("app[Tag=a]:name:x", mode: .sites)[0].kind == .site)
        #expect(PolicyRules.parse("app:name:x", mode: .sites)[0].kind == .app)

        // A site line in the Apps box would match nothing: refused.
        #expect(PolicyRules.parse("app:(name:curl):example.com", mode: .apps)[0].problem != nil)
        #expect(PolicyRules.parse("app:(old) tool", mode: .apps)[0].problem == nil)
        var odd = Policy(id: 1, name: "p")
        odd.apps = ["(old):tool.com"]
        #expect(PolicyRules.parse(PolicyRules.text(of: odd))[0].kind == .app)
        #expect(AppRules.setChildren(["[tag=a]curl", "[Cc]url"], true) == ["[tag=a]curl", "children:[Cc]url"])
        #expect(AppRules.setChildren(["(name:curl):example.com", "(old) tool"], true) == ["(name:curl):example.com", "children:(old) tool"])

        // The children switch leaves the options in front.
        let rules = PolicyRules.appRules(in: apps)
        let on = AppRules.setChildren(rules, true)
        #expect(on[0] == "[route=false,tag=web]:children:/Applications/Safari.app" && AppRules.allHaveChildren(on))
        #expect(AppRules.setChildren(on, false) == rules)
        #expect(PolicyRules.replacingAppRules(in: apps, with: on).hasPrefix("app[route=false,tag=web]:children:/App"))

        for mode in [RuleCheck.Mode.any, .apps, .sites] {
            for n in 0...apps.count {
                let text = String(apps.prefix(n))
                for l in RuleCheck.local(text, mode: mode, cursor: n).lines {
                    let len = text.components(separatedBy: "\n")[l.line - 1].utf16.count
                    #expect(l.parts.allSatisfy { $0.start >= 0 && $0.len >= 0 && $0.start + $0.len <= len })
                }
            }
        }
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

    /// Settings go back on the revision they were read at, and not at all
    /// when some of them would get lost.
    @Test func configKeepsItsRevision() async throws {
        var c = ClientConfig()
        c.revision = "a b-1"
        let server = try OneShotServer(reply: "HTTP/1.0 409 Conflict\r\n\r\n{\"error\":\"changed\"}\n")
        await #expect(throws: HelperError.refused("changed")) { _ = try await HelperClient(socketPath: server.path).setConfig(c) }
        #expect(server.request.hasPrefix("PUT /v1/config?revision=a%20b%2D1 HTTP/1.0\r\n"))
        #expect(!server.request.contains(#""revision""#) && !server.request.contains(#""newer""#))
        c.newer = true
        do {
            _ = try await HelperClient(socketPath: "/tmp/snake-no-such.sock").setConfig(c)
            Issue.record("saved")
        } catch HelperError.refused(let why) {
            #expect(why.contains("update Snake"))
        }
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
        #expect(try await d.records().count == 6)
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
        c.revision = nil // saved again and again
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
        #expect(s.home?.state == HomeStatus.away)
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

@Test func watchesRoutersAsTheHelperDoes() {
    var c = ClientConfig()
    #expect(!c.watchesRouters)
    c.mode = Mode.connected
    #expect(c.watchesRouters)
    c.mode = Mode.isolated
    var p = Policy(id: 1, name: "Work")
    p.action = "via"
    c.policies = [p]
    #expect(c.watchesRouters)
    c.policies = []
    c.profiles = [Profile(id: 1, name: "Home")]
    #expect(!c.watchesRouters)
    c.profiles[0].routers = ["key"]
    #expect(c.watchesRouters)
    c.profiles = []
    // Alone: its policies can be chosen only after they were seen.
    c.routers = [RouterLink(key: "key")]
    #expect(c.watchesRouters)
}

@Test func routerPoliciesAreKnownAwayToo() throws {
    var s = try GoTime.decoder().decode(HelperStatus.self, from: fixture("status-home"))
    #expect(s.routerPolicies == ["office": ["Guests"]])
    let here = RouterLink(key: s.home?.key ?? "")
    let live = s.home?.policies.map(\.name) ?? []
    var office = RouterLink(key: "office"), silent = RouterLink(key: "silent")
    s.routerPolicies = [here.key: ["Old"], "office": ["Guests"], "silent": []]
    // On its network the live list wins; elsewhere the last one.
    #expect(!live.isEmpty && s.offered(by: here) == live)
    #expect(s.offered(by: office) == ["Guests"])
    #expect(s.offered(byAnyOf: [here, office, office]) == live + ["Guests"])
    // It offers none, which is not the same as not seen yet.
    #expect(s.offered(by: silent) == [])
    s.routerPolicies = nil
    #expect(s.offered(by: office) == nil)
    // An older helper: what the app itself noted.
    office.offered = ["Noted"]
    silent.offered = nil
    #expect(s.offered(by: office) == ["Noted"] && s.offered(by: silent) == nil)
    s.home = nil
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

    @Test func snakeyCobraAndPassthrough() {
        var t = Tunnel(id: "s", name: "S", type: TunnelType.snakey,
                       conf: #"{"pin":"p","mamba":{"addr":"a:7443","server_key":"s","key":"k","pub":"P"},"cobra":{"addr":"a:7443"},"quic":{"addr":"a:443"}}"#)
        #expect(t.snakeyProtocols == [.mamba, .cobra, .quic])
        #expect(SnakeyProtocol(name: "Cobra") == .cobra && SnakeyProtocol.cobra.name == "Cobra")
        #expect(t.setSnakeyProtocol(.cobra) && t.conf.contains(#""cobra""#) && t.snakeyProtocol == .cobra)
        #expect(t.snakeyPassthrough == false)
        #expect(t.setSnakeyPassthrough(true) && t.snakeyPassthrough == true && t.conf.contains("passthrough"))
        #expect(t.setSnakeyPassthrough(false) && t.snakeyPassthrough == false && !t.conf.contains("passthrough"))
        // Cobra alone keeps the shared Mamba key.
        let cobraOnly = Tunnel(id: "c", name: "C", type: TunnelType.snakey, conf: #"{"cobra":{"addr":"a:1","pub":"CP"}}"#)
        #expect(cobraOnly.snakeyMambaKey == "CP" && cobraOnly.snakeyPassthrough == false)
        // So does Krait.
        let kraitOnly = Tunnel(id: "k", name: "K", type: TunnelType.snakey, conf: #"{"krait":{"meet":"https://m.example","room":"r","pub":"KP"},"transports":["krait"]}"#)
        #expect(kraitOnly.snakeyProtocol == .krait && kraitOnly.snakeyMambaKey == "KP" && kraitOnly.snakeyPassthrough == false)
        #expect(SnakeyProtocol(name: "Krait") == .krait && SnakeyProtocol.krait.name == "Krait")
        // Viper alone: no passthrough to set.
        var viper = Tunnel(id: "v", name: "V", type: TunnelType.snakey, conf: #"{"quic":{"addr":"a:1"}}"#)
        let set = viper.setSnakeyPassthrough(true)
        #expect(viper.snakeyPassthrough == nil && !set)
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
    @Test func aForgottenRouterLeavesPoliciesAndProfiles() {
        var c = ClientConfig()
        c.mode = Mode.connected
        c.saveRouter(RouterLink(key: "k1"))
        c.saveRouter(RouterLink(key: "k2"))
        func policy(_ id: Int, _ tunnels: [String], _ change: (inout Policy) -> Void) -> Policy {
            var p = Policy(id: id, name: "p\(id)")
            p.tunnels = tunnels
            change(&p)
            return p
        }
        func via(_ p: inout Policy, _ key: String, block: Bool) {
            p.awayAction = .via
            p.via = key
            p.viaFallback = block ? "block" : nil
        }
        let other = policy(7, []) { via(&$0, "k2", block: true) }
        c.policies = [
            policy(1, ["t"]) { $0.atRouters = ["k1": Place(action: .direct), "k2": Place(action: .via, via: "k1")]; $0.otherRouters = Place(action: .direct) },
            policy(2, ["t"]) { via(&$0, "k1", block: true); $0.killSwitch = false },
            policy(3, ["t"]) { via(&$0, "k1", block: false) },
            policy(4, []) { via(&$0, "k1", block: true); $0.atRouters = ["k2": Place(action: .routerPolicy, routerPolicy: "X")] },
            policy(5, []) { via(&$0, "k1", block: false) },
            policy(6, []) { $0.killSwitch = true; $0.atRouters = ["k1": Place(action: .routerPolicy, routerPolicy: "X")] },
            other,
        ]
        var home = Profile(id: 1, name: "Home")
        home.policies = [1, 2, 3, 4, 5, 6, 7]
        home.routers = ["k1", "k2"]
        c.profiles = [home]
        c.forgetRouter(key: "k1")
        let p = c.policies
        #expect(c.routers.map(\.key) == ["k2"])
        #expect(c.profiles[0].policies == home.policies && c.profiles[0].routers == ["k2"])
        // Its tunnels, not what "other routers" says, which is out directly.
        #expect(p[0].atRouters == ["k2": Place(action: .tunnel)] && p[0].otherRouters?.kind == .direct)
        // Blocked without the router before: the kill switch now.
        #expect(p[1].awayAction == .tunnel && p[1].killSwitch == true && p[1].viaFallback == nil && p[1].otherRouters?.kind == .tunnel)
        #expect(p[2].awayAction == .tunnel && p[2].killSwitch == nil)
        // No tunnels: never out directly where it was not allowed to.
        #expect(p[3].awayAction == .block && p[3].atRouters?["k2"]?.kind == .routerPolicy)
        #expect(p[4].awayAction == .direct && p[4].via == nil)
        #expect(p[5].awayAction == .block && p[5].atRouters == nil && p[5].otherRouters?.kind == .routerDecides)
        #expect(p[6] == other)
    }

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
        #expect(Tags.split("客厅，书房、Wi-Fi 7") == ["客厅", "书房", "Wi-Fi 7"])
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
        #expect(c.place(of: plain, at: "O").kind == .tunnel)
        c.mode = Mode.connected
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
        fl.webRTC = true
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
        #expect(e.tunnels == ["f"] && e.killSwitch == false && e.leak?.blockDoT == false && e.leak?.blockQUIC == true && e.leak?.webRTC == true)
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
        let ask = try await d.copies()
        #expect(ask.enter == 4 && ask.policies.isEmpty)
        let wrong = try await d.copies(icons: [0, 0, 0, 0])
        #expect(wrong.enter == 4 && wrong.problem != nil)
        let got = try await d.copies(icons: [42, 62, 10, 52])
        #expect(got.enter == nil && got.router == "Flat" && got.policies.map(\.name) == ["Streaming", "Office Network"])
        let pols = try await d.copyPolicies(names: ["Office Network"], id: got.id)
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

    /// Each profile keeps its own on/off per policy (snake-core
    /// config.On / validateProfiles).
    @Test func profileSwitches() throws {
        var c = ClientConfig()
        c.policies = [Policy(id: 1, name: "A"), Policy(id: 2, name: "B", enabled: false)]
        var p = c.addProfile(name: "Home")
        p.policies = [1, 2]
        c.profiles = [p]
        // An older app's config: B was switched off, so it leaves Home.
        c.adoptProfileSwitches()
        #expect(c.profiles[0].policies == [1] && c.profileSwitches == true)
        // Adopted once: a later call keeps what the profile has.
        c.profiles[0].policies = [1, 2]
        c.adoptProfileSwitches()
        #expect(c.profiles[0].policies == [1, 2])
        // A switch changes the profile, not the policy's own switch.
        c.setOn(false, policy: 1, in: p.id)
        #expect(!c.isOn(1, in: p.id) && c.policies[0].enabled)
        c.setOn(true, policy: 1, in: p.id)
        #expect(c.isOn(1, in: p.id) && c.isOn(2, in: p.id))
        // No profile runs: the policy's own switch.
        #expect(c.isOn(1, in: nil) && !c.isOn(2, in: nil))
        c.setOn(true, policy: 2, in: nil)
        #expect(c.policies[1].enabled)
        // A folder that is off turns it off in every profile.
        var f = Folder(name: "F")
        f.off = true
        c.folders = [f]
        c.policies[1].folder = "F"
        #expect(!c.folderOn(c.policies[1]) && c.policiesOn(in: p.id) == 1)
        let text = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        #expect(text.contains(#""profile_switches":true"#))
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

    /// A tunnel that is the only way of a policy is in use, also when the
    /// policy does not name it: it must not go out directly for a deleted one.
    @Test func aTunnelThatIsTheOnlyWayIsInUse() {
        var c = ClientConfig()
        c.tunnels = ["home", "spare"].map { Tunnel(id: $0, name: $0, type: TunnelType.wireGuard, conf: "x") }
        c.routers = [RouterLink(key: "k", name: "Flat")]
        c.routers[0].tunnel = "home"
        var p = Policy(id: 1, name: "Via")
        p.awayAction = .via
        p.via = "k"
        c.policies = [p]
        #expect(c.policies(keeping: "home").names == ["Via"] && !c.policies(keeping: "home").byName)
        #expect(c.policies(keeping: "spare").names.isEmpty)
        // Its traffic would be blocked for good.
        c.policies[0].viaFallback = "block"
        c.policies[0].tunnels = ["spare"]
        #expect(c.policies(keeping: "home").names == ["Via"])
        // Its own tunnels carry it on, unless they are off.
        c.policies[0].viaFallback = nil
        #expect(c.policies(keeping: "home").names.isEmpty && c.policies(using: "home") == ["Via"])
        #expect(c.policies(keeping: "spare").names == ["Via"] && c.policies(keeping: "spare").byName)
        c.tunnels[1].enabled = false
        #expect(c.policies(keeping: "home").names == ["Via"])
        c.tunnels[1].enabled = true
        // Only at another router's network.
        c.policies[0] = Policy(id: 1, name: "There")
        c.policies[0].awayAction = .direct
        c.policies[0].otherRouters = Place(action: .via, via: "k")
        #expect(c.policies(keeping: "home").names == ["There"])
        // From the Default page: as long as it is the last one there.
        c.policies[0] = Policy(id: 1, name: "Default")
        c.global = PolicySettings()
        c.global?.tunnels = ["home", "spare"]
        #expect(c.policies(keeping: "home").names.isEmpty && c.policies(using: "home") == ["Default"])
        c.global?.tunnels = ["home"]
        #expect(c.policies(keeping: "home").names == ["Default"])
        // A list that no place uses keeps nothing.
        c.policies[0].awayAction = .direct
        c.policies[0].tunnels = ["home"]
        #expect(c.policies(keeping: "home").names.isEmpty && c.policies(using: "home").isEmpty)
    }

    /// With the sync a tunnel can be deleted while policies use it: one that
    /// reached a router through it is blocked then, until another way is chosen.
    @Test func aDeletedTunnelToARouterBlocks() {
        var c = ClientConfig()
        c.tunnels = ["home", "spare"].map { Tunnel(id: $0, name: $0, type: TunnelType.wireGuard, conf: "x") }
        c.routers = [RouterLink(key: "k", name: "Flat")]
        c.routers[0].tunnel = "home"
        c.policies = (1...2).map { i in
            var p = Policy(id: i, name: "P\(i)")
            p.awayAction = .via
            p.via = "k"
            return p
        }
        c.policies[1].tunnels = ["spare"]
        let old = c
        c.removeTunnel(id: "home", leaving: Missing(kind: Missing.tunnel, id: "home", name: "home", type: TunnelType.wireGuard))
        #expect(c.policies.map(\.missing) == [[Missing(kind: Missing.choice)], nil])
        #expect(c.effective(c.policies[0]).killSwitch == true)
        // The save's own tidying leaves it; another way settles it.
        c.tidyMissing(since: old)
        #expect(c.policies[0].missing != nil)
        let blocked = c
        c.policies[0].tunnels = ["spare"]
        c.tidyMissing(since: blocked)
        #expect(c.policies[0].missing == nil)
    }

    /// Return in the rule editor is a new line until a word is started, and
    /// an open list follows what is typed.
    @Test func suggestionsWhileTyping() {
        for (text, fits) in [("", true), ("drop:or:(", true), ("a.com\nor:(b.com, ", true), ("if:a.com;", true),
                             ("drop[type=reject;", false), ("drop:", false), ("drop[ttl=1h]:or:(", true)] {
            #expect(RuleCompletion.newLineFits(text, at: text.utf16.count) == fits, "\(text)")
        }
        let items = ["drop:", "drop[", "or:("].map { RuleItem(text: $0, kind: "keyword") }
        #expect(RuleCompletion.goingOn(items, from: "DR").map(\.text) == ["drop:", "drop["])
        #expect(RuleCompletion.goingOn(items, from: "or:(").isEmpty)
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

        func offered(_ text: String) -> [String] {
            RuleCheck.local(text, mode: .any, cursor: text.utf16.count).completion?.items.map(\.text) ?? []
        }
        #expect(offered("dr") == ["drop:", "drop["])
        #expect(offered("x.example\nDrop[") == ["type=", "blockDNS=", "ttl="])
        #expect(offered("drop[type=pretend;b") == ["blockDNS="])
        #expect(offered("drop[type=") == ["reject", "pretend"])
        #expect(offered("route[") == ["ttl="])
        #expect(offered("route[type=").isEmpty && offered("drop[type=reject]:").isEmpty)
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

    /// 1, folder A (2, folder B (3, folder C (4))), 5: three folders deep.
    func nested() -> ClientConfig {
        var c = ClientConfig()
        var p2 = Policy(id: 2, name: "2"); p2.folder = "A"
        var p3 = Policy(id: 3, name: "3"); p3.folder = "B"
        var p4 = Policy(id: 4, name: "4"); p4.folder = "C"
        c.policies = [Policy(id: 1, name: "1"), p2, p3, p4, Policy(id: 5, name: "5")]
        var b = Folder(name: "B"); b.parent = "A"
        var cc = Folder(name: "C"); cc.parent = "B"
        c.folders = [Folder(name: "A"), b, cc]
        return c
    }

    static let h = 40.0  // every row is this high in these tests

    /// The rows on screen, each 40 high.
    func boxes(_ c: ClientConfig, closed: Set<String> = []) -> [PolicyRowBox] {
        PolicyTree(c).shown(closed: closed).enumerated().map { i, r in
            PolicyRowBox(row: r.row, depth: r.depth, minY: Double(i) * Self.h, maxY: Double(i + 1) * Self.h)
        }
    }

    /// The pointer's height: `part` (0 top to 1 bottom) of the row `over`.
    func y(_ c: ClientConfig, _ over: PolicyListRow, _ part: Double, closed: Set<String> = []) -> Double {
        let b = boxes(c, closed: closed).first { $0.row == over }!
        return b.minY + part * Self.h
    }

    /// The plan for dragging `item` with the pointer on `part` of `over`.
    func plan(_ c: ClientConfig, _ item: PolicyListRow, over: PolicyListRow, _ part: Double,
              closed: Set<String> = []) -> PolicyDropPlan {
        PolicyTree(c).plan(dragging: item, boxes: boxes(c, closed: closed), y: y(c, over, part, closed: closed))!
    }

    /// Drops `item` with the pointer on `part` of `over`; the new list as text.
    func drop(_ c: ClientConfig, _ item: PolicyListRow, over: PolicyListRow, _ part: Double,
              closed: Set<String> = []) -> String {
        var c = c
        let p = plan(c, item, over: over, part, closed: closed)
        c.move(item, into: p.folder, at: p.index)
        return shape(c)
    }

    /// Rows as text: a folder as "F[" … "]", a policy by its id.
    func shape(_ c: ClientConfig) -> String {
        let t = PolicyTree(c)
        func walk(_ folder: String?) -> String {
            t.rows(in: folder).map {
                switch $0 {
                case .policy(let id): return String(id)
                case .folder(let f): return f + "[" + walk(f) + "]"
                }
            }.joined(separator: " ")
        }
        return walk(nil)
    }

    @Test func treeFollowsTheConfig() {
        let c = sample()
        #expect(shape(c) == "1 F[2 3] 4 G[5] E[]")
        #expect(PolicyTree(c).shown(closed: ["F"]).map(\.row) == [.policy(1), .folder("F"), .policy(4), .folder("G"), .policy(5), .folder("E")])
        #expect(PolicyTree(c).shown().map(\.depth) == [0, 0, 1, 1, 0, 0, 1, 0])
        #expect(shape(nested()) == "1 A[2 B[3 C[4]]] 5")
        #expect(PolicyTree(nested()).path(of: .policy(4)) == ["A", "B", "C"])
    }

    @Test func routerTunnelsShowTheirType() {
        for (id, type) in [("wgc1", "WireGuard"), ("wgx12", "WireGuard"), ("ovpnc5", "OpenVPN"), ("ovx1", "OpenVPN"), ("skx2", "Snakey")] {
            #expect(Tunnel.routerLabel(id: id, name: "Osaka") == "Osaka (\(type))")
            #expect(Tunnel.routerLabel(id: id, name: "") == "\(id) (\(type))" && Tunnel.routerLabel(id: id) == "\(id) (\(type))")
        }
        // What this app does not know is not guessed.
        #expect(Tunnel.routerLabel(id: "new1", name: "Osaka") == "Osaka" && Tunnel.routerLabel(id: "") == "")
    }

    /// The tunnel picked in a router's policy: written and read as the core
    /// does, dropped with its policy, and looked up only at that router.
    @Test func pickedRouterTunnel() throws {
        var pl = Place(action: .routerPolicy, routerPolicy: "Tokyo", routerTunnel: "wgc3")
        let json = String(decoding: try JSONEncoder().encode(pl), as: UTF8.self)
        #expect(json.contains(#""router_tunnel":"wgc3""#))
        #expect(try JSONDecoder().decode(Place.self, from: Data(json.utf8)) == pl)

        let home = try JSONDecoder().decode(HomeStatus.self, from: Data(#"""
            {"state":"home","key":"K","checked":"2026-12-22T10:00:00Z","policies":[{"id":4,"name":"Tokyo","tag":27,"tunnels":["wgc1","wgc3"],"active":"wgc1",
            "choices":[{"id":9,"tunnel":"wgc3","name":"Osaka","active":"wgc1"}]},{"id":5,"name":"Old","tag":25,"tunnels":["wgc1"]}]}
            """#.utf8))
        let rp = try #require(home.offered(pl, at: "K"))
        #expect(rp.activeLabel == nil && rp.choice("wgc3")?.label == "Osaka (WireGuard)" && rp.choice("wgc3")?.usable == false)
        var inUse = rp
        inUse.active = "wgc3"
        #expect(inUse.activeLabel == "Osaka (WireGuard)")
        #expect(home.offered(pl, at: "") == rp && home.offered(pl, at: "other") == nil)
        #expect(home.policies[1].choices.isEmpty && home.policies[1].activeLabel == nil)

        pl.choose(routerPolicy: "Tokyo")
        #expect(pl.routerTunnel == "wgc3")
        pl.choose(routerPolicy: "Old")
        #expect(pl == Place(action: .routerPolicy, routerPolicy: "Old"))
    }

    @Test func emptyFoldersKeepTheirPlace() {
        var c = sample()
        // E between 1 and F, then first, then inside F after 3.
        c.move(.folder("E"), into: nil, at: 1)
        #expect(shape(c) == "1 E[] F[2 3] 4 G[5]")
        #expect(c.folders.first { $0.name == "E" }?.at == 1)
        c.move(.folder("E"), into: nil, at: 0)
        #expect(shape(c) == "E[] 1 F[2 3] 4 G[5]")
        c.move(.folder("E"), into: "F", at: 2)
        #expect(shape(c) == "1 F[2 3 E[]] 4 G[5]")
        #expect(c.folders.first { $0.name == "E" }?.parent == "F")
        // The config alone gives the same list back (as a new launch reads it).
        let again = try! JSONDecoder().decode(ClientConfig.self, from: JSONEncoder().encode(c))
        #expect(shape(again) == "1 F[2 3 E[]] 4 G[5]")
        // At the end `at` is unset.
        c.move(.folder("E"), toEndOf: nil)
        #expect(c.folders.first { $0.name == "E" }?.at == nil)
        #expect(shape(c) == "1 F[2 3] 4 G[5] E[]")
    }

    @Test func oddConfigsStillShowEveryRow() {
        var c = sample()
        c.policies[0].folder = "Gone"           // a folder that does not exist
        c.folders[0].parent = "G"; c.folders[1].parent = "F"  // a loop
        c.folders[2].parent = "Nowhere"
        let t = PolicyTree(c)
        #expect(Set(t.shown().map(\.row)).count == 8)
        #expect(t.parent(of: .policy(1)) == .some(nil))
        #expect(t.parent(of: .folder("E")) == .some(nil))
        // Grouping keeps the unknown folder name on the policy.
        c.groupFolders()
        #expect(c.policies.first { $0.id == 1 }?.folder == "Gone")
    }

    // "1 / 2 (Folder) / 3: 1 cannot be placed below 2"
    @Test func aPolicyGoesPastAFolder() {
        let c = sample()
        // Between 3 (last of F) and 4: the lower part is after the folder.
        #expect(drop(c, .policy(1), over: .policy(4), 0.25) == "F[2 3] 1 4 G[5] E[]")
        // A folder moves as one block.
        #expect(drop(c, .folder("F"), over: .policy(4), 0.75) == "1 4 F[2 3] G[5] E[]")
        #expect(drop(c, .folder("G"), over: .policy(1), 0.1) == "G[5] 1 F[2 3] 4 E[]")
    }

    // "for each folder's margin, there should be two state: put it in, or put it out"
    @Test func underAFoldersLastRowInOrOut() {
        let c = sample()
        let into = plan(c, .policy(1), over: .policy(3), 0.75)
        #expect(into.folder == "F" && into.depth == 1 && into.index == 2)
        let out = plan(c, .policy(1), over: .policy(4), 0.25)
        #expect(out.folder == nil && out.depth == 0)
        // Both lines sit where 3 and 4 meet; only the indent differs.
        #expect(into.lineY == out.lineY && into.lineY == y(c, .policy(4), 0))
        #expect(drop(c, .policy(1), over: .policy(3), 0.75) == "F[2 3 1] 4 G[5] E[]")
        // Into a folder that is not the last one, from below too.
        #expect(drop(c, .policy(4), over: .policy(3), 0.75) == "1 F[2 3 4] G[5] E[]")
        #expect(drop(c, .policy(5), over: .policy(3), 0.75) == "1 F[2 3 5] 4 G[] E[]")
    }

    // "I cannot move an item out of a folder if the folder sits in margin"
    @Test func outOfTheLastFolder() {
        var c = sample()
        c.folders.removeAll { $0.name == "E" }   // G(5) is now last
        // 5 dragged a little lower than itself: out of G, after it.
        let out = plan(c, .policy(5), over: .policy(5), 1.2)
        #expect(out.folder == nil && out.depth == 0 && out.moves)
        #expect(out.lineY == y(c, .policy(5), 1))  // under the row: it leaves the folder
        #expect(drop(c, .policy(5), over: .policy(5), 1.2) == "1 F[2 3] 4 G[] 5")
        // Far below the list is the top level too.
        #expect(drop(c, .policy(5), over: .policy(5), 30) == "1 F[2 3] 4 G[] 5")
        // Another row to the end: the upper part goes into G, the lower out.
        #expect(drop(c, .policy(1), over: .policy(5), 0.6) == "F[2 3] 4 G[5 1]")
        #expect(drop(c, .policy(1), over: .policy(5), 1.3) == "F[2 3] 4 G[5] 1")
    }

    // "if a folder is empty, it cannot be moved, and I cannot move new items into the folder"
    @Test func emptyFolders() {
        let c = sample()
        // Under E's header: the upper part is into E, lower is after it.
        let into = plan(c, .policy(1), over: .folder("E"), 0.6)
        #expect(into.folder == "E" && into.depth == 1 && into.index == 0)
        #expect(drop(c, .policy(1), over: .folder("E"), 0.6) == "F[2 3] 4 G[5] E[1]")
        #expect(drop(c, .policy(1), over: .folder("E"), 1.3) == "F[2 3] 4 G[5] E[] 1")
        // The empty folder itself moves, also into another folder.
        #expect(drop(c, .folder("E"), over: .policy(1), 0.2) == "E[] 1 F[2 3] 4 G[5]")
        #expect(drop(c, .folder("E"), over: .policy(2), 0.75) == "1 F[2 E[] 3] 4 G[5]")
        // A folder into an empty folder.
        #expect(drop(c, .folder("F"), over: .folder("E"), 0.6) == "1 4 G[5] E[F[2 3]]")
    }

    // The screenshot of 12:57: the policy right under an empty folder.
    @Test func rightUnderAnEmptyFolder() {
        var c = sample()
        c.move(.folder("E"), into: nil, at: 0)
        #expect(shape(c) == "E[] 1 F[2 3] 4 G[5]")
        // The pointer on the lower half of E's header: into E, and the
        // line is right under the header (above the dragged row).
        let into = plan(c, .policy(1), over: .folder("E"), 0.75)
        #expect(into.folder == "E" && into.depth == 1 && into.moves)
        #expect(into.lineY == y(c, .folder("E"), 1))
        // Over the row itself: nothing changes, the line stays there.
        for part in [0.0, 0.3, 0.6, 0.99] {
            let stay = plan(c, .policy(1), over: .policy(1), part)
            #expect(!stay.moves && stay.depth == 0 && stay.lineY == into.lineY)
        }
        #expect(drop(c, .policy(1), over: .folder("E"), 0.75) == "E[1] F[2 3] 4 G[5]")
    }

    @Test func closedFolders() {
        let c = sample()
        let closed: Set<String> = ["F"]
        // Under a closed folder's header: into it (as its last row), or after it.
        let p4 = plan(c, .policy(4), over: .folder("F"), 0.6, closed: closed)
        #expect(p4.folder == "F" && p4.depth == 1 && p4.index == 2)
        #expect(p4.lineY == y(c, .folder("F"), 1, closed: closed))
        #expect(drop(c, .policy(4), over: .folder("F"), 0.6, closed: closed) == "1 F[2 3 4] G[5] E[]")
        #expect(drop(c, .policy(5), over: .folder("F"), 0.6, closed: closed) == "1 F[2 3 5] 4 G[] E[]")
        // 4 already sits right after F: over itself nothing changes.
        #expect(!plan(c, .policy(4), over: .policy(4), 0.5, closed: closed).moves)
        // 1 into the closed folder below it: the upper half of the row under F.
        #expect(drop(c, .policy(1), over: .policy(4), 0.2, closed: closed) == "F[2 3] 1 4 G[5] E[]")
        #expect(drop(c, .policy(1), over: .folder("F"), 0.75, closed: closed) == "F[2 3 1] 4 G[5] E[]")
        // A closed folder moves with what is in it.
        #expect(drop(c, .folder("F"), over: .folder("E"), 1.4, closed: closed) == "1 4 G[5] E[] F[2 3]")
    }

    @Test func overItselfNothingChanges() {
        for c in [sample(), nested()] {
            for b in boxes(c) {
                for part in [0.0, 0.25, 0.5, 0.75, 0.99] {
                    let p = plan(c, b.row, over: b.row, part)
                    #expect(!p.moves, "\(b.row) at \(part)")
                    #expect(p.lineY == b.minY)
                }
            }
        }
    }

    @Test func firstAndLastPlace() {
        let c = sample()
        #expect(drop(c, .policy(4), over: .policy(1), 0.1) == "4 1 F[2 3] G[5] E[]")
        #expect(plan(c, .policy(4), over: .policy(1), -5).lineY == 0)
        #expect(drop(c, .policy(1), over: .folder("E"), 9) == "F[2 3] 4 G[5] E[] 1")
        // The first policy of a folder dragged above the header leaves it.
        #expect(drop(c, .policy(2), over: .folder("F"), 0.2) == "1 2 F[3] 4 G[5] E[]")
        // Right under an open folder's header there is one place: its first row.
        let first = plan(c, .policy(4), over: .folder("F"), 0.8)
        #expect(first.folder == "F" && first.index == 0 && first.depth == 1)
    }

    @Test func nestedFolders() {
        let c = nested()
        // Under 4 (three deep) and above 5 there are four depths; the
        // pointer's height picks, deepest first.
        var seen: [Int] = []
        for step in 0..<40 {
            let yy = y(c, .policy(4), 0.5) + Double(step)
            let p = PolicyTree(c).plan(dragging: .policy(1), boxes: boxes(c), y: yy)!
            if seen.last != p.depth { seen.append(p.depth) }
            #expect(p.lineY == y(c, .policy(5), 0))
        }
        #expect(seen == [3, 2, 1, 0])
        #expect(drop(c, .policy(1), over: .policy(4), 0.55) == "A[2 B[3 C[4 1]]] 5")
        #expect(drop(c, .policy(1), over: .policy(4), 0.8) == "A[2 B[3 C[4] 1]] 5")
        #expect(drop(c, .policy(1), over: .policy(5), 0.05) == "A[2 B[3 C[4]] 1] 5")
        #expect(drop(c, .policy(1), over: .policy(5), 0.4) == "A[2 B[3 C[4]]] 1 5")
        // 4 itself, dragged lower: out one folder for each step down.
        #expect(drop(c, .policy(4), over: .policy(5), 0.05) == "1 A[2 B[3 C[] 4]] 5")
        #expect(drop(c, .policy(4), over: .policy(5), 0.25) == "1 A[2 B[3 C[]] 4] 5")
        #expect(drop(c, .policy(4), over: .policy(5), 0.45) == "1 A[2 B[3 C[]]] 4 5")
        // A folder into a folder, and out again.
        #expect(drop(c, .folder("C"), over: .policy(2), 0.75) == "1 A[2 C[4] B[3]] 5")
        #expect(drop(c, .folder("B"), over: .policy(1), 0.2) == "B[3 C[4]] 1 A[2] 5")
    }

    @Test func aFolderNeverGoesIntoItself() {
        let c = nested()
        // Dragging A: every place is outside A.
        for step in stride(from: -10.0, through: 300.0, by: 1.0) {
            let p = PolicyTree(c).plan(dragging: .folder("A"), boxes: boxes(c), y: step)!
            #expect(p.folder == nil && p.depth == 0)
        }
        var t = PolicyTree(c)
        let intoChild = t.move(.folder("A"), into: "C", at: 0)
        let intoItself = t.move(.folder("A"), into: "A", at: 0)
        #expect(!intoChild && !intoItself)
        #expect(t == PolicyTree(c))
    }

    /// Every row dragged to every height, open and closed: the plan is
    /// always a valid place, the line never moves up while the pointer
    /// moves down, no row is lost, and the config gives the same list back.
    @Test func everyRowToEveryHeight() {
        var mixed = nested()
        mixed.folders.append(Folder(name: "E"))
        var inner = Folder(name: "I"); inner.parent = "E"; mixed.folders.append(inner)
        let cases: [(ClientConfig, Set<String>)] = [
            (sample(), []), (sample(), ["F"]), (sample(), ["F", "G", "E"]),
            (nested(), []), (nested(), ["B"]), (nested(), ["A"]), (mixed, []), (mixed, ["C", "E"]),
        ]
        for (c, closed) in cases {
            let tree = PolicyTree(c)
            let all = Set(tree.shown().map(\.row))
            let bs = boxes(c, closed: closed)
            for b in bs {
                var lastLine = -Double.infinity
                var y = -20.0
                while y < bs.last!.maxY + 80 {
                    defer { y += 1 }
                    guard let p = tree.plan(dragging: b.row, boxes: bs, y: y) else {
                        Issue.record("no plan for \(b.row) at \(y)"); continue
                    }
                    #expect(p.lineY >= lastLine, "the line went up: \(b.row) at \(y)")
                    lastLine = p.lineY
                    #expect(p.depth >= 0)
                    var after = tree
                    let moved = after.move(b.row, into: p.folder, at: p.index)
                    #expect(moved == p.moves)
                    #expect(Set(after.shown().map(\.row)) == all)
                    #expect(after.depth(of: b.row) == p.depth, "\(b.row) at \(y): depth \(p.depth)")
                    var saved = c
                    after.write(to: &saved)
                    #expect(PolicyTree(saved) == after, "\(b.row) at \(y) in \(shape(c))")
                    #expect(saved.policies.count == c.policies.count && saved.folders.count == c.folders.count)
                }
            }
        }
    }

    @Test func movingAPolicyKeepsFoldersTogether() {
        var c = sample()
        c.movePolicy(4, folder: "F")
        #expect(shape(c) == "1 F[2 3 4] G[5] E[]")
        c.movePolicy(1, folder: "G", before: 5)
        #expect(shape(c) == "F[2 3 4] G[1 5] E[]")
        c.move(.folder("G"), toEndOf: "E")
        #expect(shape(c) == "F[2 3 4] E[G[1 5]]")
        #expect(c.policies.map(\.id) == [2, 3, 4, 1, 5])
        #expect(c.folders.map(\.name) == ["F", "E", "G"])
    }
}

@Suite struct ActivityRows {
    private func record(_ second: Int, pid: Int = 7, dst: String = "1.2.3.4:443") throws -> FlowRecord {
        let json = """
            {"time":"2026-12-14T10:00:\(String(format: "%02d", second))Z","network":"tcp","app":{"pid":\(pid),"path":"/usr/bin/curl"},\
            "dst":"\(dst)","name":"example.org","verdict":{"action":"direct","matched":false},"via":"direct"}
            """
        return try GoTime.decoder().decode(FlowRecord.self, from: Data(json.utf8))
    }

    @Test func aRowKeepsItsNameWhenTheHelperDropsOlderRecords() throws {
        let all = try (0..<6).map { try record($0) }
        let before = ActivityRow.rows(for: Array(all[0..<5]))
        // One new record came in and the oldest left: every record moved one place.
        let after = ActivityRow.rows(for: Array(all[1..<6]))
        #expect(before.map(\.record) == all[0..<5].reversed())
        for row in before where row.record != all[0] {
            #expect(after.first { $0.id == row.id }?.record == row.record)
        }
        #expect(Set(after.map(\.id)).count == 5)
    }

    @Test func sameLookingRecordsGetDifferentNames() throws {
        let twin = try record(3)
        let rows = ActivityRow.rows(for: [twin, try record(4), twin, twin])
        #expect(Set(rows.map(\.id)).count == 4)
        // Newest first.
        #expect(rows.map(\.record) == [twin, twin, try record(4), twin])
    }

    @Test func differentProgramsAtTheSameMomentDiffer() throws {
        let rows = ActivityRow.rows(for: [try record(1, pid: 1), try record(1, pid: 2), try record(1, dst: "5.6.7.8:443")])
        #expect(Set(rows.map(\.id)).count == 3)
    }

    @Test func theSampleRecordsStayTheSameBetweenPolls() async throws {
        let demo = DemoHelper()
        let first = try await demo.records()
        try await Task.sleep(for: .milliseconds(1100))
        let second = try await demo.records()
        #expect(first == second)
        #expect(ActivityRow.rows(for: first).map(\.id) == ActivityRow.rows(for: second).map(\.id))
    }
}

@Suite struct RouterSearch {
    @Test func findsByNameGroupAndTag() {
        let r = RouterLink(key: "k", name: "Café", group: "Home", tags: ["Wi-Fi 7", "living room"])
        for q in ["", "  ", "caf", "cafe", "HOME", " wi-fi ", "living"] { #expect(r.matches(q), "\(q)") }
        #expect(!r.matches("office"))
        #expect(!RouterLink(key: "k").matches("k"))
    }
}
