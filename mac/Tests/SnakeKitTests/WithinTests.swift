import Testing

@testable import SnakeKit

@MainActor @Suite struct Withins {
    /// Work that answers in time gives its own answer, without the wait.
    @Test func workInTimeGivesItsAnswer() async {
        let clock = ContinuousClock()
        let start = clock.now
        let answer = await within(seconds: 5, late: "late") { "done" }
        #expect(answer == "done")
        #expect(clock.now - start < .seconds(2))
    }

    /// Work that takes too long is not waited for; its answer, when it
    /// comes after all, is dropped (and answers nobody a second time).
    @Test func lateWorkIsNotWaitedFor() async {
        let ended = Ended()
        let answer = await within(seconds: 0.05, late: "late") {
            try? await Task.sleep(for: .milliseconds(300))
            ended.isSet = true
            return "done"
        }
        #expect(answer == "late")
        #expect(!ended.isSet)
        try? await Task.sleep(for: .milliseconds(600))
        #expect(ended.isSet)
    }
}

@MainActor private final class Ended {
    var isSet = false
}
