import Foundation
import Testing
@testable import SnakeKit

struct BrowserPagesTests {
    @Test func aServerSaysHowItGoesAndWhyItFailed() throws {
        let page = try GoTime.decoder().decode(BrowserPage.self, from: Data("""
            {"id":3,"page":"news.example","app":{"path":"/Applications/Firefox.app/Contents/MacOS/firefox"},"time":"2026-12-27T09:00:00Z","servers":3,"failed":2,"asked":[
            {"name":"a.example","count":2,"error":"net::ERR_CONNECTION_RESET","state":"direct","text":"Not tunnelled"},
            {"name":"b.example","count":1,"error":"net::ERR_CONNECTION_REFUSED","state":"block","text":"Blocked","policy_id":2,"policy":"Ads"},
            {"name":"203.0.113.7","count":1,"error":"NS_ERROR_NET_RESET","why":"no tunnel is up","state":"direct","text":"Not tunnelled"}]}
            """.utf8))
        #expect(page.detail == "Firefox · 3 servers · 2 failed")
        let servers = try #require(page.asked)
        #expect(servers.map(\.problem) == ["The browser says: net::ERR_CONNECTION_RESET", "Snake blocked it.", "no tunnel is up"])
        #expect(servers[1].way == "Blocked · Ads")
        #expect(servers[0].record(of: page).rules.map(\.text) == ["a.example"])
        #expect(servers[2].record(of: page).rules.map(\.text) == ["cidr:203.0.113.7/32"])
        #expect(servers[1].record(of: page).canChangePolicies)
    }

    @Test func theDemoHasPages() async throws {
        let demo = DemoHelper()
        #expect(try await demo.browserPages().pages.count == 2)
        #expect(try await demo.browserPage(1).asked?.count == 4)
        #expect(try await demo.clearBrowserPages().pages.isEmpty)
    }

    @Test func aRequestOfTheBrowserHasNoSize() throws {
        let e = try GoTime.decoder().decode(Exchange.self, from: Data(#"{"id":4503599627370497,"time":"2026-12-27T09:00:00Z","app":{},"host":"cdn.example","method":"GET","path":"/a","status":200,"sent":0,"received":0,"ms":2,"done":true,"browser":{"page":"news.example","kind":"script"}}"#.utf8))
        #expect(e.detail == "for news.example")
        #expect(e.missing.count == 1)
    }
}
