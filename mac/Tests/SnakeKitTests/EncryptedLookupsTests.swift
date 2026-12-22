import Foundation
import Testing
@testable import SnakeKit

@Suite struct EncryptedLookupsTests {
    @Test func survivesASave() throws {
        let sent = #"{"dns_server":"192.0.2.53","dns_protocol":"doh","dns_tls_name":"dns.example","dns_doh_path":"/q"}"#
        let l = try JSONDecoder().decode(Leak.self, from: Data(sent.utf8))
        let back = try JSONSerialization.jsonObject(with: JSONEncoder().encode(l)) as? [String: String]
        #expect(back == ["dns_server": "192.0.2.53", "dns_protocol": "doh", "dns_tls_name": "dns.example", "dns_doh_path": "/q"])
        var other = Leak()
        DNSChoice(l).put(into: &other)
        #expect(other == l)
    }

    /// A level's own server is not asked the way of another one.
    @Test func goesWithItsServer() {
        var base = Leak(), own = Leak()
        (base.dnsServer, base.dnsProtocol, base.dnsTLSName) = ("192.0.2.53", "dot", "dns.example")
        #expect(own.over(base) == base)
        own.dnsServer = "9.9.9.9"
        #expect(own.over(base) == own)
    }

    @Test func typedPartByPart() {
        var leak = Leak()
        var draft = DNSDraft()
        func type(_ change: (inout DNSChoice) -> Void) {
            var c = draft.shown(leak)
            change(&c)
            draft.type(c, into: &leak)
        }
        type { $0.server = "9.9.9.9" }
        type { $0.over = .tls }
        #expect(leak.dnsProtocol == "dot" && leak.dnsTLSName == nil)
        // A server whose certificate is not known: the old one stays, and
        // stays encrypted, until the name is typed.
        let whole = leak
        type { $0.server = "192.0.2.53" }
        #expect(leak == whole)
        #expect(draft.shown(leak).server == "192.0.2.53" && draft.shown(leak).missing != nil)
        type { $0.name = "dns.example" }
        type { $0.path = "/q" }
        #expect(leak.dnsServer == "192.0.2.53" && leak.dnsProtocol == "dot" && leak.dnsTLSName == "dns.example" && leak.dnsDoHPath == nil)
        type { $0.over = .https }
        #expect(leak.dnsDoHPath == "/q")
        // Without encryption it needs no name.
        type { $0.name = "" }
        type { $0.over = .plain }
        #expect(leak.dnsServer == "192.0.2.53" && leak.dnsProtocol == nil && draft.shown(leak).missing == nil)
        type { $0.server = "" }
        #expect(leak.isEmpty)
        // The settings changed otherwise: what was typed is gone, also
        // when it was half a setting.
        type { ($0.server, $0.over) = ("192.0.2.53", .tls) }
        leak.dnsServer = "1.1.1.1"
        #expect(draft.shown(leak) == DNSChoice(leak))
    }

    @Test func words() {
        var l = Leak()
        #expect(DNSChoice(l).text == "the tunnel's own")
        l.dnsServer = "announced"
        #expect(DNSChoice(l).text == "the tunnel's own")
        (l.dnsServer, l.dnsProtocol) = ("9.9.9.9", "doh")
        #expect(DNSChoice(l).text == "9.9.9.9 over HTTPS")
    }
}
