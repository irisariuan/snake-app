import Foundation
import Testing

@testable import SnakeKit

@Suite struct BrowserHosts {
    @Test func allowingAndForbidding() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let tool = URL(fileURLWithPath: "/Applications/Snake App.app/Contents/Resources/snake")
        for browser in HostBrowser.allCases {
            #expect(!browser.allowed(home: home))
            try browser.forbid(home: home)
            try browser.allow(tool, home: home)
            #expect(browser.allowed(home: home))
        }
        func read(_ b: HostBrowser) throws -> [String: Any] {
            try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: b.file(home: home))) as? [String: Any])
        }
        let chrome = try read(.chrome), firefox = try read(.firefox)
        #expect(chrome["path"] as? String == "/Applications/Snake App.app/Contents/Resources/snake" && chrome["type"] as? String == "stdio")
        #expect(chrome["allowed_origins"] as? [String] == ["chrome-extension://bmhhbcfmckkhlgfnnobenpkljklacjec/", "chrome-extension://bkbgmdopoafplhgkdnkjbgpejbajccko/"] && chrome["allowed_extensions"] == nil)
        #expect(firefox["allowed_extensions"] as? [String] == ["snake@ariuan.com"] && firefox["allowed_origins"] == nil)

        try HostBrowser.firefox.forbid(home: home)
        HostBrowser.renew(URL(fileURLWithPath: "/new/snake"), home: home)
        #expect(try read(.chrome)["path"] as? String == "/new/snake")
        #expect(!HostBrowser.firefox.allowed(home: home))
    }
}
