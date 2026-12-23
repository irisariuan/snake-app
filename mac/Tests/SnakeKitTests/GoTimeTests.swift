import Foundation
import Testing
@testable import SnakeKit

/// The times in the helper's answers (Go's RFC 3339).
struct GoTimeTests {
    private func formatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }

    @Test func readsWhatGoWrites() {
        let at = Date(timeIntervalSince1970: 1_798_005_909)
        #expect(GoTime.parse("2026-12-23T06:05:09Z") == at)
        #expect(GoTime.parse("2026-12-23T14:05:09+08:00") == at)
        #expect(GoTime.parse("2026-12-23T02:35:09-03:30") == at)
        #expect(GoTime.parse("2026-12-23T14:05:09.5+08:00") == at.addingTimeInterval(0.5))
        #expect(GoTime.parse("2026-12-23T14:05:09.123456789+08:00") == at.addingTimeInterval(0.123456789))
        #expect(GoTime.parse("2024-02-29T23:59:59Z") != nil)
        // Go's zero time.
        #expect(GoTime.parse("0001-01-01T00:00:00Z") != nil)
    }

    @Test func refusesWhatIsNoTime() {
        for text in ["", "now", "2026-02-29T00:00:00Z", "2100-02-29T00:00:00Z", "2026-13-01T00:00:00Z", "2026-00-01T00:00:00Z",
                     "2026-04-31T00:00:00Z", "2026-01-01T00:00:00", "2026-01-01T0x:00:00Z"] {
            #expect(GoTime.parse(text) == nil, "\(text)")
        }
    }

    /// Every date and zone reads as the system's formatter reads it.
    @Test func agreesWithTheSystem() {
        let f = formatter()
        for day in stride(from: 0, to: 60_000, by: 13) {
            let text = f.string(from: Date(timeIntervalSince1970: Double(day) * 86_400 + Double(day % 86_400))).dropLast()
            for zone in ["Z", "+08:00", "-03:30"] {
                #expect(GoTime.parse(text + zone) == f.date(from: text + zone), "\(text)\(zone)")
            }
        }
    }
}
