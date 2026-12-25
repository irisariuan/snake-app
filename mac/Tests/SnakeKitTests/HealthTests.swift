import Foundation
import Testing
@testable import SnakeKit

@Suite struct HealthTests {
    private func status(_ health: String, running: Bool = true) throws -> TunnelStatus {
        let json = #"{"id":"a","name":"A","type":"wireguard","running":\#(running),"rx":1,"tx":2\#(health.isEmpty ? "" : #","health":"# + health)}"#
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode(TunnelStatus.self, from: Data(json.utf8))
    }

    @Test func text() throws {
        #expect(try status("").healthText == nil)
        let good = #"{"checked":"2026-12-22T20:00:00Z","ok":true,"rtt_ms":23.4,"exit_ip":"203.0.113.9","country":"JP"}"#
        #expect(try status(good).healthText == "Answers in 23 ms · comes out in \(Country.name("JP")) (203.0.113.9)")
        #expect(try status(good, running: false).healthText == nil)
        #expect(try status(#"{"checked":"2026-12-22T20:00:00Z","ok":true,"rtt_ms":0.2,"country_error":"x"}"#).healthText == "Answers in 1 ms · country not known")
        #expect(try status(#"{"checked":"2026-12-22T20:00:00Z","ok":false,"down":true,"error":"no answer within 4s"}"#).healthText == "Nothing answers through it: no answer within 4s")
        #expect(try status(#"{"checked":"2026-12-22T20:00:00Z","ok":true,"error":"no answer within 4s","country":"JP"}"#).healthText == "No answer to the last check: no answer within 4s")
    }

    @Test func aNetworkOfItsOwnIsNoFault() throws {
        #expect(try status(#"{"checked":"2026-12-22T20:00:00Z","ok":false,"error":"the tunnel does not lead to the internet"}"#).healthText == "The tunnel does not lead to the internet")
    }

    @Test func countries() {
        let en = Locale(identifier: "en")
        #expect(Country.name("JP", in: en) == "Japan" && Country.name("JP", in: Locale(identifier: "ko")) == "일본")
        let all = Country.list(in: en)
        #expect(all.count > 200 && Country.all(keeping: "QQ").contains { $0.code == "QQ" })
        #expect(Country.all(keeping: "JP").count == Country.all().count)
        #expect(Set(all.map(\.code)).count == all.count && all.allSatisfy { $0.code.count == 2 })
        #expect(all.firstIndex { $0.code == "DE" }! < all.firstIndex { $0.code == "JP" }!)
    }

    @Test func policyKeepsItsCountry() throws {
        var p = Policy(id: 1, name: "p")
        let plain = String(decoding: try JSONEncoder().encode(p), as: UTF8.self)
        #expect(!plain.contains("country"))
        p.country = "JP"
        let back = try JSONDecoder().decode(Policy.self, from: JSONEncoder().encode(p))
        let json = String(decoding: try JSONEncoder().encode(p), as: UTF8.self)
        #expect(back == p && json.contains(#""expected_country":"JP""#))
    }

    @Test func policyKeepsItsChoice() throws {
        var p = Policy(id: 1, name: "p")
        #expect(p.ordered && p.useFirst == "")
        p.useFirst = "latency"
        let back = try JSONDecoder().decode(Policy.self, from: JSONEncoder().encode(p))
        #expect(back.selection == "latency" && !back.ordered && back == p)
        #expect(!p.pretends)
        p.pretends = true
        let silent = try JSONDecoder().decode(Policy.self, from: JSONEncoder().encode(p))
        #expect(silent.dropMode == "pretend" && silent == p)
        p.pretends = false
        #expect(p.dropMode == nil)
        p.selection = "priority"
        #expect(p.ordered)
        p.useFirst = ""
        #expect(p.selection == "priority") // nothing was changed
        p.useFirst = "speed"
        #expect(p.selection == "speed" && !p.ordered)
        p.useFirst = ""
        #expect(p == Policy(id: 1, name: "p"))
    }

    @Test func demoChecks() async throws {
        let demo = DemoHelper()
        #expect(try await demo.status().knows("country"))
        let id = try await demo.config().tunnels[0].id
        #expect(try await demo.status().tunnels[0].health == nil)
        let h = try await demo.checkTunnel(id: id)
        #expect(h.ok && h.country != nil)
        #expect(try await demo.status().tunnels[0].healthText == h.text)
    }
}
