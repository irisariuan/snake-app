import Foundation
import Testing
@testable import SnakeKit

struct ReadingPaceTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func status(_ more: String = "", tunnel: String = #""running":true,"last_handshake":"2027-01-15T08:00:00Z""#) throws -> HelperStatus {
        let json = #"{"version":"1","mode":"isolated","interface":"utun7","tunnels":[{"id":"a","name":"A","type":"wireguard","rx":0,"tx":0,\#(tunnel)}],\#(more)"stats":{"Direct":0,"Tunnel":0,"Blocked":0,"Failed":0,"DNS":0}}"#
        return try GoTime.decoder().decode(HelperStatus.self, from: Data(json.utf8))
    }

    /// The pauses of a Mac nobody looks at, from `start` on.
    private func run(_ pace: inout ReadingPace, _ s: HelperStatus?, for seconds: Double, from: Date) -> [ReadingPace.Pause] {
        var now = from, all: [ReadingPace.Pause] = []
        while now < from + seconds {
            let p = pace.next(s, watched: false, waiting: false, now: now)
            all.append(p)
            now += Double(p.length.components.seconds)
        }
        return all
    }

    @Test func oftenOnlyWhileSomebodyLooks() throws {
        var pace = ReadingPace()
        let s = try status()
        #expect(pace.next(s, watched: false, waiting: false, now: start) == ReadingPace.seldom)
        #expect(pace.next(s, watched: true, waiting: false, now: start + 15) == ReadingPace.often)
        #expect(pace.next(s, watched: false, waiting: false, now: start + 17) == ReadingPace.seldom)
    }

    @Test func oftenForAWhileAfterAnAction() throws {
        var pace = ReadingPace()
        let s = try status()
        pace.act(start)
        #expect(pace.next(s, watched: false, waiting: false, now: start + 19) == ReadingPace.often)
        #expect(pace.next(s, watched: false, waiting: false, now: start + 20) == ReadingPace.seldom)
        // The while begins with the answer.
        #expect(pace.next(s, watched: false, waiting: true, now: start + 100) == ReadingPace.often)
        #expect(pace.next(s, watched: false, waiting: false, now: start + 119) == ReadingPace.often)
        #expect(pace.next(s, watched: false, waiting: false, now: start + 121) == ReadingPace.seldom)
    }

    @Test func whatNeverArrivesIsNotWaitedForLong() throws {
        for s in [nil, try status(tunnel: #""running":true"#), try status(tunnel: #""running":false,"error":"restarting""#),
                  try status(#""policies":[{"id":1,"state":"connecting","text":""}],"#)] {
            var pace = ReadingPace()
            let all = run(&pace, s, for: 300, from: start)
            #expect(all.prefix(30).allSatisfy { $0 == ReadingPace.often })
            #expect(all.dropFirst(30).allSatisfy { $0 == ReadingPace.seldom } && all.count > 30)
            // The next one counts anew.
            _ = pace.next(try status(), watched: false, waiting: false, now: start + 310)
            #expect(pace.next(s, watched: false, waiting: false, now: start + 325) == ReadingPace.often)
        }
    }

    @Test func startsAnewAfterSleep() throws {
        var pace = ReadingPace()
        let s = try status(tunnel: #""running":true"#)
        _ = run(&pace, s, for: 200, from: start)
        #expect(pace.next(s, watched: false, waiting: false, now: start + 5000) == ReadingPace.often)
    }

    @Test func nothingMovesWithoutNetworkOrWhileOff() throws {
        for more in [#""offline":true,"#, #""stopped":true,"#, #""paused":{},"#] {
            var pace = ReadingPace()
            #expect(pace.next(try status(more, tunnel: #""running":true"#), watched: false, waiting: false, now: start) == ReadingPace.seldom)
        }
    }

    @Test func seesTheEndOfAPause() throws {
        var s = try status()
        s.paused = PauseStatus(until: start + 100)
        var pace = ReadingPace()
        #expect(pace.next(s, watched: false, waiting: false, now: start) == ReadingPace.seldom)
        #expect(pace.next(s, watched: false, waiting: false, now: start + 90).length == .seconds(10.5))
        // It is over, and the helper takes a moment.
        #expect(pace.next(s, watched: false, waiting: false, now: start + 100.5) == ReadingPace.often)
    }

    /// The notifications count on readings that are close enough.
    @Test func problemsAreStillTold() throws {
        let longest = ReadingPace.seldom.length + ReadingPace.seldom.tolerance
        #expect(longest < .seconds(ProblemWatch.mostStep))
    }
}

@MainActor struct SeenWindowTests {
    @Test func waitsUntilItIsSeen() async {
        let window = SeenWindow()
        window.set(false)
        var rounds = 0
        let task = Task {
            await window.pause(.zero)
            rounds += 1
        }
        for _ in 0..<50 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(rounds == 0)
        window.set(true)
        await task.value
        #expect(rounds == 1)
        await window.pause(.zero)
    }

    @Test func endsWithItsPage() async {
        let window = SeenWindow()
        window.set(false)
        let task = Task { await window.pause(.zero) }
        try? await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await task.value
        #expect(!window.isSeen)
    }
}
