import Foundation
import Testing
@testable import SnakeKit

struct ProblemWatchTests {
    /// Feeds the watch one status every `every` seconds.
    private struct Clock {
        var watch = ProblemWatch()
        var now = Date(timeIntervalSince1970: 1_800_000_000)

        mutating func run(_ seconds: Double, every: Double = 30, _ status: HelperStatus?) -> [ProblemWatch.Step] {
            var steps: [ProblemWatch.Step] = []
            var left = seconds
            while left > 0 {
                now += every
                left -= every
                if let s = watch.look(at: status, now: now) { steps.append(s) }
            }
            return steps
        }
    }

    private func status(_ problems: [Int: String] = [:], state: String = "tunnel", more: String = "") throws -> HelperStatus {
        let ways = [1, 2].map { id in
            #"{"id":\#(id),"state":"\#(state)","text":""\#(problems[id].map { #","problem":"\#($0)""# } ?? "")}"#
        }.joined(separator: ",")
        let json = #"{"version":"1","mode":"isolated","interface":"utun7","tunnels":[],\#(more)"policies":[\#(ways)],"stats":{"Direct":0,"Tunnel":0,"Blocked":0,"Failed":0,"DNS":0}}"#
        return try GoTime.decoder().decode(HelperStatus.self, from: Data(json.utf8))
    }

    @Test func tellsOnceAndTakesItBack() throws {
        for every in [2.0, 15, 30] {
            var c = Clock()
            #expect(c.run(120, every: every, try status()) == [])
            let down = try status([1: "direct"])
            #expect(c.run(90, every: every, down) == [])
            #expect(c.run(7200, every: every, down) == [.tell([.direct])])
            #expect(c.run(30, every: every, try status()) == [])
            #expect(c.run(60, every: every, try status()) == [.withdraw])
        }
    }

    @Test func shortTroubleIsNotTold() throws {
        var c = Clock()
        for _ in 0..<20 {
            #expect(c.run(90, try status([1: "blocked"])) == [])
            #expect(c.run(30, try status()) == [])
        }
        // A backup carries the traffic: ten minutes.
        #expect(c.run(570, try status([1: "backup"])) == [])
        #expect(c.run(120, try status([1: "backup"])) == [.tell([.backup])])
    }

    @Test func aPausedExtensionIsToldAtOnce() throws {
        var c = Clock()
        let more = #""extensions":[{"name":"a","allowed":true,"paused":"2026-12-24T10:00:00Z"},{"name":"b","allowed":false}],"#
        #expect(c.run(30, try status(more: more)) == [.tell([.extension])])
        #expect(c.run(120, try status()) == [.withdraw])
        // It fails again a minute later: not told a second time.
        #expect(c.run(60, try status(more: more)).contains(.tell([.extension])) == false)
        // The words about the traffic stay, so there is no second sound.
        c = Clock()
        #expect(c.run(150, try status([1: "direct"])) == [.tell([.direct])])
        #expect(c.run(30, try status([1: "direct"], more: more)) == [.update([.direct, .extension])])
    }

    @Test func connectingAndOfflineAreNeitherGoodNorBad() throws {
        var c = Clock()
        let connecting = try status(state: "connecting")
        let offline = try status(state: "connecting", more: #""offline":true,"#)
        #expect(c.run(3600, connecting) == [])
        #expect(c.run(3600, offline) == [])
        #expect(c.run(240, try status([1: "direct"])) == [.tell([.direct])])
        #expect(c.run(3600, offline) == [])
        #expect(c.run(3600, connecting) == [])
        #expect(c.run(120, try status()) == [.withdraw])
    }

    @Test func sleepDoesNotCount() throws {
        var c = Clock()
        let down = try status([1: "direct"])
        // Awake for a moment every quarter of an hour.
        #expect(c.run(8 * 3600, every: 900, down) == [])
        #expect(c.run(240, down) == [.tell([.direct])])
    }

    @Test func pauseAndSwitchingOffEndIt() throws {
        for more in [#""paused":{},"#, #""stopped":true,"#] {
            var c = Clock()
            let down = try status([1: "direct"]), off = try status([1: "direct"], more: more)
            #expect(c.run(3600, off) == [])
            #expect(c.run(240, down) == [.tell([.direct])])
            #expect(c.run(60, off) == [.withdraw])
            // Not again within half an hour, but then.
            #expect(c.run(1200, down) == [])
            #expect(c.run(1200, down) == [.tell([.direct])])
        }
    }

    @Test func severalPoliciesAreOneNotification() throws {
        var c = Clock()
        #expect(c.run(600, try status([1: "direct", 2: "blocked"])) == [.tell([.direct, .blocked])])
        #expect(c.run(120, try status([1: "direct"])) == [.update([.direct])])
        // Another policy meets the same problem: the words stay the same.
        #expect(c.run(600, try status([1: "direct", 2: "direct"])) == [])
        #expect(c.run(120, try status()) == [.withdraw])
    }

    @Test func theSameKindAtAnotherPolicyIsQuietForHalfAnHour() throws {
        var c = Clock()
        #expect(c.run(240, try status([1: "direct"])) == [.tell([.direct])])
        #expect(c.run(120, try status()) == [.withdraw])
        #expect(c.run(240, try status([2: "direct"])) == [.update([.direct])])
        // Another kind is news.
        #expect(c.run(240, try status([1: "blocked", 2: "direct"])) == [.tell([.direct, .blocked])])
        #expect(c.run(120, try status()) == [.withdraw])
        #expect(c.run(1800, try status()) == [])
        #expect(c.run(240, try status([2: "direct"])) == [.tell([.direct])])
    }

    @Test func helperGone() throws {
        var c = Clock()
        #expect(c.run(60, every: 2, try status()) == [])
        // A restart or an update of the helper.
        #expect(c.run(30, every: 2, nil) == [])
        #expect(c.run(60, every: 2, try status()) == [])
        #expect(c.run(600, every: 2, nil) == [.tell([.stopped])])
        #expect(c.run(120, every: 2, try status()) == [.withdraw])
    }

    @Test func keepsWhatWasToldOverARestart() throws {
        var c = Clock()
        #expect(c.run(240, try status([1: "direct"])) == [.tell([.direct])])
        c.watch = try JSONDecoder().decode(ProblemWatch.self, from: JSONEncoder().encode(c.watch))
        #expect(c.run(7200, try status([1: "direct"])) == [])
        #expect(c.run(120, try status()) == [.withdraw])
    }

    @Test func unknownWordsAreNoProblem() throws {
        var c = Clock()
        #expect(c.run(3600, try status([1: "something new"])) == [])
    }
}
