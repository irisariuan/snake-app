import AppIntents
import SnakeGlance
import SwiftUI
import WidgetKit

// The controls for Control Center, the Lock Screen and the Action button.
// They show the same copy of the state as the widgets.
// https://developer.apple.com/documentation/widgetkit/creating-controls-to-perform-actions-across-the-system

/// Snake on or off.
struct SwitchControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.ariuan.snake.switch", provider: Provider()) { state in
            ControlWidgetToggle("Snake", isOn: state.isOn, action: SwitchSnakeFromControl()) { isOn in
                // Until the state is read again, a press shows as its wish.
                if isOn, case .paused = state {
                    Label("Paused", systemImage: "pause.circle.fill")
                } else if isOn {
                    Label("On", systemImage: "checkmark.shield.fill")
                } else if state == .unknown {
                    Label("Unknown", systemImage: "questionmark.circle")
                } else {
                    Label("Off", systemImage: "shield.slash")
                }
            }
            .tint(state.isPaused ? .orange : .green)
        }
        .displayName("Snake")
        .description("Turns Snake on or off. Turning it off asks first, in the app.")
    }

    private struct Provider: ControlValueProvider {
        var previewValue: Glance.State { .on }
        func currentValue() async throws -> Glance.State { GlanceNow.read().state }
    }
}

private extension Glance.State {
    /// Paused counts as on: the switch then turns Snake off, and its
    /// words say that it is paused.
    var isOn: Bool {
        switch self {
        case .on, .paused: true
        case .off, .unknown: false
        }
    }

    /// The words are not always visible, the colour is.
    var isPaused: Bool {
        if case .paused = self { true } else { false }
    }
}

/// Runs one profile, chosen in the control's settings.
struct ProfileControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "com.ariuan.snake.profile", provider: Provider()) { shown in
            ControlWidgetButton(action: RunProfileFromControl(profile: shown.profile.id == ControlProfile.automatic ? "" : shown.profile.id)) {
                Label {
                    if shown.profile.id == ControlProfile.automatic { Text("Automatically") } else { Text(verbatim: shown.profile.name) }
                } icon: {
                    Image(systemName: shown.picked ? "checkmark.circle.fill" : "square.stack.3d.up")
                }
                .privacySensitive()
            }
        }
        .displayName("Snake Profile")
        .description("Switches Snake to a profile, or to choosing it automatically.")
        .promptsForUserConfiguration()
    }

    struct Shown {
        var profile: ControlProfile
        var picked: Bool
    }

    struct Provider: AppIntentControlValueProvider {
        func previewValue(configuration: ChooseControlProfile) -> Shown {
            Shown(profile: configuration.profile ?? .auto, picked: false)
        }

        func currentValue(configuration: ChooseControlProfile) async throws -> Shown {
            let want = configuration.profile ?? .auto
            guard let g = GlanceNow.read().glance else { return Shown(profile: want, picked: false) }
            if want.id == ControlProfile.automatic { return Shown(profile: want, picked: !g.picked) }
            guard let now = g.profile(reference: want.id) else { return Shown(profile: want, picked: false) }
            return Shown(profile: ControlProfile(id: want.id, name: now.name), picked: g.picked && g.profile == now)
        }
    }
}

struct ChooseControlProfile: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Profile"
    static let isDiscoverable = false

    @Parameter(title: "Profile")
    var profile: ControlProfile?
}

/// A profile as the control's settings list it.
struct ControlProfile: AppEntity {
    static let automatic = "0"
    static let auto = ControlProfile(id: automatic, name: "")
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Profile"
    static let defaultQuery = Query()

    /// The profile's reference (SnakeKit's ClientConfig.reference).
    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        if id == Self.automatic {
            let text: LocalizedStringResource = "Automatically"
            return DisplayRepresentation(title: text)
        }
        return DisplayRepresentation(title: "\(name)")
    }

    struct Query: EntityQuery {
        private var all: [ControlProfile] {
            [.auto] + (GlanceNow.read().glance?.profiles ?? []).map { ControlProfile(id: $0.reference, name: $0.name) }
        }

        func entities(for identifiers: [String]) async throws -> [ControlProfile] {
            // One that was deleted, or cannot be read now, stays what it
            // is: without it the button would stand for "Automatically".
            // A press then says that it is gone.
            let g = GlanceNow.read().glance
            return identifiers.map { id in
                if id == ControlProfile.automatic { return .auto }
                return ControlProfile(id: id, name: g?.profile(reference: id)?.name ?? Glance.Named.name(in: id))
            }
        }

        func suggestedEntities() async throws -> [ControlProfile] { all }
        func defaultResult() async -> ControlProfile? { .auto }
    }
}
