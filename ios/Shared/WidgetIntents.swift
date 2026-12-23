import AppIntents

/// What the buttons of the widget extension do. The app fills these in
/// at launch; in the extension's own process they stay empty.
@MainActor
enum WidgetActions {
    static var resume: (() async throws -> Void)?
}

/// The button was not run by the app.
struct WidgetActionMissing: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource = "Open Snake to do this."
}

/// Resume, on the pause countdown. The system runs a LiveActivityIntent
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
