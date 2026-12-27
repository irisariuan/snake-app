import Foundation

extension DemoHelper {
    static let sampleServers = [
        BrowserServer(name: "news.example", ip: "203.0.113.20", count: 3, state: "direct", text: "Not tunnelled"),
        BrowserServer(name: "video.example.net", count: 2, error: "net::ERR_CONNECTION_RESET", state: "tunnel", text: "Connected to tunnel “Home WG”", policyID: 1, policy: "Work", rule: "example.net"),
        BrowserServer(name: "ads.example", count: 4, error: "net::ERR_CONNECTION_REFUSED", state: "block", text: "Blocked", policyID: 2, policy: "Ads", rule: "ads.example"),
        BrowserServer(name: "pictures.example.org", ip: "203.0.113.21", count: 18, state: "direct", text: "Not tunnelled"),
    ]

    func samplePages(_ method: String, _ path: String) throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        if method == "DELETE" { samplePagesCleared = true }
        let browser = AppInfo(path: "/Applications/Firefox.app/Contents/MacOS/firefox")
        var page = BrowserPage(id: 1, page: "news.example", app: browser, time: started, servers: Self.sampleServers.count, failed: 2)
        guard path.hasSuffix("/pages") else {
            page.asked = Self.sampleServers
            return try e.encode(page)
        }
        return try e.encode(BrowserPages(pages: samplePagesCleared ? [] : [page, BrowserPage(id: 2, page: "www.example.com", app: browser, time: started, servers: 1, failed: 0)]))
    }
}
