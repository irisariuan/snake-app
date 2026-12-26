import Foundation

/// The order of the changes an app shows at once and saves behind the
/// scenes (the rule for every client: an action shows its result
/// instantly, and a refusal puts it back with the reason).
///
/// Every change gets a ticket when it is put on screen. The saves go to
/// the helper one after another, in that order. The line answers the
/// two questions that keep the screen and the helper in step:
///
/// - `isNewest`: the helper's answer to a save may only replace what is
///   on screen when no change was shown after it. Otherwise the newer
///   change would flick back until its own save is through.
/// - `isUndone`: when the helper refuses a save, the screen goes back
///   to what the helper has, and the changes shown after the refused
///   one go with it, since they were made on top of it. Their saves are
///   not sent: each would carry the refused change to the helper again.
///
/// The line only counts; the app's model does the showing and sending.
public struct SaveLine: Sendable {
    /// One change on screen, waiting for the helper's word.
    public struct Ticket: Equatable, Sendable {
        let number: Int
        let round: Int
    }

    /// Changes shown so far.
    private var shown = 0
    /// Refusals so far.
    private var rounds = 0

    public init() {}

    /// A change was put on screen.
    public mutating func show() -> Ticket {
        shown += 1
        return Ticket(number: shown, round: rounds)
    }

    /// How many changes were shown so far.
    public var count: Int { shown }

    /// No change was shown after this one.
    public func isNewest(_ ticket: Ticket) -> Bool { ticket.number == shown }

    /// A save was refused since this change was shown, and the screen
    /// went back to what the helper has: this change is gone from the
    /// screen and must not be sent.
    public func isUndone(_ ticket: Ticket) -> Bool { ticket.round != rounds }

    /// The helper refused this change. Call it in the same step that
    /// puts the helper's configuration back on screen, so a change shown
    /// while that configuration was being read is undone too. Answers
    /// how many changes shown after this one are undone with it.
    public mutating func refuse(_ ticket: Ticket) -> Int {
        rounds += 1
        return shown - ticket.number
    }

    /// The helper made a change in its own way: what was shown after the first
    /// `count` was not made on that, and is undone. Call it in the same step
    /// that shows the helper's configuration. Answers how many those are.
    public mutating func undo(after count: Int) -> Int {
        rounds += 1
        return shown - count
    }

    /// What a complaint starts with when nothing told whether the save was made.
    public static let unsure = tr("This may not have been saved. ")

    /// The words for a refusal that took later changes with it ("" for none).
    public static func alsoUndone(_ later: Int) -> String {
        switch later {
        case ..<1: return ""
        case 1: return tr(" The change made after it was undone too.")
        default: return tr(" The \(later) changes made after it were undone too.")
        }
    }
}

/// Shows configurations at once and saves them one after another, by
/// the rules of `SaveLine`. The app's model gives it the screen and the
/// helper as closures, so the order can be tested without either.
@MainActor
public final class SaveQueue<Config, Answer> {
    /// How a save ended.
    public enum Outcome: Equatable {
        case saved
        /// The helper's reason, and how many later changes were undone with this one.
        case refused(String, later: Int)
        /// The same, but the helper cannot be asked what it has: it may
        /// have taken the change, and only the answer was lost.
        case unknown(String, later: Int)
        /// Not sent: a change before it was refused, and this one was made on top of it.
        case undone
    }

    /// What a change hears that was made before the screen showed a
    /// configuration read from the helper.
    public static var notReadYet: String { tr("Snake has not loaded its settings yet. Try again in a moment.") }

    /// What `save` answers for a change that was undone before its turn.
    public static var undoneWithEarlier: String { tr("A change made before it was refused, so this one was not saved.") }

    private let shown: () -> Config
    private let show: (Config) -> Void
    private let send: (Config) async throws -> Answer
    private let took: (Answer) -> Void
    private let saved: () async throws -> Config
    private let unsure: () -> Void
    private let explain: (Error) -> String
    private let holds: (_ has: Config, _ sent: Config) -> Bool

