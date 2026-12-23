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
struct SnakeIntentError: LocalizedError, CustomLocalizedStringResourceConvertible {
    let reason: String
    var errorDescription: String? { reason }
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

extension AppModel: ActionModel {
    func actionState() async throws -> ActionState {
        await prepare()
        // While the VPN starts or stops, calls still reach the core in
        // the app, whose changes the one in the extension would miss.
        var looks = 0
        while !demo, [.connecting, .disconnecting].contains(vpn.status) {
            guard looks < 20 else { throw ActionError(tr("Snake is still switching.")) }
            looks += 1
            try await Task.sleep(for: .milliseconds(500))
            _ = vpn.look()
        }
        do {
            return ActionState(routing: routing, status: try await statusNow())
        } catch {
            throw ActionError(reason(error))
        }
    }

    func actionSettings() async throws -> ClientConfig {
        await prepare()
        var c = try await helper.config()
        c.moveOldRouter()
        c.movePoliciesToRouters()
        c.adoptProfileSwitches()
        return c
    }

    func actionRestart(tunnel id: String) async throws -> HelperStatus {
        try await answer { try await helper.restartTunnel(id: id) }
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
    /// Asks for an unlock: the default (alwaysAllowed) also runs on a locked
    /// device, so whoever holds it could end the protection through Siri.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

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
    /// As in TurnOffSnake: a pause ends the protection too.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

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

/// A profile, or "Automatically" (id "0"): the router's linked profile
/// at home, else the default one. Other ids are references
/// (ClientConfig.reference(of:)); an older shortcut's is the number.
struct ProfileEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Profile"
    static let defaultQuery = ProfileQuery()
    static let automatic = ProfileEntity(id: "0", name: tr("Automatically"))

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ProfileQuery: EntityQuery {
    @Dependency private var model: AppModel

    func entities(for identifiers: [String]) async throws -> [ProfileEntity] {
        let config = try await model.actionSettings()
        return identifiers.compactMap { id in
            if id == ProfileEntity.automatic.id { return .automatic }
            return config.profile(reference: id).map { ProfileEntity(id: id, name: $0.name) }
        }
    }

    func suggestedEntities() async throws -> [ProfileEntity] {
        let config = try await model.actionSettings()
        return [.automatic] + config.profiles.map { ProfileEntity(id: config.reference(of: $0), name: $0.name) }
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
        let reference = profile.id == ProfileEntity.automatic.id ? nil : profile.id
        let name = try await explained { try await model.runProfile(reference) }
        let text = name.map { tr("Snake runs the profile “\($0)”.") } ?? tr("Snake picks the profile automatically.")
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

// MARK: - Policies and tunnels

/// Runs an action of the model; its reason is what Shortcuts shows.
@MainActor
private func explained<T>(_ action: () async throws -> T) async throws -> T {
    do {
        return try await action()
    } catch {
        throw SnakeIntentError(reason: error.localizedDescription.sentence)
    }
}

/// A policy. The id is its reference (ClientConfig.reference(of:)), not
/// its number, which a new policy takes over after a delete.
struct PolicyEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Policy"
    static let defaultQuery = PolicyQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct PolicyQuery: EntityQuery {
    @Dependency private var model: AppModel

    func entities(for identifiers: [String]) async throws -> [PolicyEntity] {
        let config = try await model.actionSettings()
        return identifiers.compactMap { id in config.policy(reference: id).map { PolicyEntity(id: id, name: $0.name) } }
    }

    func suggestedEntities() async throws -> [PolicyEntity] {
        let config = try await model.actionSettings()
        return config.policies.map { PolicyEntity(id: config.reference(of: $0), name: $0.name) }
    }
}

struct TunnelEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Tunnel"
    static let defaultQuery = TunnelQuery()

    let id: String
    /// "Name (Type)": two tunnels of different types may share a name.
    let label: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(label)") }
}

struct TunnelQuery: EntityQuery {
    @Dependency private var model: AppModel

    func entities(for identifiers: [String]) async throws -> [TunnelEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [TunnelEntity] {
        try await model.actionSettings().tunnels.map { TunnelEntity(id: $0.id, label: $0.label) }
    }
}

enum PolicySwitchState: String, AppEnum {
    case on, off, opposite

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "On or Off"
    static let caseDisplayRepresentations: [PolicySwitchState: DisplayRepresentation] = [
        .on: "On",
        .off: "Off",
        .opposite: "the Opposite",
    ]

    var change: PolicyChange {
        switch self {
        case .on: .on
        case .off: .off
        case .opposite: .opposite
        }
    }
}

struct SwitchPolicy: AppIntent {
    static let title: LocalizedStringResource = "Turn Snake Policy On or Off"
    static let description = IntentDescription(
        "Switches a policy in the profile that runs now. While a policy is off, its traffic may go out directly, without a tunnel. Returns whether it is on.")
    static let supportedModes: IntentModes = .background
    /// Off can send traffic out directly: not for someone who only holds the
    /// locked device (the default, alwaysAllowed, also runs while locked).
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Policy")
    var policy: PolicyEntity

    @Parameter(title: "Turn", default: .on)
    var state: PolicySwitchState

    static var parameterSummary: some ParameterSummary {
        Summary("Set \(\.$policy) to \(\.$state)")
    }

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let done = try await explained { try await model.switchPolicy(policy.id, to: state.change) }
        return .result(value: done.on, dialog: "\(done.text)")
    }
}

struct ReconnectTunnel: AppIntent {
    static let title: LocalizedStringResource = "Reconnect Snake Tunnel"
    static let description = IntentDescription(
        "Closes a tunnel and connects it again. Returns whether it is connected; a slow one may need longer than the action waits.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Tunnel")
    var tunnel: TunnelEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Reconnect \(\.$tunnel)")
    }

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let end = try await explained { try await model.reconnect(tunnel: tunnel.id) }
        return .result(value: end.yes, dialog: "\(end.text)")
    }
}

struct CheckPolicy: AppIntent {
    static let title: LocalizedStringResource = "Is Snake Policy On"
    static let description = IntentDescription(
        "Returns whether a policy is on in the profile that runs, and Snake is on and not paused. On does not mean connected: its tunnel may be down.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Policy")
    var policy: PolicyEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Is \(\.$policy) on")
    }

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let answer = try await explained { try await model.policyWorks(policy.id) }
        return .result(value: answer.yes, dialog: "\(answer.text)")
    }
}

