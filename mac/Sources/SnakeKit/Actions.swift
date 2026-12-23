import Foundation

// What an action made away from the app's screens does (Shortcuts, Siri,
// a widget's button): it finds the policy it was set up with, waits for
// the helper's word and says how it ended. The same on the Mac and the
// iPhone.

/// Why an action could not be done, for the person.
public struct ActionError: LocalizedError, Equatable {
    public let reason: String
    public init(_ reason: String) { self.reason = reason }
    public var errorDescription: String? { reason }
}

// MARK: - Finding a saved policy or profile again

extension ClientConfig {
    /// A text that finds this policy again later, for a shortcut or a
    /// widget that keeps it. Its number alone would not do: a new policy
    /// takes the number of a deleted one, and a saved "turn off" would
    /// then switch off the wrong policy.
    public func reference(of p: Policy) -> String { Self.reference(p.id, p.name) }
    public func reference(of p: Profile) -> String { Self.reference(p.id, p.name) }

    /// The policy a reference was made for; nil when it was deleted, or
    /// renamed (which looks the same as deleted and made again).
    public func policy(reference: String) -> Policy? {
        Self.find(reference, in: policies, id: \.id, name: \.name)
    }

    public func profile(reference: String) -> Profile? {
        // Shortcuts made before references existed hold the number.
        if let id = Int(reference) { return profiles.first { $0.id == id } }
        return Self.find(reference, in: profiles, id: \.id, name: \.name)
    }

    private static func reference(_ id: Int, _ name: String) -> String { "\(id)/\(name)" }

    private static func find<T>(_ reference: String, in all: [T], id: KeyPath<T, Int>, name: KeyPath<T, String>) -> T? {
        let named = all.filter { $0[keyPath: name] == Self.name(in: reference) }
        // The number tells apart two of the same name.
        return named.first { Self.reference($0[keyPath: id], $0[keyPath: name]) == reference } ?? (named.count == 1 ? named[0] : nil)
    }

    /// The name in a reference, for a message about one that is gone.
    static func name(in reference: String) -> String {
        guard let slash = reference.firstIndex(of: "/") else { return reference }
        return String(reference[reference.index(after: slash)...])
    }
}

// MARK: - What an action asks for and how it ended

public enum PolicyChange: Sendable {
    case on, off, opposite
}

/// A policy after an action switched it.
public struct PolicySwitched: Equatable, Sendable {
    public var name: String
    public var on: Bool
    /// The profile whose switch it was; nil: the policy's own.
    public var profile: String?
    public var folderOff = false
    public var routing = true
    public var paused = false

    /// Says so, and why the policy may still do nothing.
    public var text: String {
        let done = switch (on, profile) {
        case (true, let p?): tr("“\(name)” is on in the profile “\(p)”.")
        case (true, nil): tr("“\(name)” is on.")
        case (false, let p?): tr("“\(name)” is off in the profile “\(p)”.")
        case (false, nil): tr("“\(name)” is off.")
        }
        guard on else { return done }
        if !routing { return done + " " + tr("It has no effect until Snake is on.") }
        if paused { return done + " " + tr("It has no effect until the pause ends.") }
        if folderOff { return done + " " + tr("It has no effect until its folder is on.") }
        return done
    }
}

/// Whether a policy or tunnel works now, and the sentence that says it.
public struct ActionAnswer: Equatable, Sendable {
    public var yes: Bool
    public var text: String
}

/// The helper's state as an action needs it.
public struct ActionState: Sendable {
    /// Snake is on (on the iPhone: its VPN is).
    public var routing: Bool
    public var status: HelperStatus

    public init(routing: Bool, status: HelperStatus) {
        self.routing = routing
        self.status = status
    }

    /// The saved router whose network this device is on (nil: away).
    var homeKey: String? {
        status.home?.state == HomeStatus.home ? status.home?.key : nil
    }
}

extension TunnelStatus {
    /// Its server answered and nothing is wrong, as `shortState` says it.
    public var isConnected: Bool {
        running && !isRestarting && (error ?? "").isEmpty && lastHandshake != nil
    }
}

// MARK: - The actions

/// What the actions need from the app's model.
@MainActor
public protocol ActionModel: AnyObject {
    /// The state read now, not the one on screen; throws an ActionError
    /// when it cannot be read.
    func actionState() async throws -> ActionState
    /// The settings read now.
    func actionSettings() async throws -> ClientConfig
    /// Makes a change on top of the settings the helper has, after the
    /// changes still being saved. Returns the helper's complaint.
    func change(_ edit: (inout ClientConfig) throws -> Void) async throws -> String?
    func actionRestart(tunnel id: String) async throws -> HelperStatus
}

/// Thrown out of a change that has nothing to do, so nothing is saved.
private struct AlreadySo: Error {}

