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
    /// then switch off the wrong policy. Once it has its identity
    /// (Policy.uid) that is in it too, and finds it after a rename.
    public func reference(of p: Policy) -> String { Self.reference(p.id, p.uid, p.name) }
    public func reference(of p: Profile) -> String { Self.reference(p.id, p.uid, p.name) }

    /// The policy a reference was made for; nil when it was deleted, or
    /// renamed without an identity (which looks the same as deleted and
    /// made again). Another one of the same name does not count: two may
    /// share a name.
    public func policy(reference: String) -> Policy? {
        // Joining two devices can change an identity, and older references
        // have none, so number and name together count as well.
        if let uid = Self.uid(in: reference), let p = policies.first(where: { $0.uid == uid }) { return p }
        return policies.first { String($0.id) == Self.number(in: reference) && $0.name == Self.name(in: reference) }
    }

    public func profile(reference: String) -> Profile? {
        // Shortcuts made before references existed hold the number.
        if let id = Int(reference) { return profiles.first { $0.id == id } }
        if let uid = Self.uid(in: reference), let p = profiles.first(where: { $0.uid == uid }) { return p }
        // The helper keeps their names apart, so the name is enough.
        return profiles.first { $0.name == Self.name(in: reference) }
    }

    /// "number/name", or "number~uid/name".
    private static func reference(_ id: Int, _ uid: String?, _ name: String) -> String {
        guard let uid, !uid.isEmpty, !uid.contains("/") else { return "\(id)/\(name)" }
        return "\(id)~\(uid)/\(name)"
    }

    static func number(in reference: String) -> String {
        String(reference.prefix { $0 != "/" && $0 != "~" })
    }

    static func uid(in reference: String) -> String? {
        // Only before the slash: a name may have a "~" too.
        guard let slash = reference.firstIndex(of: "/") else { return nil }
        let head = reference[..<slash]
        return head.firstIndex(of: "~").map { String(head[head.index(after: $0)...]) }
    }

    /// The name in a reference, for a message about one that is gone.
    public static func name(in reference: String) -> String {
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
    /// Saved, but its tunnels were not all up when the action had to end.
    public var connecting = false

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
        if connecting { return done + " " + tr("Its tunnels are still connecting.") }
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

    /// Whether the helper looked for a saved router yet, where the
    /// profile that runs depends on it (in isolated mode too).
    func knowsPlace(for c: ClientConfig) -> Bool {
        guard c.profilePick == nil, c.profiles.contains(where: { !$0.routers.isEmpty }) else { return true }
        guard let home = status.home else { return true }
        // Before the first look "away" is a guess. An older helper does not
        // say whether it looked; "off" is then all there is to go by.
        return home.checked?.ever ?? (home.state != HomeStatus.off)
    }
}

extension TunnelStatus {
    /// Its server answered and it reports no problem, as `shortState` says it.
    var answered: Bool {
        running && !isUnderWay && (error ?? "").isEmpty && lastHandshake != nil
    }

    /// Opening, by the helper's word for it.
    var isUnderWay: Bool { ["restarting", "starting", "connecting"].contains(error) }

    /// The checks found that nothing answers through it any more. A tunnel
    /// that leads only to its server's own network is no fault.
    var foundDead: Bool {
        health?.down == true && health?.error != "the tunnel does not lead to the internet"
    }

    /// It answered, and the checks through it are answered too.
    public var isConnected: Bool { answered && !foundDead }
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

/// What becomes of the choice of profile (run nil: automatically).
enum ProfileChoice {
    case run(Profile?), leave
}

extension ActionError {
    static func noProfile(_ reference: String) -> ActionError {
        ActionError(tr("The profile “\(ClientConfig.name(in: reference))” no longer exists."))
    }
}

/// `seconds`: how long an action may take. The system gives one in the
/// background about 30, and the app may have had to start for it.
extension ActionModel {
    /// Turns a policy on or off in the profile that runs here (none runs:
    /// its own switch), as its switch in the app does.
    public func switchPolicy(_ reference: String, to change: PolicyChange, seconds: Double = 22) async throws -> PolicySwitched {
        let end = ContinuousClock.now + .seconds(seconds)
        let now = try await stateHere()
        let box = Box<(PolicySwitched, id: Int, profile: Int?)>()
        let settled = try await save(until: end) { c in
            guard let p = c.policy(reference: reference) else { throw Self.gone(reference) }
            // From these settings: a profile picked a moment ago counts.
            guard now.knowsPlace(for: c) else { throw Self.placeUnknown(now) }
            let profile = c.profileAt(router: now.homeKey)
            let was = c.isOn(p.id, in: profile?.id)
            let on = switch change {
            case .on: true
            case .off: false
            case .opposite: !was
            }
            box.value = (PolicySwitched(name: p.name, on: on, profile: profile?.name, folderOff: !c.folderOn(p),
                                        routing: now.routing, paused: now.status.paused != nil), p.id, profile?.id)
            if on == was { throw AlreadySo() }
            c.setOn(on, policy: p.id, in: profile?.id)
        } holds: { c in
            box.value.map { c.isOn($0.id, in: $0.profile) == $0.0.on } ?? false
        }
        guard var done = box.value?.0 else { throw ActionError(tr("Snake did not answer.")) }
        done.connecting = !settled
        return done
    }

