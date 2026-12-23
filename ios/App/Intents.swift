import AppIntents
import Foundation
import SnakeMobile

// Actions for the Shortcuts app, Siri and Spotlight (App Intents).
//
// They run in the app's own process without bringing it to the front
// (supportedModes .background, iOS 26), using the same AppModel as the
// screens, which the app registers with AppDependencyManager at launch.
// SnakeShortcuts lists them as App Shortcuts, so they show in Shortcuts
// and Spotlight as soon as the app is installed, with no setup.
//
// Apple documentation:
// https://developer.apple.com/documentation/appintents/creating-your-first-app-intent
// https://developer.apple.com/documentation/appintents/app-shortcuts
// https://developer.apple.com/documentation/appintents/appintent/supportedmodes

/// A reason an action could not be done, shown by Shortcuts and Siri.
struct SnakeIntentError: Error, CustomLocalizedStringResourceConvertible {
    let reason: String
    var localizedStringResource: LocalizedStringResource { "\(reason)" }
}

@MainActor
private extension AppModel {
    /// The VPN's state as the system has it now (an action can run
    /// before any screen has loaded it).
    func prepare() async {
        guard !demo else { return }
        await vpn.load()
        // Found off: a countdown left over goes away.
        if !routing { await settleCountdown() }
    }

    /// Fails when nothing is known about the VPN, which is not "off".
    func requireKnown() throws {
        if !demo, !routing, let why = vpn.unread { throw SnakeIntentError(reason: why) }
    }

    func requireOn() throws {
        try requireKnown()
        guard routing else { throw SnakeIntentError(reason: tr("Snake is off. Turn it on first.")) }
    }
}

struct TurnOnSnake: AppIntent {
    static let title: LocalizedStringResource = "Turn On Snake"
    static let description = IntentDescription("Switches Snake's VPN on, so this device's traffic follows your policies.")
    static let supportedModes: IntentModes = .background

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await model.prepare()
        if model.routing { return .result(dialog: "Snake is already on.") }
        model.setRouting(true)
        // setRouting works in a task, and a change already under way
        // takes the flip along: wait until it is through.
        switch await model.routingSettled() {
        case .refused(_, let why)?: throw SnakeIntentError(reason: why)
        case nil: return .result(dialog: "Snake is still switching.")
        case .reached?: break
        }
        // Flipped again meanwhile, or the system did not keep it on.
        let said: IntentDialog = model.routing ? "Snake is on." : "Snake did not stay on."
        return .result(dialog: said)
    }
}

struct TurnOffSnake: AppIntent {
    static let title: LocalizedStringResource = "Turn Off Snake"
    static let description = IntentDescription("Switches Snake's VPN off. Nothing is routed or blocked until it is on again.")
    static let supportedModes: IntentModes = .background

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await model.prepare()
        // Not when that could not be read: switching off reads again.
        if !model.routing, model.vpn.unread == nil { return .result(dialog: "Snake is already off.") }
        model.setRouting(false)
        let end = await model.routingSettled()
        await model.settleCountdown()
        switch end {
        case .refused(_, let why)?: throw SnakeIntentError(reason: why)
        case nil: return .result(dialog: "Snake is still switching.")
        case .reached?: break
        }
        let said: IntentDialog = model.routing ? "Snake did not stay off." : "Snake is off."
        return .result(dialog: said)
    }
}

/// How long a pause lasts.
enum PauseLength: Int, AppEnum {
    case fiveMinutes = 5
    case thirtyMinutes = 30
    case oneHour = 60
    case untilResumed = 0

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Pause Length"
    static let caseDisplayRepresentations: [PauseLength: DisplayRepresentation] = [
        .fiveMinutes: "5 Minutes",
        .thirtyMinutes: "30 Minutes",
        .oneHour: "1 Hour",
        .untilResumed: "Until Resumed",
    ]
}

/// A LiveActivityIntent, so that the pause countdown (PauseCountdown.swift)
/// may start while the app is in the background.
/// https://developer.apple.com/documentation/appintents/liveactivityintent
struct PauseSnake: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause Snake"
    static let description = IntentDescription(
        "Everything goes out directly for a while, kill switches too. Tunnels stay connected, so resuming is instant.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "For", default: .thirtyMinutes)
    var length: PauseLength

    static var parameterSummary: some ParameterSummary {
        Summary("Pause Snake for \(\.$length)")
    }

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await model.prepare()
        try model.requireOn()
        model.newPause()
        let paused: PauseStatus?
        do {
            paused = try await model.answer { try await model.helper.pause(minutes: length.rawValue) }.paused
        } catch {
            throw SnakeIntentError(reason: error.localizedDescription.sentence)
        }
        await model.settleCountdown()
        let text = paused?.text ?? tr("Paused")
        return .result(dialog: "\(text).")
    }
}

