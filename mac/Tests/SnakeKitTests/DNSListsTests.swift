import Foundation
import Testing

@testable import SnakeKit

@Suite struct DNSListsTests {
    private var preset: DNSLists {
        var l = DNSLists()
        (l.dohDomains, l.dohAddresses, l.canaryDomains) = (["# Google", "dns.google"], ["8.8.8.8"], ["use-application-dns.net"])
        return l
    }

    /// None and empty are different things, and both survive a save.
    @Test func settings() throws {
        let json = #"{"version":1,"mode":"isolated","tunnels":[],"policies":[],"dns_lists":{"doh_addresses":[],"canary_domains":["a.test"]}}"#
        let c = try JSONDecoder().decode(ClientConfig.self, from: Data(json.utf8))
        #expect(c.dnsLists?.dohDomains == nil && c.dnsLists?.dohAddresses == [] && c.dnsLists?.canaryDomains == ["a.test"])
        let back = try JSONDecoder().decode(ClientConfig.self, from: JSONEncoder().encode(c))
        #expect(back.dnsLists == c.dnsLists)
        #expect(!String(decoding: try JSONEncoder().encode(c), as: UTF8.self).contains("doh_domains"))
    }

    @Test func draft() {
        var saved = DNSLists()
        saved.dohAddresses = []
        var d = DNSListsDraft(saved, preset: preset)
        #expect(d.texts[.names] == "# Google\ndns.google" && d.texts[.addresses] == "")
        #expect(d.isPreset(.names) && !d.isPreset(.addresses))
        #expect(d.count(.names) == 1 && d.changed == nil)

        d.texts[.names] = "dns.google\n\nmy.dns.test\n"
        d.usePreset(.addresses)
        let changed = d.changed
        #expect(changed?.dohDomains == ["dns.google", "my.dns.test"])
        #expect(changed?.dohAddresses == ["8.8.8.8"] && changed?.canaryDomains == nil)

        // The helper leaves out what is the built-in list. A list changed
        // elsewhere meanwhile stays.
        var c = ClientConfig()
        c.dnsLists = saved
        c.dnsLists?.canaryDomains = ["b.test"]
        var checked = DNSLists()
        checked.dohDomains = changed?.dohDomains
        DNSListsDraft.put(checked, of: changed!, in: &c)
        #expect(c.dnsLists?.dohDomains == ["dns.google", "my.dns.test"])
        #expect(c.dnsLists?.dohAddresses == nil && c.dnsLists?.canaryDomains == ["b.test"])

        var only = ClientConfig()
        only.dnsLists = saved
        var all = DNSLists()
        all.dohAddresses = ["8.8.8.8"]
        DNSListsDraft.put(DNSLists(), of: all, in: &only)
        #expect(only.dnsLists == nil)
    }
}