    private var line = SaveLine()
    /// The screen shows a configuration that was read from the helper.
    /// Until then it shows the app's empty one, and a change saved on
    /// top of that would replace everything the helper has (every
    /// tunnel and policy) with the empty one plus the change.
    private var read: Bool
    /// The save made last; it ends when every save before it has ended.
    public private(set) var last: Task<Void, Never>?
    /// How many changes were shown so far.
    public var changes: Int { line.count }
    /// How many later changes the last refusal took with it.
    public private(set) var undoneWithLast = 0
    /// Saves the helper has not answered yet.
    public private(set) var waiting = 0
    /// How many of them are calls (run), not saves.
    public private(set) var calls = 0

    /// - Parameters:
    ///   - shown: the configuration on screen.
    ///   - show: puts one on screen.
    ///   - send: saves one at the helper and returns its answer.
    ///   - took: the helper took a configuration and answered this.
    ///   - saved: reads the configuration the helper has.
    ///   - unsure: after a refusal the helper could not say what it has,
    ///     so the screen shows what it showed before the change and that
    ///     may not be what the helper has (a save can fail on the way
    ///     back, after the helper took it): read it again when you can.
    ///   - explain: the words for a refusal.
    ///   - holds: what the helper has is what was sent: the save went
    ///     through and only its answer was lost.
    ///   - read: the screen already shows a configuration read from
    ///     the helper (false for an app: `reread` and `change` read it).
    public init(shown: @escaping () -> Config, show: @escaping (Config) -> Void,
                send: @escaping (Config) async throws -> Answer, took: @escaping (Answer) -> Void,
                saved: @escaping () async throws -> Config, unsure: @escaping () -> Void,
                explain: @escaping (Error) -> String,
                holds: @escaping (_ has: Config, _ sent: Config) -> Bool = { _, _ in false }, read: Bool = false) {
        self.shown = shown
        self.show = show
        self.send = send
        self.took = took
        self.saved = saved
        self.unsure = unsure
        self.explain = explain
        self.holds = holds
        self.read = read
    }

    /// Puts a configuration on screen now and in line for the helper;
    /// `done` hears how its save ended.
    public func add(_ new: Config, done: @escaping (Outcome) -> Void = { _ in }) {
        guard read else {
            // Made on top of the app's empty configuration: not shown
            // and not sent. Told in its turn, like every other answer.
            let previous = last
            last = Task {
                await previous?.value
                done(.refused(Self.notReadYet, later: 0))
            }
            return
        }
        let before = shown()
        show(new)
        let ticket = line.show()
        waiting += 1
        let previous = last
        last = Task {
            await previous?.value
            defer { waiting -= 1 }
            // Undone by a refusal before its turn came: sending it
            // would bring the refused change back.
            if line.isUndone(ticket) {
                done(.undone)
                return
            }
            do {
                took(try await send(new))
                // A change made meanwhile stays on screen: its own save
                // follows. (Shown again when it is the newest, in case
                // the screen was read afresh from the helper meanwhile.)
                if line.isNewest(ticket) { show(new) }
                done(.saved)
            } catch {
                let why = explain(error)
                // What the helper really has, or what was shown before
                // this change when the helper cannot be asked.
                let has = try? await saved()
                if let has, holds(has, new) {
                    if line.isNewest(ticket) { show(has) }
                    done(.saved)
                    return
                }
                // One step, without a pause: changes shown while the
                // helper was asked are undone with this one.
                let later = line.refuse(ticket)
                undoneWithLast = later
                show(has ?? before)
                if has == nil { unsure() }
                done(has == nil ? .unknown(why, later: later) : .refused(why, later: later))
            }
        }
    }

    /// How a change ended that the helper makes itself (see `run`).
    public enum RunEnd: Equatable, Sendable {
        /// note: made, but the helper has a word about it.
        case made(note: String?)
        /// The reason, and how many later changes were undone with it.
        case refused(String, later: Int)
        /// The same, but the helper cannot be asked what it has: only the answer may be lost.
        case unknown(String, later: Int)
        /// Not sent: a change before it was refused, and this one was made on top of it.
        case undone
    }

