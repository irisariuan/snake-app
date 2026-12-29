import Foundation
import Testing
@testable import SnakeKit

struct FlowStepsTests {
    private func record(_ more: String, verdict: String = #"{"action":"tunnel","policy":1,"policy_name":"Browsers","rule":"app","matched":true}"#) throws -> FlowRecord {
        let json = """
            {"time":"2026-12-29T08:00:00Z","network":"tcp","app":{"pid":1,"path":"/Applications/Safari.app/Contents/MacOS/Safari"},\
            "dst":"140.82.112.3:443","verdict":\(verdict),\(more)}
            """
        return try GoTime.decoder().decode(FlowRecord.self, from: Data(json.utf8))
    }

    @Test func fromTheAppToTheSite() throws {
        let steps = try record(#""via":"tokyo","name":"github.com","took_ms":182"#).steps(went: "Through Tokyo", symbol: "lock.shield")
        #expect(steps.map(\.title) == ["Safari", "Policy “Browsers”", "Through Tokyo", "github.com"])
        #expect(steps[1].detail == "Matches the app")
        #expect(steps[3].detail == "140.82.112.3:443\nAnswered in 182 ms")
        #expect(steps.allSatisfy { $0.state == .fine })
    }

    /// What did not get there never looks as if it had.
    @Test func notReached() throws {
        let failed = try record(#""via":"tokyo","name":"github.com","error":"no tunnel is usable""#).steps(went: "Failed", symbol: "x")
        #expect(failed[2].state == .failed)
        #expect(failed[3].state == .notReached)
        let blocked = try record(#""via":"block","took_ms":1"#).steps(went: "Blocked", symbol: "nosign")
        #expect(blocked[3].state == .notReached)
        #expect(blocked[3].title == "140.82.112.3:443")
        #expect(blocked[3].detail == nil)
        let abandoned = try record(#""via":"direct","abandoned":true"#).steps(went: "Not Used", symbol: "x")
        #expect(abandoned[3].state == .notReached)
        let silent = try record(#""via":"direct","no_answer":true"#).steps(went: "No Answer", symbol: "hourglass")
        #expect(silent[2].state == .slow)
        #expect(silent[3].state == .notReached)
    }

    /// Names come from outside, and are the panel's title.
    @Test func namesAreEscaped() throws {
        let r = try record(#""via":"direct","name":"moc.\u202Eelpmaxe","answers":["a\u202Eb"]"#)
        #expect(!r.shownSite.unicodeScalars.contains("\u{202E}"))
        #expect(!r.shownAnswers[0].unicodeScalars.contains("\u{202E}"))
    }

    @Test func aLookupAsksAServer() throws {
        let steps = try record(#""via":"direct","name":"github.com","lookup":true,"answers":["1.2.3.4","1.2.3.5"]"#, verdict: #"{"action":"direct","matched":false}"#)
            .steps(went: "Asked Directly", symbol: "x")
        #expect(steps[1].title == "No Policy")
        #expect(steps[1].detail == nil)
        #expect(steps[3].title == "DNS server 140.82.112.3:443")
        #expect(steps[3].detail == "1.2.3.4\n1.2.3.5")
    }
}