extension ActionModel {
    /// Turns a policy on or off in the profile that runs here (none runs:
    /// its own switch), as its switch in the app does.
    public func switchPolicy(_ reference: String, to change: PolicyChange) async throws -> PolicySwitched {
        let now = try await actionState()
        var result: PolicySwitched?
        try await save { c in
            guard let p = c.policy(reference: reference) else {
                throw ActionError(tr("There is no policy “\(ClientConfig.name(in: reference))” any more. If it was renamed, choose it again."))
            }
            // From these settings: a profile picked a moment ago counts.
            let profile = c.profileAt(router: now.homeKey)
            let was = c.isOn(p.id, in: profile?.id)
            let on = switch change {
            case .on: true
            case .off: false
            case .opposite: !was
            }
            result = PolicySwitched(name: p.name, on: on, profile: profile?.name, folderOff: !c.folderOn(p),
                                    routing: now.routing, paused: now.status.paused != nil)
            if on == was { throw AlreadySo() }
            c.setOn(on, policy: p.id, in: profile?.id)
        }
        guard let result else { throw ActionError(tr("Snake did not answer.")) }
        return result
    }

    /// Runs a profile everywhere (nil: automatically, by router) and
    /// returns its name.
    @discardableResult
    public func runProfile(_ reference: String?) async throws -> String? {
        var name: String?
        try await save { c in
            var pick: Int?
            if let reference {
                guard let p = c.profile(reference: reference) else {
                    throw ActionError(tr("The profile “\(ClientConfig.name(in: reference))” no longer exists."))
                }
                (pick, name) = (p.id, p.name)
            }
            if c.profilePick == pick { throw AlreadySo() }
            c.profilePick = pick
        }
        return name
    }

    /// Restarts a tunnel and waits for its server, for `looks` readings
    /// (an action in the background gets about 30 seconds in all).
    public func reconnect(tunnel id: String, looks: Int = 15,
                          pause: () async throws -> Void = { try await Task.sleep(for: .seconds(1)) }) async throws -> ActionAnswer {
        let now = try await actionState()
        let name = try await tunnelName(id)
        guard now.routing else { throw ActionError(tr("Snake is off. Turn it on first.")) }
        var status = try await actionRestart(tunnel: id)
        for look in 0...looks {
            if status.tunnels.contains(where: { $0.id == id && $0.isConnected }) {
                return ActionAnswer(yes: true, text: tr("“\(name)” is connected again."))
            }
            if look == looks { break }
            try await pause()
            // One reading that is lost does not end the wait.
            if let s = try? await actionState().status { status = s }
        }
        if let t = status.tunnels.first(where: { $0.id == id }), !t.isRestarting, let error = t.error, !error.isEmpty {
            throw ActionError(tr("“\(name)” did not connect: \(said(error))"))
        }
        return ActionAnswer(yes: false, text: tr("“\(name)” was restarted and is still connecting."))
    }

    /// Whether a policy decides about traffic now.
    public func policyWorks(_ reference: String) async throws -> ActionAnswer {
        let now = try await actionState()
        let c = try await actionSettings()
        guard let p = c.policy(reference: reference) else {
            throw ActionError(tr("There is no policy “\(ClientConfig.name(in: reference))” any more. If it was renamed, choose it again."))
        }
        let profile = c.profileAt(router: now.homeKey)
        guard c.isOn(p.id, in: profile?.id) else {
            return ActionAnswer(yes: false, text: PolicySwitched(name: p.name, on: false, profile: profile?.name).text)
        }
        let yes = now.routing && now.status.paused == nil && c.folderOn(p)
        return ActionAnswer(yes: yes, text: PolicySwitched(
            name: p.name, on: true, profile: profile?.name, folderOff: !c.folderOn(p),
            routing: now.routing, paused: now.status.paused != nil).text)
    }

    /// Whether a tunnel is connected now.
    public func tunnelWorks(_ id: String) async throws -> ActionAnswer {
        let now = try await actionState()
        let name = try await tunnelName(id)
        guard now.routing else { return ActionAnswer(yes: false, text: tr("“\(name)” is not connected: Snake is off.")) }
        guard let t = now.status.tunnels.first(where: { $0.id == id }) else {
            return ActionAnswer(yes: false, text: tr("“\(name)” is not connected: no policy uses it now."))
        }
        return t.isConnected
            ? ActionAnswer(yes: true, text: tr("“\(name)” is connected."))
            : ActionAnswer(yes: false, text: tr("“\(name)” is not connected: \(t.shortState)"))
    }

    private func tunnelName(_ id: String) async throws -> String {
        guard let t = try await actionSettings().tunnels.first(where: { $0.id == id }) else {
            throw ActionError(tr("That tunnel no longer exists."))
        }
        return t.name
    }

    private func save(_ edit: (inout ClientConfig) throws -> Void) async throws {
        do {
            let complaint = try await change { c in
                // As the app reads them: an older helper's settings too.
                c.moveOldRouter()
                c.movePoliciesToRouters()
                c.adoptProfileSwitches()
                try edit(&c)
            }
            if let complaint { throw ActionError(complaint) }
        } catch is AlreadySo {}
    }
}
