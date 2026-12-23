import AppIntents
import SnakeGlance

// The buttons of the Mac's widgets and controls: the same names as the
// iPhone's (ios/Shared/WidgetIntents.swift), which the shared views use.
// macOS runs them here in the extension, and they ask the app.

/// The app does not run, so nobody can do it.
struct WidgetActionMissing: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource = "Open Snake to do this."
}

extension WidgetProblem: @retroactive CustomLocalizedStringResourceConvertible {
    public var localizedStringResource: LocalizedStringResource { "\(reason)" }
}

struct ResumeFromCountdown: AppIntent {
    static let title: LocalizedStringResource = "Resume Snake"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        try await WidgetHost.ask(.resume)
        return .result()
    }
}

struct PauseFromWidget: AppIntent {
    static let title: LocalizedStringResource = "Pause Snake"
    static let isDiscoverable = false
    /// It can lower the protection: not on a locked Mac.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    func perform() async throws -> some IntentResult {
        try await WidgetHost.ask(.pause(minutes: 5))
        return .result()
    }
}

struct TurnOnFromWidget: AppIntent {
    static let title: LocalizedStringResource = "Turn On Snake"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        try await WidgetHost.ask(.turnOn)
        return .result()
    }
}

struct SwitchPolicyFromWidget: AppIntent {
    static let title: LocalizedStringResource = "Switch Policy"
    static let isDiscoverable = false
    /// It can lower the protection: not on a locked Mac.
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

    func perform() async throws -> some IntentResult {
        try await WidgetHost.ask(.policy(reference: policy, on: on))
        return .result()
    }
}

/// Off asks first, in the app. The control's value is read again when
/// this returns, so it never shows an unanswered "off".
struct SwitchSnakeFromControl: SetValueIntent {
    static let title: LocalizedStringResource = "Turn Snake On or Off"
    static let isDiscoverable = false
    /// It can lower the protection: not on a locked Mac.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "On")
    var value: Bool

    func perform() async throws -> some IntentResult {
        try await WidgetHost.ask(value ? .turnOn : .askOff)
        return .result()
    }
}

struct RunProfileFromControl: AppIntent {
    static let title: LocalizedStringResource = "Switch Snake Profile"
    static let isDiscoverable = false

    /// The profile's reference; empty: automatically.
    @Parameter(title: "Profile")
    var profile: String

    init() {}

    init(profile: String) { self.profile = profile }

    func perform() async throws -> some IntentResult {
        try await WidgetHost.ask(.profile(reference: profile.isEmpty ? nil : profile))
        return .result()
    }
}
