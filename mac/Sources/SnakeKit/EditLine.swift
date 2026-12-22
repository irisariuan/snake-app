import Foundation

/// Shows changes of something the helper has at once, and sends them one
/// after another. Each change is made on the helper's newest word, so a
/// refused one leaves the screen and the others stay. For the server's
/// setup there is ServerEdits, which also has to send it whole.
@MainActor
public final class EditLine<Value: Equatable & Sendable> {
    /// A change as the screen shows it, made again on every new word.
    public typealias Edit = (inout Value) -> Void
    /// The same change at the helper; answers what it has then.
    public typealias Send = @Sendable () async throws -> Value

    private let show: (Value?) -> Void
    private let read: Send
    /// Readings in a row that may fail before the screen forgets what
    /// was there (a computer on a network that loses a call at times).
    private let patience: Int
    private var misses = 0
    private var base: Value?
    private var pending: [(id: Int, edit: Edit, send: Send)] = []
    private var ids = 0
    /// Changes made and answered so far: a reading asked for before the
    /// newest of them is older than the screen.
    private var changes = 0
    private var asks = 0
    private var newestRead = 0
    /// The change made last; it ends when every one before it has ended.
    public private(set) var last: Task<Void, Never>?
    public var waiting: Int { pending.count }

    public init(show: @escaping (Value?) -> Void, read: @escaping Send, patience: Int = 0) {
        self.patience = patience
        self.show = show
        self.read = read
    }

    /// Makes a change. `refused` gets the reason when it was not made;
    /// `known` is false when the helper could not be asked whether it
    /// was. A change that the helper has after all (its answer was lost,
    /// or it saved it and had trouble then) is not refused.
    public func add(_ edit: @escaping Edit, send: @escaping Send, refused: @escaping (_ why: Error, _ known: Bool) -> Void) {
        ids += 1
        changes += 1
        let id = ids
        pending.append((id, edit, send))
        showNow()
        let previous = last
        last = Task {
            await previous?.value
            do {
                finish(id, try await send())
            } catch {
                let has = try? await read()
                finish(id, has)
                if let has, Self.holds(has, edit) { return }
                refused(error, has != nil)
            }
        }
    }

    /// Something was changed at the helper by a call of its own (a
    /// pairing), with this result.
    public func took(_ value: Value) {
        changes += 1
        base = value
        showNow()
    }

    /// The regular reading: not shown over a change made since it was
    /// asked for, nor over a newer reading. Throws only where it would
    /// have been shown, and nothing is known then.
    public func refresh() async throws {
        let mark = changes
        asks += 1
        let ask = asks
        let answer: Result<Value, Error>
        do { answer = .success(try await read()) } catch { answer = .failure(error) }
        guard pending.isEmpty, changes == mark, ask > newestRead else { return }
        newestRead = ask
        if case .failure = answer {
            misses += 1
            if misses <= patience, base != nil { return }
        } else {
            misses = 0
        }
        base = try? answer.get()
        showNow()
        if case .failure(let error) = answer { throw error }
    }

    /// Quitting: the main thread is held and no change takes its turn any
    /// more, so those not answered yet go out here. The one under way is
    /// sent again: made twice, a change is the same.
    public func sendHeld(until end: DispatchTime) -> QuitSave {
        let sends = pending.map(\.send), read = read
        guard !sends.isEmpty else { return .done }
        let done = DispatchSemaphore(value: 0)
        let box = Box()
        Task.detached {
            for send in sends {
                do { _ = try await send() } catch HelperError.refused(let why) {
                    if box.refusal == nil { box.refusal = why }
                } catch {
                    // Not running or not readable: nothing to send to.
                }
            }
            if box.refusal != nil { box.has = try? await read() }
            done.signal()
        }
        // Read only after the task's signal, which comes after its writes.
        guard done.wait(timeout: end) == .success else { return .unanswered }
        guard let why = box.refusal else { return .done }
        // Made already, then refused the second time (a removal).
        if let has = box.has, shown(on: has) == has { return .done }
        return .refused(why)
    }

    private final class Box: @unchecked Sendable {
        var refusal: String?
        var has: Value?
    }

    /// The value already is as the change wants it.
    private static func holds(_ has: Value, _ edit: Edit) -> Bool {
        var again = has
        edit(&again)
        return again == has
    }

    private func shown(on has: Value) -> Value {
        var v = has
        for p in pending { p.edit(&v) }
        return v
    }

    private func finish(_ id: Int, _ answer: Value?) {
        changes += 1
        pending.removeAll { $0.id == id }
        if let answer { base = answer }
        showNow()
    }

    private func showNow() {
        show(base.map { shown(on: $0) })
    }
}
