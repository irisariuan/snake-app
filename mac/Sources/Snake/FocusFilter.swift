import AppIntents
import Foundation
import SnakeKit

// Snake's Focus filter: a profile for as long as a Focus is on. People add
// it in System Settings > Focus > (a Focus) > Focus Filters.
//
// The system runs it with the chosen profile when the Focus starts, and
// with the parameters' default values (no profile) when it ends:
// https://developer.apple.com/documentation/appintents/defining-your-app-s-focus-filter
// A Focus that began or ended while Snake was closed is looked up when
// Snake opens (FocusProfiles.watch); quitting stops routing, so nothing
// ran in the wrong profile until then.

struct SnakeFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Set Snake Profile"
    static let description = IntentDescription(
        "Runs this profile while the Focus is on. Afterwards Snake goes back to the profile from before, unless you picked another one meanwhile.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Profile")
    var profile: ProfileEntity?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(profile?.name ?? tr("No profile chosen"))")
    }

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        try await explained { try await FocusProfiles.shared.changed(to: profile?.id, on: model) }
        return .result()
    }
}

/// Carries out what the Focus asks for, one change at a time, and keeps
/// what is needed to undo it.
@MainActor
final class FocusProfiles {
    static let shared = FocusProfiles()

    private static let key = "focusProfile"
    private var last: Task<Void, Error>?

    private var memory: FocusProfile? {
        get { UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(FocusProfile.self, from: $0) } }
        set {
            let data = newValue.flatMap { try? JSONEncoder().encode($0) }
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    /// The Focus started (with a profile) or ended (nil).
    func changed(to wish: String?, on model: AppModel) async throws {
        try await inTurn { [self] in
            try await model.focusChanged(to: wish, memory: memory) { memory = $0 }
        }
    }

    /// Asks the system for the Focus filter now and then: one that changed
    /// while Snake was closed, or that macOS did not tell about (reported
    /// since macOS 26.5: https://developer.apple.com/forums/thread/826766).
    func watch(_ model: AppModel) async {
        while !Task.isCancelled {
            // A helper that does not answer yet: the next round tries again.
            try? await inTurn { [self] in
                let now: String?
                do {
                    now = try await SnakeFocusFilter.current.profile?.id
                } catch SetFocusFilterIntentError.notFound {
                    now = nil
                }
                try await model.focusLooked(now, memory: memory) { memory = $0 }
            }
            try? await Task.sleep(for: .seconds(20))
        }
    }

    private func inTurn(_ change: @escaping @MainActor () async throws -> Void) async throws {
        let before = last
        let task = Task {
            _ = await before?.result
            try await change()
        }
        last = task
        try await task.value
    }
}
