/// The answer of a piece of work, or `late` when it takes longer than
/// `seconds`. The work is not stopped then: it goes on, and its answer
/// is dropped.
///
/// For a step that must not hold up what comes after it, like the
/// saves before a restart: the restart is also the way out of a helper
/// that no longer answers.
@MainActor
public func within<T: Sendable>(seconds: Double, late: T,
                                _ work: @escaping @MainActor () async -> T) async -> T {
    let first = FirstAnswer<T>()
    return await withCheckedContinuation { waiting in
        first.waiting = waiting
        Task { @MainActor in first.give(await work()) }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            first.give(late)
        }
    }
}

/// Hands the first of two answers to the one who waits (main actor only).
@MainActor
private final class FirstAnswer<T: Sendable> {
    var waiting: CheckedContinuation<T, Never>?

    func give(_ answer: T) {
        waiting?.resume(returning: answer)
        waiting = nil
    }
}
