import Foundation

/// What a Focus filter has to know to undo itself: the choice of profile
/// from before the Focus and the one the Focus made. Each is a reference
/// (ClientConfig.reference(of:)) or ClientConfig.automaticPick.
public struct FocusProfile: Codable, Equatable, Sendable {
    public var before: String
    public var set: String
    /// The system named this Focus when it was asked (focusLooked), so
    /// that it names none later means the Focus is over.
    public var seen: Bool

    public init(before: String, set: String, seen: Bool = false) {
        self.before = before
        self.set = set
        self.seen = seen
    }
}

extension ClientConfig {
    /// Stands for "Automatically" where a reference to a profile is saved.
    public static let automaticPick = "0"

    /// The choice of profile now, to be saved.
    var pickReference: String {
        profiles.first { $0.id == profilePick }.map { reference(of: $0) } ?? Self.automaticPick
    }

    /// The profile a saved choice means here. It was made on this device a
    /// while ago, so one that was only renamed since still counts.
    private func profile(picked reference: String) -> Profile? {
        guard reference != Self.automaticPick else { return nil }
        return profile(reference: reference) ?? profiles.first { "\($0.id)" == reference.prefix { $0 != "/" } }
    }

    /// Whether a saved choice is still the one in use.
    func hasPick(_ reference: String) -> Bool {
        reference == Self.automaticPick ? profilePick == nil : profilePick != nil && profilePick == profile(picked: reference)?.id
    }

    /// A saved choice as runProfile takes it (nil: automatically, also
    /// when the profile is gone).
    func resolvedPick(_ reference: String) -> String? {
        profile(picked: reference).map { self.reference(of: $0) }
    }
}

extension ActionModel {
    /// Runs the profile a Focus asks for; nil, when it ended or asks for
    /// none, goes back to the choice from before the Focus. A choice the
    /// person made meanwhile stays. From one Focus to the next the choice
    /// from before the first is kept.
    ///
    /// `memory` is what `remember` was given last. Calls must not overlap.
    public func focusChanged(to wish: String?, seen: Bool = false, memory: FocusProfile?, remember: (FocusProfile?) -> Void) async throws {
        if wish == nil, memory == nil { return }
        let c = try await actionSettings()
        let untouched = memory.map { c.hasPick($0.set) } ?? false
        if let wish {
            // First, so that a quit in between does not lose it.
            remember(FocusProfile(before: untouched ? memory!.before : c.pickReference, set: wish, seen: seen))
            do {
                try await runProfile(wish == ClientConfig.automaticPick ? nil : wish)
            } catch {
                remember(memory)
                throw error
            }
        } else if let memory {
            if untouched { try await runProfile(c.resolvedPick(memory.before)) }
            remember(nil)
        }
    }

    /// Compares with the profile the Focus asks for now, for a change the
    /// system did not tell about (the app was closed, or the system
    /// forgot). A profile picked by hand during the Focus stays.
    public func focusLooked(_ now: String?, memory: FocusProfile?, remember: (FocusProfile?) -> Void) async throws {
        if var memory, memory.set == now {
            guard !memory.seen else { return }
            memory.seen = true
            remember(memory)
        } else if now != nil || memory?.seen == true {
            try await focusChanged(to: now, seen: true, memory: memory, remember: remember)
        }
    }
}