struct CheckTunnel: AppIntent {
    static let title: LocalizedStringResource = "Is Snake Tunnel Connected"
    static let description = IntentDescription("Returns whether a tunnel is connected now.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Tunnel")
    var tunnel: TunnelEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Is \(\.$tunnel) connected")
    }

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let answer = try await explained { try await model.tunnelWorks(tunnel.id) }
        return .result(value: answer.yes, dialog: "\(answer.text)")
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
        // Ten is the most an app may list.
        AppShortcut(intent: SwitchPolicy(), phrases: ["Turn on a \(.applicationName) policy", "Turn on \(\.$policy) in \(.applicationName)"],
                    shortTitle: "Turn Policy On or Off", systemImageName: "switch.2")
        AppShortcut(intent: ReconnectTunnel(), phrases: ["Reconnect a \(.applicationName) tunnel", "Reconnect \(\.$tunnel) in \(.applicationName)"],
                    shortTitle: "Reconnect Tunnel", systemImageName: "arrow.clockwise")
        AppShortcut(intent: CheckPolicy(), phrases: ["Is a \(.applicationName) policy on", "Is \(\.$policy) on in \(.applicationName)"],
                    shortTitle: "Is Policy On", systemImageName: "questionmark.circle")
        AppShortcut(intent: CheckTunnel(), phrases: ["Is a \(.applicationName) tunnel connected", "Is \(\.$tunnel) connected in \(.applicationName)"],
                    shortTitle: "Is Tunnel Connected", systemImageName: "network")
    }
}