    /// A change that the helper makes by itself (following a router), not
    /// by a save. It takes its turn between the saves: they are made on
    /// top of each other. `change` is what the screen shows of it at once
    /// (nil: nothing); `call` has the helper make it, and gets what the
    /// screen showed with it.
    ///
    /// The saves in line behind it were not made on what the helper itself
    /// put in (a profile): only when the helper has just what the screen
    /// showed do they go on. Otherwise they are undone: they would take away
    /// what it put in.
    public func run(_ change: ((inout Config) -> Void)?, _ call: @escaping (Config) async throws -> Void) async -> RunEnd {
        guard read else {
            await last?.value
            return .refused(Self.notReadYet, later: 0)
        }
        let before = shown()
        var new = before
        change?(&new)
        // One that shows nothing is not undone with a refused one.
        let ticket: SaveLine.Ticket?
        if change == nil { ticket = nil } else {
            show(new)
            ticket = line.show()
        }
        let shownNow = line.count, built = new
        waiting += 1
        calls += 1
        let previous = last
        let task = Task { () -> RunEnd in
            await previous?.value
            defer {
                waiting -= 1
                calls -= 1
            }
            if let ticket, line.isUndone(ticket) { return .undone }
            do {
                try await call(built)
                // The helper changed the configuration in its own way.
                let has = try? await saved()
                if let has {
                    let same = holds(has, built)
                    if line.count == shownNow {
                        show(has)
                    } else if !same {
                        let later = line.undo(after: shownNow)
                        show(has)
                        return .made(note: SaveLine.alsoUndone(later).trimmingCharacters(in: .whitespaces))
                    }
                }
                if has == nil {
                    unsure()
                    // What it put in is not known, so nothing goes over it.
                    if line.count != shownNow {
                        let later = line.undo(after: shownNow)
                        show(before)
                        return .made(note: SaveLine.alsoUndone(later).trimmingCharacters(in: .whitespaces))
                    }
                }
                return .made(note: nil)
            } catch {
                let why = explain(error)
                let has = try? await saved()
                guard let ticket else {
                    if let has, line.count == shownNow { show(has) }
                    return has == nil ? .unknown(why, later: 0) : .refused(why, later: 0)
                }
                if let has, holds(has, built) {
                    if line.isNewest(ticket) { show(has) }
                    return .made(note: why)
                }
                let later = line.refuse(ticket)
                show(has ?? before)
                if has == nil { unsure() }
                return has == nil ? .unknown(why, later: later) : .refused(why, later: later)
            }
        }
        last = Task { _ = await task.value }
        return await task.value
    }

    /// The app's regular reading of the helper's configuration onto
    /// the screen. Not while a save waits, and not when a change was
    /// shown while the helper was asked: the reading is then older than
    /// the screen, and showing it would take that change away (for
    /// good, when its save had ended before the reading arrived).
    /// Answers whether it was shown; false means read again later.
    public func reread() async throws -> Bool {
        guard waiting == 0 else { return false }
        let mark = line.count
        let has = try await saved()
        guard line.count == mark else { return false }
        show(has)
        read = true
        return true
    }

    /// A change made away from the screen (a Shortcut), which may run
    /// before the app has read anything: it is made on top of what the
    /// helper has, once nothing is on its way there any more. Built on
    /// a reading taken while saves still waited, it would undo them, on
    /// screen and at the helper.
    ///
    /// Returns as `save` does; throws when the helper cannot be read or
    /// `edit` throws (nothing is changed then).
    public func change(_ edit: (inout Config) throws -> Void) async throws -> String? {
        while true {
            while waiting > 0, let last { await last.value }
            let mark = line.count
            let has = try await saved()
            // A change was made while the helper was asked: after it, again.
            guard waiting == 0, line.count == mark else { continue }
            var new = has
            try edit(&new)
            // In one step with the save: the screen has the helper's
            // configuration, then the change on top of it.
            show(has)
            read = true
            return await save(new)
        }
    }

    /// What the helper has, once no change is on its way there.
    public func settled() async throws -> Config {
        while true {
            while waiting > 0, let last { await last.value }
            let mark = line.count
            let has = try await saved()
            if waiting == 0, line.count == mark { return has }
        }
    }

    /// Like `add`, for a sheet that stays open until its change is
    /// saved: waits for the helper's word and returns its complaint
    /// (the change is then undone), or nil when it was saved.
    public func save(_ new: Config) async -> String? {
        await withCheckedContinuation { answer in
            add(new) { outcome in
                switch outcome {
                case .saved: answer.resume(returning: nil)
                case .refused(let why, let later): answer.resume(returning: why + SaveLine.alsoUndone(later))
                case .unknown(let why, let later): answer.resume(returning: SaveLine.unsure + why + SaveLine.alsoUndone(later))
                case .undone: answer.resume(returning: Self.undoneWithEarlier)
                }
            }
        }
    }
}