struct ResumeSnake: LiveActivityIntent {
    static let title: LocalizedStringResource = "Resume Snake"
    static let description = IntentDescription("Ends a pause: your policies apply again.")
    static let supportedModes: IntentModes = .background

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await model.prepare()
        try model.requireOn()
        do {
            _ = try await model.answer { try await model.helper.resume() }
        } catch {
            throw SnakeIntentError(reason: error.localizedDescription.sentence)
        }
        await model.settleCountdown()
        return .result(dialog: "Snake follows your policies again.")
    }
}

/// A profile, or "Automatically" (id 0): the router's linked profile at
/// home, else the default one.
struct ProfileEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Profile"
    static let defaultQuery = ProfileQuery()
    static let automatic = ProfileEntity(id: 0, name: tr("Automatically"))

    let id: Int
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ProfileQuery: EntityQuery {
    @Dependency private var model: AppModel

    @MainActor
    private func all() async throws -> [ProfileEntity] {
        await model.prepare()
        let config = try await model.helper.config()
        return [ProfileEntity.automatic] + config.profiles.map { ProfileEntity(id: $0.id, name: $0.name) }
    }

    func entities(for identifiers: [Int]) async throws -> [ProfileEntity] {
        try await all().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [ProfileEntity] {
        try await all()
    }
}

struct SwitchProfile: AppIntent {
    static let title: LocalizedStringResource = "Switch Snake Profile"
    static let description = IntentDescription(
        "Runs one profile everywhere, or Automatically: the profile linked to the router you are at, else the default one.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Profile")
    var profile: ProfileEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Switch Snake to \(\.$profile)")
    }

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await model.prepare()
        do {
            // On top of the changes the app is still saving, not over them.
            let complaint = try await model.change { c in
                c.adoptProfileSwitches()
                if profile.id != 0, !c.profiles.contains(where: { $0.id == profile.id }) {
                    throw SnakeIntentError(reason: tr("The profile “\(profile.name)” no longer exists."))
                }
                c.profilePick = profile.id == 0 ? nil : profile.id
            }
            if let complaint { throw SnakeIntentError(reason: complaint.sentence) }
        } catch let e as SnakeIntentError {
            throw e
        } catch {
            throw SnakeIntentError(reason: error.localizedDescription.sentence)
        }
        let text = profile.id == 0
            ? tr("Snake picks the profile automatically.")
            : tr("Snake runs the profile “\(profile.name)”.")
        return .result(dialog: "\(text)")
    }
}

struct GetSnakeStatus: AppIntent {
    static let title: LocalizedStringResource = "Get Snake Status"
    static let description = IntentDescription("Says whether Snake is on, paused, and which profile runs. Returns the same as text.")
    static let supportedModes: IntentModes = .background

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        await model.prepare()
        try model.requireKnown()
        var parts: [String] = []
        if model.routing {
            let s = await model.readStatus()
            if let p = s?.paused { parts.append(tr("Snake is on, \(p.text.lowercased())")) } else { parts.append(tr("Snake is on")) }
            if let profile = s?.profile { parts.append(tr("profile “\(profile.name)” runs")) }
            let up = s?.tunnels.filter(\.running).count ?? 0
            parts.append(up == 1 ? tr("1 tunnel connected") : tr("\(up) tunnels connected"))
        } else {
            parts.append(tr("Snake is off"))
        }
        let text = parts.joined(separator: ", ") + "."
        return .result(value: text, dialog: "\(text)")
    }
}

/// The actions people get without making a shortcut themselves: in the
/// Shortcuts app, Spotlight and Siri.
struct SnakeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TurnOnSnake(), phrases: ["Turn on \(.applicationName)", "Start \(.applicationName)"],
                    shortTitle: "Turn On", systemImageName: "lock.shield")
        AppShortcut(intent: TurnOffSnake(), phrases: ["Turn off \(.applicationName)", "Stop \(.applicationName)"],
                    shortTitle: "Turn Off", systemImageName: "lock.open")
        AppShortcut(intent: PauseSnake(), phrases: ["Pause \(.applicationName)", "Pause \(.applicationName) for \(\.$length)"],
                    shortTitle: "Pause", systemImageName: "pause.circle")
        AppShortcut(intent: ResumeSnake(), phrases: ["Resume \(.applicationName)"],
                    shortTitle: "Resume", systemImageName: "play.circle")
        AppShortcut(intent: SwitchProfile(), phrases: ["Switch \(.applicationName) profile", "Switch \(.applicationName) to \(\.$profile)"],
                    shortTitle: "Switch Profile", systemImageName: "person.crop.rectangle.stack")
        AppShortcut(intent: GetSnakeStatus(), phrases: ["\(.applicationName) status", "Is \(.applicationName) on"],
                    shortTitle: "Status", systemImageName: "info.circle")
    }
}
