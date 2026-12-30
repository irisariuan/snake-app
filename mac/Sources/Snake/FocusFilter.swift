import AppIntents
import Foundation
import os
import SnakeKit

// Snake's Focus filter: a profile for as long as a Focus is on. People add
// it in System Settings > Focus > (a Focus) > Focus Filters.
//
// The system runs it with the chosen profile when the Focus starts, and
// with the parameters' default values (no profile) when it ends:
// https://developer.apple.com/documentation/appintents/defining-your-app-s-focus-filter
// A Focus that began or ended while Snake was closed is noticed when Snake
// opens (FocusWatch). After a log out or restart the Mac keeps its routing
// without the app: until Snake opens, the profile from before stays then.

/// The profile of a Focus filter. Unlike ProfileEntity it never needs the
/// helper or an existing profile to be read back: one that is gone must
/// not look like a Focus that ended.
struct FocusProfileEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Profile"
    static let defaultQuery = FocusProfileQuery()

    /// ClientConfig.reference(of:) or ClientConfig.automaticPick.
    let id: String

    var name: String { id == ClientConfig.automaticPick ? tr("Automatically") : ClientConfig.name(in: id) }
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct FocusProfileQuery: EntityQuery {
    @Dependency private var model: AppModel

    func entities(for identifiers: [String]) async throws -> [FocusProfileEntity] {
        identifiers.map { FocusProfileEntity(id: $0) }
    }

    func suggestedEntities() async throws -> [FocusProfileEntity] {
        let config = try await model.actionSettings()
        return ([ClientConfig.automaticPick] + config.profiles.map { config.reference(of: $0) }).map { FocusProfileEntity(id: $0) }
    }
}

struct SnakeFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Set Snake Profile"
    static let description = IntentDescription(
        "Runs this profile while the Focus is on. Afterwards Snake goes back to the profile from before, unless you picked another one meanwhile.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Profile")
    var profile: FocusProfileEntity?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(profile?.name ?? tr("No profile chosen"))")
    }

    @Dependency private var focus: FocusWatch

    @MainActor
    func perform() async throws -> some IntentResult {
        try await explained { try await focus.changed(to: profile?.id) }
        return .result()
    }
}

/// Keeps the Focus's profile, and asks the system for the Focus filter now
/// and then: for one that changed while Snake was closed, or that macOS
/// did not tell about (reported since macOS 26.5:
/// https://developer.apple.com/forums/thread/826766).
@MainActor
final class FocusWatch {
    private let profiles: FocusProfiles
    private var problem: String?

    private enum Look: Sendable {
        case filter(String?), unknown(String), late
    }

    private let log = Logger(subsystem: "com.ariuan.snake", category: "focus")

    init(model: AppModel) {
        let key = "focusProfile"
        profiles = FocusProfiles(model: model, stored: UserDefaults.standard.data(forKey: key)) {
            UserDefaults.standard.set($0, forKey: key)
        }
    }

    func changed(to profile: String?) async throws {
        // Asked soon after: only a Focus the system named then is known to
        // be over when it names none at the next launch.
        Task {
            try? await Task.sleep(for: .seconds(1))
            await look()
        }
        try await profiles.changed(to: profile)
    }

    func run() async {
        var retry = 2.0
        while !Task.isCancelled {
            if await look() {
                retry = 2
                try? await Task.sleep(for: .seconds(20), tolerance: .seconds(5))
            } else {
                // Soon again (the helper may be starting), then less often.
                try? await Task.sleep(for: .seconds(retry))
                retry = min(retry * 2, 20)
            }
        }
    }

    /// Whether the system answered and all is as the Focus wants it.
    @discardableResult
    private func look() async -> Bool {
        let look = await within(seconds: 5, late: Look.late) {
            do {
                return .filter(try await SnakeFocusFilter.current.profile?.id)
            } catch SetFocusFilterIntentError.notFound {
                return .filter(nil)
            } catch {
                return .unknown(error.localizedDescription)
            }
        }
        let before = problem
        problem = nil
        do {
            switch look {
            case .filter(let profile):
                try await profiles.looked(profile)
                return true
            case .unknown(let reason):
                note(reason, before)
            case .late:
                break
            }
            try await profiles.lookFailed()
        } catch {
            note(error.localizedDescription, before)
        }
        return false
    }

    private func note(_ reason: String, _ before: String?) {
        problem = reason
        if reason != before { log.error("the Focus filter: \(reason)") }
    }
}
