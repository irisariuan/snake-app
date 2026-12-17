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
/// - A refused change takes only its own guess off the screen, at
///   once: the guesses of the other changes still waiting stay.
/// - When that leaves the screen without the helper's word (an answer
///   was passed over and nothing waits any more, or a change was
///   refused), the state is read again at once.
/// - Of two readings under way at once, one asked for before the other
///   is not shown once the other was: the slower, older one would put
///   the state back as it was before the newer reading (a failed
///   reading counts as one that came back).
///
/// The app's model gives it the screen and the reading as closures, so
/// the order can be tested without either.
@MainActor
public final class StatusLine<Status: Equatable> {
    /// A moment in the order of what was shown.
    public struct Mark: Equatable, Sendable {
        fileprivate let shown: Int
        /// Which request this is, in the order asked.
        fileprivate let asked: Int
    }

    private let shown: () -> Status?
    private let show: (Status?) -> Void
    private let reread: () -> Void

    /// Changes and answers shown so far.
    private var count = 0
    /// Marks given out so far (the order requests were asked in).
    private var asks = 0
    /// The newest reading that came back (or failed), by `Mark.asked`.
    private var newestRead = 0
    /// Changes whose answer has not come.
    public private(set) var waiting = 0
    /// The state on screen before the guesses in `guesses`.
    private var base: Status?
    /// The guesses on screen since `base`, in the order made: of the
    /// changes still waiting, and of those the helper took while
    /// another waited (their answers were passed over).
    private var guesses: [(mark: Int, guess: (inout Status) -> Void)] = []
    /// The newest state passed over while a change waited: the answer
    /// to a request that showed no guess, or to another change.
    private var passedOver: Status?
    /// The answers passed over while changes waited did not all say
    /// the same, or one of them carried no state: which of them the
    /// helper made last is not known.
    private var unsure = false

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
    /// Take it right before the request is sent: each mark is later in
    /// the order of asking than the ones before it.
    public var mark: Mark {
        asks += 1
        return Mark(shown: count, asked: asks)
    }

    /// Nothing waits, nothing was shown since `mark`, and no reading
    /// asked for after it was shown.
    public func isFresh(_ mark: Mark) -> Bool { settled(since: mark) && isNewestReading(mark) }

    /// Nothing waits, and nothing was shown since `mark`.
    private func settled(since mark: Mark) -> Bool { waiting == 0 && count == mark.shown }

    /// A change: its expected result is put on screen now (when a state
    /// is on screen), and its answer is waited for. End it with `took`,
    /// `refused` or `dropped`.
    public func begin(_ guess: @escaping (inout Status) -> Void = { _ in }) -> Mark {
        count += 1
        waiting += 1
        // (Also when a state came on screen only after the first of
        // the waiting changes was made.)
        if guesses.isEmpty || base == nil { base = shown() }
        guesses.append((count, guess))
        if var s = shown() {
            guess(&s)
            show(s)
        }
        return Mark(shown: count, asked: 0)
    }

    /// The helper took the change and answered with its state. Shown
    /// when this is the newest change and no other waits; a reading
    /// asked for before that is then older than the screen.
    public func took(_ mark: Mark, _ status: Status) {
        waiting -= 1
        guard waiting == 0 else {
            // Passed over: another change waits. The helper may still
            // have made this answer after that one's.
            pass(status)
            return
        }
        let fresh = count == mark.shown
        // Other answers came while this change waited, and one of them
        // may be newer than this one: the helper says which.
        pass(status)
        let ask = !fresh || unsure
        settle()
        if fresh { show(status) }
        if ask { reread() }
    }

    /// The helper refused the change: its guess goes off the screen at
    /// once, the guesses of the other changes stay, and the helper is
    /// read once nothing waits.
    public func refused(_ mark: Mark) {
        waiting -= 1
        guesses.removeAll { $0.mark == mark.shown }
        if var s = base {
            for made in guesses { made.guess(&s) }
            show(s)
        }
        guard waiting == 0 else { return }
        settle()
        reread()
    }

    /// The helper took the change but its state did not come with the
    /// answer: the guess stays, and the helper is read once nothing
    /// waits.
    public func dropped(_ mark: Mark) {
        waiting -= 1
        guard waiting == 0 else {
            unsure = true
            return
        }
        settle()
        reread()
    }

    /// Nothing waits any more: the screen is the helper's again. What
    /// was asked for before this moment is older than the screen.
    private func settle() {
        count += 1
        guesses = []
        base = nil
        passedOver = nil
        unsure = false
    }

    /// An answer that is not shown now, or the last one.
    private func pass(_ status: Status) {
        if let passedOver, passedOver != status { unsure = true }
        passedOver = status
    }

    /// The model took the state off the screen itself (a restart): a
    /// refusal must not bring the old one back with the guesses.
    public func wiped() {
        base = nil
    }

    /// A reading asked for at `mark`. Answers whether it was shown;
    /// false: the next reading comes anyway.
    @discardableResult
    public func take(_ status: Status, askedAt mark: Mark) -> Bool {
        guard isNewestReading(mark) else { return false }
        // Also when not shown (a change waits): what it read is newer
        // than any reading asked for before it.
        newestRead = mark.asked
        guard settled(since: mark) else { return false }
        show(status)
        return true
    }

    /// A reading asked for at `mark` failed. Answers whether the model
    /// may show the failure (it takes the state off the screen); a
    /// reading asked for before this one is then not shown over it.
    public func failed(_ mark: Mark) -> Bool {
        guard isNewestReading(mark) else { return false }
        newestRead = mark.asked
        return settled(since: mark)
    }

    /// A reading asked for at `mark` came back but is not offered for
    /// the screen (the model holds readings back while a save waits):
    /// it still counts in the order of readings.
    public func passed(_ mark: Mark) {
        if isNewestReading(mark) { newestRead = mark.asked }
    }

    /// No reading asked for after `mark` came back (or failed): what
    /// came with this one (a cleared problem, the records) may be shown.
    public func isNewestReading(_ mark: Mark) -> Bool { mark.asked >= newestRead }

    /// The state that came with the answer to a request that showed no
    /// guess (a save, "check the network"), sent at `mark`. Shown under
    /// the same rule; a reading asked before it is then older than the
    /// screen and is not shown.
    public func answer(_ status: Status, sentAt mark: Mark) {
        // Not ordered against readings: once shown, it is newer than
        // every reading asked for before (count moves on).
        if settled(since: mark) {
            count += 1
            show(status)
        } else if waiting == 0 {
            reread()
        } else {
            pass(status)
        }
    }
}
