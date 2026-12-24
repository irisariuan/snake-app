import Foundation

/// For tests of what takes too long, without real time: all suites share the
/// main thread, so on a busy machine a short wait can last for seconds.
/// Whoever waits goes on once the test opens it.
@MainActor final class Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

/// A clock on which only waiting takes time, and no real time.
final class WaitingClock: Clock, @unchecked Sendable {
    typealias Instant = ContinuousClock.Instant

    private let lock = NSLock()
    private var time = ContinuousClock.now

    var now: Instant { lock.withLock { time } }
    let minimumResolution = Swift.Duration.zero

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        lock.withLock { time = max(time, deadline) }
    }
}
