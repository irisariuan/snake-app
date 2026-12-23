import AppIntents
import ExtensionFoundation
import Foundation
import SnakeFocus
import SnakeKit

// Snake's Focus filter: a profile for as long as a Focus is on. People add
// it in Settings > Focus > (a Focus) > Focus Filters.
//
// The system runs it with the chosen profile when the Focus starts, and
// with the parameters' default values (no profile) when it ends. It is in
// an extension of its own, because the app may not be running then:
// https://developer.apple.com/documentation/appintents/defining-your-app-s-focus-filter
// The extension only leaves a note (FocusWish). The tunnel extension, which
// has the routing core, acts on it (FocusFollower): at once while the VPN
// is on, else when it starts.

@main
struct SnakeFocusExtension: AppIntentsExtension {}

/// The profile of a Focus filter. It needs no existing profile to be read
/// back: one that is gone must not look like a Focus that ended.
struct FocusProfileEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Profile"
    static let defaultQuery = FocusProfileQuery()

    /// ClientConfig.reference(of:) or ClientConfig.automaticPick.
    let id: String

    var name: String { id == ClientConfig.automaticPick ? tr("Automatically") : ClientConfig.name(in: id) }
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct FocusProfileQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [FocusProfileEntity] {
        identifiers.map { FocusProfileEntity(id: $0) }
    }

    func suggestedEntities() async throws -> [FocusProfileEntity] {
        let saved = (try? SavedProfiles.references(in: SnakeShared.coreDirectory())) ?? []
        return ([ClientConfig.automaticPick] + saved).map { FocusProfileEntity(id: $0) }
    }
}

struct SnakeFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Set Snake Profile"
    static let description = IntentDescription(
        "Runs this profile while the Focus is on. Afterwards Snake goes back to the profile from before, unless you picked another one meanwhile.")

    @Parameter(title: "Profile")
    var profile: FocusProfileEntity?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(profile?.name ?? tr("No profile chosen"))")
    }

    func perform() async throws -> some IntentResult {
        // Without it the note would go where nobody reads it.
        guard SnakeShared.hasGroupContainer else { throw CocoaError(.fileNoSuchFile) }
        try FocusWish(profile: profile?.id).leave(in: SnakeShared.coreDirectory())
        return .result()
    }
}
