import Foundation
import Testing

@testable import SnakeKit

@Suite struct RulesFromActivity {
    private func rules(_ app: String, dst: String, name: String? = nil, lookup: Bool = false) throws -> [String] {
        let n = name.map { "\"name\":\"\($0)\"," } ?? ""
        let json = "{\"time\":\"2026-12-22T13:00:00Z\",\"network\":\"tcp\",\"app\":\(app),\"dst\":\"\(dst)\",\(n)\"verdict\":{\"action\":\"direct\",\"matched\":false},\"via\":\"direct\",\"lookup\":\(lookup)}"
        return try GoTime.decoder().decode(FlowRecord.self, from: Data(json.utf8)).rules.map(\.text)
    }

    @Test func appSiteAndAddress() throws {
        #expect(try rules(#"{"path":"/Applications/News.app/Contents/MacOS/News"}"#, dst: "203.0.113.9:443", name: "example.org")
            == ["app:/Applications/News.app", "example.org", "cidr:203.0.113.9/32"])
        #expect(try rules(#"{"path":"/usr/bin/curl"}"#, dst: "[2001:db8::1]:443") == ["app:/usr/bin/curl", "cidr:2001:db8::1/128"])
        // A computer with Windows.
        #expect(try rules(#"{"path":"C:\\Tools\\a.exe"}"#, dst: "203.0.113.9:443").first == #"app:C:\Tools\a.exe"#)
    }

    @Test func aServiceCountsForItsApp() throws {
        let app = #"{"path":"/System/x/com.apple.WebKit.Networking.xpc/Contents/MacOS/com.apple.WebKit.Networking","owners":["/Applications/Safari.app/Contents/MacOS/Safari"]}"#
        #expect(try rules(app, dst: "203.0.113.9:443").first == "app:/Applications/Safari.app")
    }

    @Test func aNameWithoutADotIsNoSite() throws {
        #expect(try rules("{}", dst: "192.168.1.9:631", name: "printer") == ["cidr:192.168.1.9/32"])
    }

    @Test func aLookupHasNoAddressOfItsOwn() throws {
        // iOS names no app.
        #expect(try rules("{}", dst: "198.18.0.2:53", name: "example.org", lookup: true) == ["example.org"])
    }
}
