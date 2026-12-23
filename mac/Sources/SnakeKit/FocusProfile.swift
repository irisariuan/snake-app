import Foundation

/// The profile a Focus runs, and what is needed to go back afterwards.
/// Profiles are references (ClientConfig.reference(of:)) or
/// ClientConfig.automaticPick.
struct FocusProfile: Codable, Equatable {
    /// The choice from before the Focus.
    var before: String
    /// What the Focus asks for.
    var set: String
    /// The choice when `set` was last tried.
    var previous: String
    /// `set` was saved for certain. Until then an answer may have been
    /// lost, or the app quit first.
    var done = false
    /// The system named this Focus when it was asked, so that it names
    /// none later means the Focus is over.
    var seen: Bool
    /// The Focus is over, but going back has not worked yet.
    var ended = false
}

extension ClientConfig {
    /// Stands for "Automatically" where a reference to a profile is saved.
    public static let automaticPick = "0"

    /// The choice of profile now, to be saved.
    var pickReference: String {
        profiles.first { $0.id == profilePick }.map { reference(of: $0) } ?? Self.automaticPick
    }

    /// Whether a saved choice is the one in use, also after its profile
    /// was renamed.
    func hasPick(_ reference: String) -> Bool {
        guard let p = profiles.first(where: { $0.id == profilePick }) else { return reference == Self.automaticPick }
        guard reference != Self.automaticPick else { return false }
        if let uid = p.uid, uid == Self.uid(in: reference) { return true }
        return p.name == Self.name(in: reference) || String(p.id) == Self.number(in: reference)
    }

    /// The choice is still the Focus's, not one the person made since.
    func isLeft(to f: FocusProfile) -> Bool {
        hasPick(f.set) || !f.done && hasPick(f.previous)
    }
}

/// Runs the profile a Focus asks for and goes back when it ends. A profile
/// the person picks meanwhile stays, and from one Focus to the next the
/// choice from before the first is kept.
///
/// Every decision is made on the settings that are about to be changed,
/// after the saves in line, and one change at a time.
@MainActor
public final class FocusProfiles {
    private let model: any ActionModel
    private let store: (Data?) -> Void
    private(set) var memory: FocusProfile? {
        didSet { if memory != oldValue { store(memory.flatMap { try? JSONEncoder().encode($0) }) } }
    }
    private enum Step {
        /// `seen`: the system named it when it was asked.
        case run(String, seen: Bool), end
    }

    /// What is still to be done. It stays until it worked, and a newer
    /// step takes its place.
    private var next: Step?
    /// The Focus before the last change the system told about: it may name
    /// it a little too long. After an end until it names another, after a
    /// new Focus once.
    private var old: (profile: String, once: Bool)?
    private var last: Task<Void, Error>?

    /// `store` keeps what `stored` brings back at the next start.
    public init(model: any ActionModel, stored: Data?, store: @escaping (Data?) -> Void) {
        self.model = model
        self.store = store
        memory = stored.flatMap { try? JSONDecoder().decode(FocusProfile.self, from: $0) }
        if memory?.ended == true { next = .end }
    }

    /// The system says that a Focus started, with the profile it asks for,
    /// or that it ended (nil).
    public func changed(to wish: String?) async throws {
        try await inTurn { [self] in
            if let m = memory, m.set != wish {
                old = (profile: m.set, once: wish != nil)
            } else if old?.profile == wish {
                old = nil
            }
            if let wish { next = .run(wish, seen: false) } else { next = .end }
            try await step()
        }
    }

    /// The profile the Focus asks for when the system is asked. This finds
    /// a change it did not tell about.
    public func looked(_ now: String?) async throws {
        try await inTurn { [self] in
            if let now, now == old?.profile {
                if old?.once == true { old = nil }
            } else if let now {
                old = nil
                if memory?.set != now {
                    next = .run(now, seen: true)
                } else if memory?.ended == false {
                    memory?.seen = true
                    next = memory?.done == true ? nil : .run(now, seen: true)
                }
            } else {
                old = nil
                // A start the system told about is not taken back by that.
                if case .run(_, seen: false) = next {} else if memory?.seen == true || next != nil { next = .end }
            }
            try await step()
        }
    }

    /// Nothing is left to be tried again (a profile that is gone is not).
    public var isDone: Bool { next == nil }

    /// The system did not say which Focus is on: only what is still to be
    /// done is tried again.
    public func lookFailed() async throws {
        try await inTurn { [self] in try await step() }
    }

    private func step() async throws {
        switch next {
        case .run(let wish, let seen): try await start(wish, seen: seen)
        case .end: try await end()
        case nil: return
        }
        next = nil
    }

    private func start(_ wish: String, seen: Bool) async throws {
        let before = memory
        let again = before.map { $0.set == wish && !$0.done } ?? false
        var gone = false
        do {
            try await model.choose { [self] c in
                let left = before.map { c.isLeft(to: $0) } ?? false
                // Picked by hand after the first try.
                if again, !left { return .leave }
                var target: Profile?
                if wish != ClientConfig.automaticPick {
                    target = c.profile(reference: wish)
                    if target == nil {
                        gone = true
                        throw ActionError.noProfile(wish)
                    }
                }
                let now = c.pickReference
                // Before the save, so that a quit in between does not lose it.
                memory = FocusProfile(before: left ? before!.before : now, set: wish, previous: now, seen: seen)
                return .run(target)
            }
        } catch {
            if gone { next = nil }
            throw error
        }
        memory?.done = true
    }

    private func end() async throws {
        guard let m = memory else { return }
        memory?.ended = true
        try await model.choose { c in
            // By name: a new profile may have the number of a deleted one.
            c.isLeft(to: m) ? .run(m.before == ClientConfig.automaticPick ? nil : c.profile(reference: m.before)) : .leave
        }
        memory = nil
    }

    private func inTurn(_ change: @escaping @MainActor () async throws -> Void) async throws {
        let before = last
        let task = Task { @MainActor in
            _ = await before?.result
            try await change()
        }
        last = task
        try await task.value
    }
}