    /// Runs a profile everywhere (nil: automatically, by router) and
    /// returns its name.
    @discardableResult
    public func runProfile(_ reference: String?, seconds: Double = 22) async throws -> String? {
        try await choose(seconds: seconds) { c in
            guard let reference else { return .run(nil) }
            guard let p = c.profile(reference: reference) else { throw ActionError.noProfile(reference) }
            return .run(p)
        }
    }

    /// Changes the choice of profile to what `choice` says, asked with the
    /// settings that are about to be changed. Returns the profile's name.
    @discardableResult
    func choose(seconds: Double = 22, _ choice: @escaping (ClientConfig) throws -> ProfileChoice) async throws -> String? {
        let end = ContinuousClock.now + .seconds(seconds)
        // On the iPhone this waits while the VPN starts or stops.
        _ = try await actionState()
        let box = Box<Profile?>()
        try await save(until: end) { c in
            guard case .run(let p) = try choice(c) else { throw AlreadySo() }
            box.value = .some(p)
            if c.profilePick == p?.id { throw AlreadySo() }
            c.profilePick = p?.id
        } holds: { c in
            box.value.map { c.profilePick == $0?.id } ?? false
        }
        return (box.value ?? nil)?.name
    }

    /// Restarts a tunnel and waits for its server.
    public func reconnect(tunnel id: String, seconds: Double = 22, look: Double = 1) async throws -> ActionAnswer {
        let end = ContinuousClock.now + .seconds(seconds)
        let now = try await actionState()
        let name = try await tunnelName(id)
        guard now.routing else { throw ActionError(tr("Snake is off. Turn it on first.")) }
        let before = now.status.tunnels.first { $0.id == id }
        let sent = await within(seconds: left(until: end), late: Result<HelperStatus, Error>.failure(ActionError(tr("Snake did not answer.")))) {
            do { return .success(try await self.actionRestart(tunnel: id)) } catch { return .failure(error) }
        }
        var t = try sent.get().tunnels.first { $0.id == id }
        // The helper answers before the restart when another tunnel is
        // opening: what it says is then still about the old session.
        var closed = before?.answered != true
        while true {
            if let t {
                if !t.answered || t.lastHandshake != before?.lastHandshake { closed = true }
                if closed, t.answered { return ActionAnswer(yes: true, text: tr("“\(name)” is connected again.")) }
            }
            if ContinuousClock.now >= end { break }
            try await Task.sleep(for: .seconds(look))
            // One reading that is lost does not end the wait.
            let read = await within(seconds: min(5, left(until: end)), late: HelperStatus?.none) { try? await self.actionState().status }
            if let read { t = read.tunnels.first { $0.id == id } }
        }
        if closed, let t, !t.isUnderWay, let error = t.error, !error.isEmpty {
            throw ActionError(tr("“\(name)” did not connect: \(said(error))"))
        }
        return ActionAnswer(yes: false, text: tr("“\(name)” is still connecting."))
    }

    /// Whether a policy is on and Snake goes by it now.
    public func policyWorks(_ reference: String) async throws -> ActionAnswer {
        let c = try await actionSettings()
        guard let p = c.policy(reference: reference) else { throw Self.gone(reference) }
        let first = try await actionState()
        guard first.routing else { return ActionAnswer(yes: false, text: tr("“\(p.name)” has no effect now: Snake is off.")) }
        let now = try await stateHere(first)
        let profile = c.profileAt(router: now.homeKey)
        let on = c.isOn(p.id, in: profile?.id), folder = c.folderOn(p), paused = now.status.paused != nil
        var text = PolicySwitched(name: p.name, on: on, profile: profile?.name, folderOff: !folder, paused: paused).text
        let yes = on && folder && !paused
        // On does not mean tunnelled: say so where it is not.
        if yes, let way = now.status.way(of: p.id), ["direct", "block", "connecting"].contains(way.state) {
            text += " " + said(way.text)
        }
        return ActionAnswer(yes: yes, text: text)
    }

