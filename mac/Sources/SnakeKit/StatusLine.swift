/// Which of the helper's answers may replace the state on screen.
///
/// An action shows its expected result at once (a guess of the
/// helper's state) and asks the helper. Every answer of the helper
/// carries its whole state, and the app also reads that state every
/// two seconds. Shown as they arrive, an answer or a reading that is
/// older than a guess takes the guess off the screen until the guess's
/// own answer comes: pause, then restart a tunnel, and the pause's
/// answer showed the tunnel as before. The rule here:
///
/// - While a change waits for its answer, nothing else replaces the
///   state: not a reading, not the answer to another change.
/// - A state that was asked for before the newest change was shown is
///   not shown.
/// - When that leaves the screen without the helper's word (an answer
///   was passed over and nothing waits any more), the state is read
///   again at once.
///
/// The app's model gives it the screen and the reading as closures, so
/// the order can be tested without either.
@MainActor
public final class StatusLine<Status> {
    /// A moment in the order of what was shown.
    public struct Mark: Equatable, Sendable {
        fileprivate let shown: Int
    }

    private let shown: () -> Status?
    private let show: (Status?) -> Void
    private let reread: () -> Void

    /// Changes and answers shown so far.
    private var count = 0
    /// Changes whose answer has not come.
    public private(set) var waiting = 0

    /// - Parameters:
    ///   - shown: the state on screen.
    ///   - show: puts one on screen.
    ///   - reread: reads the helper's state now (the regular reading,
    ///     which comes back through `take`); it must not wait for it.
    public init(shown: @escaping () -> Status?, show: @escaping (Status?) -> Void, reread: @escaping () -> Void) {
        self.shown = shown
        self.show = show
        self.reread = reread
    }

    /// Now: for a request that shows nothing itself (a reading, a save).
    public var mark: Mark { Mark(shown: count) }

    /// Nothing waits, and nothing was shown since `mark`.
    public func isFresh(_ mark: Mark) -> Bool { waiting == 0 && count == mark.shown }

    /// A change: its expected result is put on screen now (when a state
    /// is on screen), and its answer is waited for. End it with `took`,
    /// `refused` or `dropped`.
    public func begin(_ guess: (inout Status) -> Void = { _ in }) -> Mark {
        count += 1
        waiting += 1
        if var s = shown() {
            guess(&s)
            show(s)
        }
        return Mark(shown: count)
    }

    /// The helper took the change and answered with its state. Shown
    /// when this is the newest change and no other waits.
    public func took(_ mark: Mark, _ status: Status) {
        waiting -= 1
        if isFresh(mark) {
            show(status)
        } else if waiting == 0 {
            reread()
        }
    }

    /// The helper refused the change: `before`, the state before its
    /// guess, comes back when nothing was shown since, and the helper
    /// is read once nothing waits.
    public func refused(_ mark: Mark, before: Status?) {
        waiting -= 1
        if isFresh(mark) { show(before) }
        if waiting == 0 { reread() }
    }

    /// The change ended without the helper's state and with nothing to
    /// put back (it was undone with an earlier one): the helper is read
    /// once nothing waits.
    public func dropped(_ mark: Mark) {
        waiting -= 1
        if waiting == 0 { reread() }
    }

    /// A reading asked for at `mark`. Answers whether it was shown;
    /// false: the next reading comes anyway.
    @discardableResult
    public func take(_ status: Status, askedAt mark: Mark) -> Bool {
        guard isFresh(mark) else { return false }
        show(status)
        return true
    }

    /// The state that came with the answer to a request that showed no
    /// guess (a save, "check the network"), sent at `mark`. Shown under
    /// the same rule; a reading asked before it is then older than the
    /// screen and is not shown.
    public func answer(_ status: Status, sentAt mark: Mark) {
        if isFresh(mark) {
            count += 1
            show(status)
        } else if waiting == 0 {
            reread()
        }
    }
}
