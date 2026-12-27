import Foundation
import Testing
@testable import SnakeGlance

/// The way of Safari's messages.
struct BrowserLinkTests {
    private func object(_ data: Data?) throws -> [String: Any] {
        let data = try #require(data)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func thePageDoesNotSayWhichBrowserItIs() throws {
        let ask: [String: Any] = ["do": "site", "app": "/x", "APP": "/y"]
        let q = try object(BrowserLink.question(["id": 1, "ask": ask], app: "/Applications/Safari.app"))
        #expect(q["app"] as? String == "/Applications/Safari.app" && q["do"] as? String == "site" && q.count == 2)
        #expect(try object(BrowserLink.question(["ask": ask], app: nil)).count == 1)
        for bad: Any? in [nil, "x", ["id": 1], ["ask": "x"], ["ask": ["at": Date()]]] {
            #expect(BrowserLink.question(bad, app: nil) == nil)
        }
    }

    @Test func aReportIsTold() {
        #expect(BrowserLink.isReport(Data(#"{"do":"report","pages":[]}"#.utf8)))
        #expect(!BrowserLink.isReport(Data(#"{"do":"pause"}"#.utf8)) && !BrowserLink.isReport(Data()))
    }

    @Test func answersOfTheHelper() throws {
        let view = try object(BrowserLink.answer(status: 200, body: Data(#"{"offline":true}"#.utf8)))
        #expect((view["view"] as? [String: Any])?["offline"] as? Bool == true)
        for (status, code) in [(503, "off"), (404, "old"), (400, "refused"), (200, "refused")] {
            #expect(try object(BrowserLink.answer(status: status, body: Data("x".utf8)))["code"] as? String == code)
        }
        #expect(try object(BrowserLink.answer(status: 409, body: Data(#"{"error":"why"}"#.utf8)))["error"] as? String == "why")
    }

    #if os(macOS)
    @Test func throughTheSocket() async throws {
        let folder = URL(fileURLWithPath: "/tmp/sb-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let message: [String: Any] = ["id": 7, "ask": ["do": "site"]]
        let nobody = BrowserLink.reply(to: message, in: folder, app: nil, silent: .off)
        #expect(nobody["code"] as? String == "off" && nobody["id"] as? Int == 7)
        let listener = try #require(BrowserLink.listen(in: folder) { BrowserLink.answer(status: 200, body: $0) })
        #expect(BrowserLink.answers(in: folder))
        let reply = BrowserLink.reply(to: message, in: folder, app: "/S", silent: .off)
        #expect((reply["view"] as? [String: Any])?["app"] as? String == "/S")
        listener.stop()
        #expect(!BrowserLink.answers(in: folder))
    }
    #endif
}
