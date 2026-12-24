import Testing

@testable import SnakeKit

@MainActor @Suite struct Withins {
    /// Work that answers in time gives its own answer, without the wait.
    @Test(.timeLimit(.minutes(1))) func workInTimeGivesItsAnswer() async {
        #expect(await within(seconds: 3600, late: "late") { "done" } == "done")
    }

    /// Work that takes too long is not waited for; its answer, when it
    /// comes after all, is dropped (and answers nobody a second time).
    @Test(.timeLimit(.minutes(1))) func lateWorkIsNotWaitedFor() async {
        let held = Gate(), ended = Gate()
        let answer = await within(seconds: 0.05, late: "late") {
            await held.wait()
            defer { ended.open() }
            return "done"
        }
        #expect(answer == "late")
        held.open()
        await ended.wait()
        // The dropped answer is given behind it, on the same thread.
        await Task { @MainActor in }.value
    }
}
