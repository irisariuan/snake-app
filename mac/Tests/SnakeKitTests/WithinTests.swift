import Testing

@testable import SnakeKit

@MainActor @Suite struct Withins {
    /// Work that answers in time gives its own answer, without the wait.
    @Test func workInTimeGivesItsAnswer() async {
        let clock = ContinuousClock()
        let start = clock.now
        let answer = await within(seconds: 5, late: "late") { "done" }
        #expect(answer == "done")
        #expect(clock.now - start < .seconds(4))
    }

    /// Work that takes too long is not waited for; its answer, when it
    /// comes after all, is dropped (and answers nobody a second time).
    @Test func lateWorkIsNotWaitedFor() async {
        let ended = Ended()
        let answer = await within(seconds: 0.05, late: "late") {
            try? await Task.sleep(for: .seconds(1))
            ended.isSet = true
            return "done"
        }
        #expect(answer == "late")
        #expect(!ended.isSet)
        try? await Task.sleep(for: .seconds(2))
        #expect(ended.isSet)
    }
}

@MainActor private final class Ended {
    var isSet = false
}