    /// Whether a tunnel is connected now.
    public func tunnelWorks(_ id: String) async throws -> ActionAnswer {
        let now = try await actionState()
        let name = try await tunnelName(id)
        guard now.routing else { return ActionAnswer(yes: false, text: tr("“\(name)” is not connected: Snake is off.")) }
        guard let t = now.status.tunnels.first(where: { $0.id == id }), t.running || !(t.error ?? "").isEmpty else {
            return ActionAnswer(yes: false, text: tr("“\(name)” is not connected: no policy uses it now."))
        }
        if t.isConnected { return ActionAnswer(yes: true, text: tr("“\(name)” is connected.")) }
        let why = t.answered ? t.healthText ?? t.shortState : t.shortState
        return ActionAnswer(yes: false, text: tr("“\(name)” is not connected: \(why)"))
    }

    // MARK: Steps

    private static func gone(_ reference: String) -> ActionError {
        ActionError(tr("There is no policy “\(ClientConfig.name(in: reference))” any more. If it was renamed, choose it again."))
    }

    private static func placeUnknown(_ now: ActionState) -> ActionError {
        ActionError(now.routing
            ? tr("Snake is still looking for your router, so it does not know which profile runs here. Try again in a moment.")
            : tr("Snake is off, so it does not know which profile runs here. Turn it on or pick a profile first."))
    }

    /// The state once the helper knows whether this is a saved router's
    /// network: right after Snake was turned on it does not yet, and the
    /// wrong profile would be switched. Most looks take less than the 9
    /// seconds this waits; a longer one ends in an error that says so.
    private func stateHere(_ first: ActionState? = nil) async throws -> ActionState {
        let c = try await actionSettings()
        var now: ActionState
        if let first { now = first } else { now = try await actionState() }
        let end = ContinuousClock.now + .seconds(9)
        while !now.knowsPlace(for: c) {
            guard now.routing, ContinuousClock.now < end else { throw Self.placeUnknown(now) }
            try await Task.sleep(for: .milliseconds(500))
            now = try await actionState()
        }
        return now
    }

    private func left(until end: ContinuousClock.Instant) -> Double {
        max(0, (end - ContinuousClock.now) / .seconds(1))
    }

    private func tunnelName(_ id: String) async throws -> String {
        guard let t = try await actionSettings().tunnels.first(where: { $0.id == id }) else {
            throw ActionError(tr("That tunnel no longer exists."))
        }
        return t.name
    }

    /// Saves a change and waits for the helper's word until `end`. The
    /// helper answers only when every tunnel is up or failed, which takes
    /// longer than an action has when a server does not answer: then
    /// `holds` tells whether the settings have the change. Answers whether
    /// the helper was done.
    @discardableResult
    private func save(until end: ContinuousClock.Instant, _ edit: @escaping (inout ClientConfig) throws -> Void,
                      holds: (ClientConfig) -> Bool) async throws -> Bool {
        let late = Box<Bool>(), made = Box<Bool>()
        let outcome = await within(seconds: left(until: end), late: Result<Bool, Error>.success(false)) {
            do {
                let complaint = try await self.change { c in
                    // Its turn came after the action had said that it did not.
                    if late.value == true { throw ActionError("") }
                    // As the app reads them: an older helper's settings too.
                    c.moveOldRouter()
                    c.movePoliciesToRouters()
                    c.adoptProfileSwitches()
                    try edit(&c)
                    made.value = true
                }
                if let complaint { return .failure(ActionError(complaint)) }
                return .success(true)
            } catch is AlreadySo {
                return .success(true)
            } catch {
                return .failure(error)
            }
        }
        if try outcome.get() { return true }
        guard made.value == true else {
            late.value = true
            throw ActionError(tr("Snake is still busy with an earlier change, so this one was not made. Try again in a moment."))
        }
        let has = await within(seconds: 3, late: ClientConfig?.none) { try? await self.actionSettings() }
        guard let has, holds(has) else { throw ActionError(tr("This may not have been saved. ").trimmingCharacters(in: .whitespaces)) }
        return false
    }
}

/// A value handed out of a closure that may run after its caller left.
@MainActor
private final class Box<T> {
    var value: T?
}
