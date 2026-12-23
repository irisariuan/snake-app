import AppIntents

/// What the buttons of the widget extension do. The app fills these in
/// at launch; in the extension's own process they stay empty.
@MainActor
enum WidgetActions {
    static var resume: (() async throws -> Void)?
    /// For so many minutes.
    static var pause: ((Int) async throws -> Void)?
    static var turnOn: (() async throws -> Void)?
    /// A policy's reference, and on or off.
    static var policy: ((String, Bool) async throws -> Void)?
}

/// The button was not run by the app.
struct WidgetActionMissing: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource = "Open Snake to do this."
}

/// Resume, on the pause countdown and in the widgets. The system runs a LiveActivityIntent
/// in the app's process, which it starts in the background if needed,
/// so the button reaches the routing core the way the app does.
/// https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities
///
/// Not offered in Shortcuts: "Resume Snake" (App/Intents.swift) is.
struct ResumeFromCountdown: LiveActivityIntent {
    static let title: LocalizedStringResource = "Resume Snake"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let resume = WidgetActions.resume else { throw WidgetActionMissing() }
        try await resume()
        return .result()
    }
}

// The widgets' other buttons. They are LiveActivityIntents for the same
// reason: they run in the app's process (and Pause starts the
// countdown). There is none to turn Snake off, because a widget cannot
// ask first; a press by mistake would take the protection away.

struct PauseFromWidget: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause Snake"
    static let isDiscoverable = false
    /// It can lower the protection: only on an unlocked device.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let minutes = 5

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let pause = WidgetActions.pause else { throw WidgetActionMissing() }
        try await pause(Self.minutes)
        return .result()
    }
}

struct TurnOnFromWidget: LiveActivityIntent {
    static let title: LocalizedStringResource = "Turn On Snake"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let turnOn = WidgetActions.turnOn else { throw WidgetActionMissing() }
        try await turnOn()
        return .result()
    }
}

struct SwitchPolicyFromWidget: LiveActivityIntent {
    static let title: LocalizedStringResource = "Switch Policy"
    static let isDiscoverable = false
    /// It can lower the protection: only on an unlocked device.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Policy")
    var policy: String
    @Parameter(title: "On")
    var on: Bool

    init() {}

    init(policy: String, on: Bool) {
        self.policy = policy
        self.on = on
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let change = WidgetActions.policy else { throw WidgetActionMissing() }
        try await change(policy, on)
        return .result()
    }
}
