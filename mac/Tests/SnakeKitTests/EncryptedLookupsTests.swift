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
        var draft: DNSChoice?
        func type(_ change: (inout DNSChoice) -> Void) {
            var c = DNSChoice.shown(draft: draft, leak)
            change(&c)
            draft = c
            c.put(into: &leak)
        }
        type { $0.server = "9.9.9.9" }
        type { $0.over = .tls }
        #expect(leak.dnsProtocol == "dot" && leak.dnsTLSName == nil)
        // A server whose certificate is not known: not encrypted yet, but
        // still chosen.
        type { $0.server = "192.0.2.53" }
        #expect(leak.dnsServer == "192.0.2.53" && leak.dnsProtocol == nil)
        #expect(DNSChoice.shown(draft: draft, leak).incomplete)
        type { $0.name = "dns.example" }
        type { $0.path = "/q" }
        #expect(leak.dnsProtocol == "dot" && leak.dnsTLSName == "dns.example" && leak.dnsDoHPath == nil)
        type { $0.over = .https }
        #expect(leak.dnsDoHPath == "/q")
        type { $0.server = "" }
        #expect(leak.isEmpty)
        // The settings changed otherwise: what was typed is gone.
        leak.dnsServer = "1.1.1.1"
        #expect(DNSChoice.shown(draft: draft, leak) == DNSChoice(leak))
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
