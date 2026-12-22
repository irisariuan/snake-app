import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SnakeKit

@Suite struct AppUpdateTests {
    let id = String(repeating: "a1", count: 20)

    @Test func onlyAFullCommit() {
        #expect(AppUpdate.commit(id.uppercased()) == id)
        for bad in [nil, "", "main", "a1b2c3d", id + "0", String(id.dropLast()) + "/", String(repeating: "１", count: 40)] {
            #expect(AppUpdate.commit(bad) == nil)
        }
        #expect(AppUpdate.question(id).url?.absoluteString
            == "https://api.github.com/repos/irisariuan/snake-app/compare/\(id)...main?per_page=1&page=2")
    }

    @Test func readsTheAnswer() throws {
        func read(_ text: String, _ status: Int = 200) throws -> AppUpdate {
            try AppUpdate.read(Data(text.utf8), status: status, commit: id)
        }
        #expect(try read(#"{"status":"ahead","ahead_by":12,"behind_by":0,"commits":[]}"#).text == "A newer Snake is on GitHub, with 12 changes.")
        #expect(try read(#"{"status":"diverged","ahead_by":1,"behind_by":3}"#).text == "A newer Snake is on GitHub, with 1 change.")
        // Built from code that is not on main yet.
        #expect(try read(#"{"status":"behind","ahead_by":0,"behind_by":3}"#).text == "This app is up to date.")
        for (text, status) in [("{}", 200), ("<html>", 200), (#"{"message":"Not Found"}"#, 404), ("{}", 403), ("{}", 500)] {
            #expect(throws: AppUpdate.Problem.self) { try read(text, status) }
        }
    }

    @Test func onceADay() {
        let now = Date()
        #expect(AppUpdate.due(nil, now: now))
        #expect(!AppUpdate.due(now.addingTimeInterval(-3600), now: now))
        #expect(AppUpdate.due(now.addingTimeInterval(-AppUpdate.every), now: now))
        #expect(AppUpdate.due(now.addingTimeInterval(3600), now: now))
    }
}
