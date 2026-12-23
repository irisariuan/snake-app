import Foundation
import NetworkExtension
import Observation

/// The app's side of the VPN configuration: installing it, switching
/// it on and off, and following its state.
///
/// The configuration belongs to the system (Settings > VPN). Creating
/// it makes the system ask the person once. Apple's Network Extension
/// needs the paid developer program and does not exist in the
/// Simulator; there every call here reports a problem and the app
/// works on the configuration only.
@MainActor
@Observable
public final class VPNController {
    /// The system's state of the VPN.
    public private(set) var status: NEVPNStatus = .invalid
    /// A VPN configuration of this app exists in the system.
    public private(set) var installed = false
    /// Why the last action did not work.
    public var problem: String?

    /// Keep the VPN on: the system starts it again whenever the device
    /// has a network (after a restart, a network change, a crash).
    public var keepOn: Bool {
        didSet { UserDefaults.standard.set(keepOn, forKey: "keepOn") }
    }

    /// Resolvers for direct lookups when the system does not name any.
    public var fallbackResolvers: [String] {
        didSet { UserDefaults.standard.set(fallbackResolvers, forKey: "fallbackResolvers") }
    }

    @ObservationIgnored private var manager: NETunnelProviderManager?
    @ObservationIgnored private var observer: NSObjectProtocol?
    /// Follows changes of the stored configuration (see `follow`).
    @ObservationIgnored private var configObserver: NSObjectProtocol?
    /// A read for a change notice waits for its turn: later notices
    /// meanwhile need no read of their own.
    @ObservationIgnored private var rereadAsked = false
    /// When the last read ended (see `reread`).
    @ObservationIgnored private var lastRead: ContinuousClock.Instant?
    /// The text `problem` got from a failed read: a good read later
    /// takes it away again, but not a problem some other step put there.
    @ObservationIgnored private var readProblem: String?
    /// Why nothing is known about the VPN: its configuration could not
    /// be read, so `isOn` being false does not mean that it is off.
    public var unread: String? { manager == nil ? readProblem : nil }
    /// The "connect on demand" this app last wrote; nil until it wrote
    /// one. A read that finds another value means the person changed it
    /// in Settings > VPN, and "Keep Snake On" follows (see `noticeOnDemand`).
    /// Kept across launches: iOS often ends the app while the person is
    /// in Settings.
    private var savedOnDemand: Bool? {
        get { UserDefaults.standard.object(forKey: "savedOnDemand") as? Bool }
        set { UserDefaults.standard.set(newValue, forKey: "savedOnDemand") }
    }
    /// A removal is under way: `installed` stays false meanwhile, also
    /// when a read in between still finds the configuration.
    @ObservationIgnored private var removing = false
    /// A restart has stopped the tunnel and not yet started it again.
    @ObservationIgnored private var restarting = false
    /// Reads and writes of the system's configuration, one at a time.
    /// A read (the app coming to the front, a Shortcut) used to run
    /// beside a write (the switch, a restart, a changed setting): it
    /// could bring back the configuration from before the write and
    /// put that object in the place of the one just saved. Now the
    /// read waits for the write and sees its result, and a write
    /// starts from what the read before it found.
    @ObservationIgnored private let turns = Turns()

    public init() {
        let d = UserDefaults.standard
        keepOn = d.object(forKey: "keepOn") as? Bool ?? true
        fallbackResolvers = d.stringArray(forKey: "fallbackResolvers") ?? FallbackResolvers.standard
    }

    /// The VPN is on or on its way there.
    public var isOn: Bool {
        switch status {
        case .connected, .connecting, .reasserting: return true
        default: return false
        }
    }

    /// Looks at the system's connection this moment. `status` only
    /// follows when the system's notice has arrived, a moment later, so
    /// a step that must not cross another looks here. What it sees
    /// becomes `status` at once, so the switch, `isOn` and `liveSession`
    /// never show an older state than the step went by.
    public func look() -> SwitchLine.Phase {
        let now = manager?.connection.status ?? .invalid
        if status != now { status = now }
        switch now {
        case .connected, .connecting, .reasserting: return .on
        case .disconnecting: return .stopping
        default: return .off
        }
    }

    /// The session to send provider messages through, while the
    /// extension runs.
    public var liveSession: NETunnelProviderSession? {
        guard status == .connected || status == .reasserting else { return nil }
        return manager?.connection as? NETunnelProviderSession
    }

    /// The way to the core in the extension, nil while it does not run.
    public func liveTransport() -> ProviderTransport? {
        liveSession.map(ProviderTransport.init(session:))
    }

    public var statusText: String {
        switch status {
        case .connected: return tr("On")
        case .connecting: return tr("Starting")
        case .disconnecting: return tr("Stopping")
        case .reasserting: return tr("Reconnecting")
        case .disconnected: return tr("Off")
        default: return installed ? tr("Off") : tr("Not Set Up")
        }
    }

    /// Reads this app's VPN configuration from the system, after a
    /// change of it that is under way. Every caller gets a new read:
    /// the object does not follow changes made outside the app, such as
    /// another VPN chosen in Settings. Apple writes this for Personal
    /// VPN configurations (NEVPNManager.isEnabled: "you will need to
    /// re-load the VPN configuration from the preferences in order to
    /// see the change in value"); a configuration of this kind is also
    /// one of which only one is enabled at a time (NETunnelProviderManager:
    /// "Only one enterprise VPN configuration can be enabled on the
    /// system at a time"), and the same is taken to hold for it.
    /// https://developer.apple.com/documentation/networkextension/nevpnmanager/isenabled
    /// https://developer.apple.com/documentation/networkextension/netunnelprovidermanager
    public func load() async {
        follow()
        await turns.run {
            do {
                _ = try await read()
            } catch {
                let text = Self.explain(error)
                problem = text
                readProblem = text
            }
        }
    }

    /// Reads the configuration and takes it as `manager`. Only called
    /// inside a turn. A read that works takes away the problem an
    /// earlier failed read showed.
    private func read() async throws -> NETunnelProviderManager? {
        let all = try await NETunnelProviderManager.loadAllFromPreferences()
        defer { lastRead = .now }
        if let readProblem, problem == readProblem { problem = nil }
        readProblem = nil
        // One configuration is wanted. An older build could add a second
        // one after a failed read (save made a new one when it had
        // none); the enabled one stays and the others are removed, so
        // Settings > VPN does not show Snake twice.
        let kept = all.first { $0.isEnabled } ?? all.first
        for extra in all where extra !== kept {
            try? await extra.removeFromPreferences()
        }
        if let kept { noticeOnDemand(kept) }
        adopt(kept)
        return kept
    }

    /// The configuration to change: the one read last, or, when there
    /// is none (none yet, or the last read failed), a fresh read. Only
    /// called inside a turn.
    private func inHand() async throws -> NETunnelProviderManager? {
        if let manager { return manager }
        return try await read()
    }

    /// "Keep Snake On" follows a "connect on demand" changed in the
    /// Settings app (Settings > VPN): freshly loaded `m` has another value than this app last
    /// wrote. Turned on, always. Turned off, only while the VPN is on:
    /// with the VPN off, on-demand off is also what switching off
    /// leaves (in the app or, it is reported, in Settings), and that
    /// must not take away Keep Snake On for the next start.
    private func noticeOnDemand(_ m: NETunnelProviderManager) {
        guard let saved = savedOnDemand, m.isOnDemandEnabled != saved else { return }
        savedOnDemand = m.isOnDemandEnabled
        if m.isOnDemandEnabled {
            keepOn = true
        } else {
            switch m.connection.status {
            case .connected, .connecting, .reasserting: keepOn = false
            default: break
            }
        }
    }

    /// Reads the configuration again whenever it changes in the system,
    /// also outside the app (another VPN chosen in Settings, the
    /// configuration removed there). Apple: NEVPNConfigurationChangeNotification
    /// is "Posted after the VPN configuration stored in the Network
    /// Extension preferences changes."
    /// https://developer.apple.com/documentation/networkextension/nevpnconfigurationchangenotification
    private func follow() {
        guard configObserver == nil else { return }
        configObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNConfigurationChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reread() }
        }
    }

    /// Reads the configuration again after a change notice.
    ///
    /// Apple does not say whether a read itself can post the notice; if
    /// it did, every read would ask for the next one. A notice that
    /// comes within a second of a read's end is therefore taken as that
    /// read's echo and needs no read of its own; the next notice, or the
    /// app coming back to the front (load), reads again.
    private func reread() {
        if let lastRead, ContinuousClock.now - lastRead < .seconds(1) { return }
        guard !rereadAsked else { return }
        rereadAsked = true
        Task {
            await turns.run {
                rereadAsked = false
                do {
                    _ = try await read()
                } catch {
                    // The configuration last read stays; the next notice
                    // or the next step reads again.
                }
            }
        }
    }

    private func adopt(_ m: NETunnelProviderManager?) {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        manager = m
        installed = m != nil && !removing
        status = m?.connection.status ?? .invalid
        guard let m else { return }
        observer = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange, object: m.connection, queue: .main
        ) { [weak self] _ in
            // The connection's status when this runs, not the one the
            // notice was posted for: a step may have looked since
            // (look), and an older value must not come back over that.
            Task { @MainActor in
                _ = self?.look()
            }
        }
    }

    /// Writes the configuration as this build wants it. The first time,
    /// the system asks the person to allow a VPN configuration. Only
    /// called inside a turn (`turns`).
    ///
    /// - enable: make Snake the VPN in use (switching it on). Otherwise
    ///   the configuration stays enabled or not as the system has it:
    ///   a changed setting must not take over from another VPN the
    ///   person chose in Settings ("Only one Personal VPN configuration
    ///   can be enabled simultaneously", NEVPNManager.isEnabled).
    /// https://developer.apple.com/documentation/networkextension/nevpnmanager/isenabled
    /// - onDemand: "connect on demand" to write, given the one the
    ///   system has now (false for a new configuration).
    private func save(onDemand: (Bool) -> Bool, enable: Bool) async throws -> NETunnelProviderManager {
        // Without a configuration in hand (none yet, or the last read
        // failed) it reads first, so an existing one is changed instead
        // of a second one added beside it. A read that fails throws:
        // nothing is written. Apple also wants a load before the first
        // save after launch (NEVPNManager.saveToPreferences: "You must
        // call loadFromPreferences(completionHandler:) at least once
        // before calling this method the first time after your app
        // launches").
        // https://developer.apple.com/documentation/networkextension/nevpnmanager/savetopreferences(completionhandler:)
        let held = try await inHand()
        // The object in hand may be older than the system's
        // configuration (a change notice not read yet): load it afresh,
        // so what is kept below is what the system has now.
        if let held {
            try await held.loadFromPreferences()
            noticeOnDemand(held)
        }
        let m = held ?? NETunnelProviderManager()
        let proto = (m.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        proto.providerBundleIdentifier = SnakeShared.tunnelBundleID
        // There is no single server; the system only shows this text.
        proto.serverAddress = "Snake"
        proto.providerConfiguration = [SnakeShared.fallbackResolversKey: fallbackResolvers]
        // includeAllNetworks and enforceRoutes stay off: they override
        // the binding of the extension's own sockets to the real
        // network, which the direct and tunnel connections rely on.
        m.protocolConfiguration = proto
        m.localizedDescription = "Snake"
        if enable || held == nil { m.isEnabled = true }
        let always = NEOnDemandRuleConnect()
        always.interfaceTypeMatch = .any
        m.onDemandRules = [always]
        let demand = onDemand(held?.isOnDemandEnabled ?? false)
        m.isOnDemandEnabled = demand
        try await m.saveToPreferences()
        savedOnDemand = demand
        // Apple: load again after saving, before the configuration is used.
        try await m.loadFromPreferences()
        adopt(m)
        return m
    }

    /// Writes "connect on demand" off before a stop, always: the object
    /// in hand may be older than the system's configuration (the person
    /// may have turned it on in Settings since), and with it on the
    /// system would start the VPN again at once. Loaded afresh first, so
    /// the save is not refused as stale and keeps everything else as
    /// the system has it.
    private func stayOff(_ m: NETunnelProviderManager) async throws {
        try await m.loadFromPreferences()
        m.isOnDemandEnabled = false
        try await m.saveToPreferences()
        savedOnDemand = false
    }

    /// Switches the VPN on.
    public func turnOn() async {
        await turnOn(afterRestart: false)
    }

    /// afterRestart: the start of a restart, which does not happen when
    /// the configuration was removed during the restart's wait (it
    /// would add it back).
    private func turnOn(afterRestart: Bool) async {
        await turns.run {
            problem = nil
            // A restart's stop has run its course: from here on a
            // change of the settings is saved again (this save already
            // takes the settings as they are now).
            let wasRestarting = restarting
            restarting = false
            if afterRestart, wasRestarting, manager == nil { return }
            do {
                let m = try await save(onDemand: { _ in keepOn }, enable: true)
                try m.connection.startVPNTunnel()
            } catch {
                problem = Self.explain(error)
            }
        }
    }

    /// Switches the VPN off. "Keep on" is taken off first: otherwise
    /// the system would start it again at once.
    public func turnOff() async {
        await turns.run {
            problem = nil
            do {
                // After a failed read the VPN may still be on: read
                // again rather than do nothing.
                guard let m = try await inHand() else { return }
                do {
                    try await stayOff(m)
                } catch {
                    // Stopped all the same: the person asked for off.
                    // The system may start it again by itself; the
                    // problem says why.
                    problem = Self.explain(error)
                }
                m.connection.stopVPNTunnel()
            } catch {
                problem = Self.explain(error)
            }
        }
    }

    /// Restart: stops the routing extension's tunnel and starts it
    /// again, so the core inside starts afresh. iOS has no way for an app
    /// to quit and reopen itself ("There is no API provided for
    /// gracefully terminating an iOS application", Apple QA1561), and
    /// the routing runs in the extension, not in the app, so this is the
    /// restart that changes something. Both calls only begin the change
    /// ("This method returns immediately", NEVPNConnection
    /// stopVPNTunnel/startVPNTunnel): it waits for .disconnected
    /// between them, at most ten seconds. Keep on is taken off for the
    /// stop, as in turnOff, so the system does not start the old session
    /// again itself; turnOn puts it back.
    public func restart() async {
        let stopped: NETunnelProviderManager? = await turns.run {
            problem = nil
            do {
                guard let m = try await inHand(), look() == .on else { return nil }
                try await stayOff(m)
                m.connection.stopVPNTunnel()
                restarting = true
                return m
            } catch {
                problem = Self.explain(error)
                return nil
            }
        }
        // The wait is outside the turn: a read may come between. The
        // start that follows takes the configuration as it is then.
        guard stopped != nil else { return }
        // `look` reads the configuration in hand now: a change notice
        // during the wait may have read it again into a new object.
        for _ in 0..<40 {
            if look() == .off { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        await turnOn(afterRestart: true)
    }

    /// Applies changed settings (keep on, fallback resolvers) to an
    /// installed configuration.
    /// During a restart nothing is saved: the stopping session must not
    /// get "keep on" back (the system would start it again itself), and
    /// the restart's start saves the settings as they are then.
    public func settingsChanged() async {
        await turns.run {
            guard manager != nil, !restarting else { return }
            do {
                // Keep on: on-demand while the VPN is on, or when the
                // system already has it (the person may have turned it
                // on in Settings, and "Keep Snake On" followed).
                let on = look() == .on
                _ = try await save(onDemand: { keepOn && ($0 || on) }, enable: false)
            } catch {
                problem = Self.explain(error)
            }
        }
    }

    /// Removes the VPN configuration from the system. It shows as gone
    /// at once (`installed` turns false before the system is asked);
    /// on a refusal it comes back and the answer says why.
    public func remove() async -> String? {
        removing = true
        installed = false
        return await turns.run {
            defer {
                removing = false
                installed = manager != nil
            }
            do {
                guard let m = try await inHand() else { return nil }
                try await m.removeFromPreferences()
                adopt(nil)
                return nil
            } catch {
                return Self.explain(error)
            }
        }
    }

    static func explain(_ error: Error) -> String {
        #if targetEnvironment(simulator)
        return tr("The Simulator has no VPN support. The policies and tunnels can be edited here; routing needs a real iPhone.")
        #else
        return error.localizedDescription
        #endif
    }
}

/// Calls the core inside the running tunnel extension.
public struct ProviderTransport: CoreTransport {
    // NETunnelProviderSession is not Sendable; it is only used to send.
    private struct Box: @unchecked Sendable { let session: NETunnelProviderSession }
    private let box: Box

    public init(session: NETunnelProviderSession) { box = Box(session: session) }

    public func call(_ request: CoreRequest, timeout: Int) async throws -> CoreReply {
        let session = box.session
        let data: Data? = try await withCheckedThrowingContinuation { (c: CheckedContinuation<Data?, Error>) in
            let once = Once()
            do {
                try session.sendProviderMessage(request.encoded()) { reply in
                    if once.first() { c.resume(returning: reply) }
                }
            } catch {
                if once.first() { c.resume(throwing: HelperError.notRunning(error.localizedDescription)) }
                return
            }
            // The system does not call back when the extension goes
            // away in the middle of a call.
            DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(timeout)) {
                if once.first() { c.resume(throwing: HelperError.notRunning(tr("The tunnel did not answer."))) }
            }
        }
        guard let data, let reply = CoreReply.decode(data) else {
            throw HelperError.notRunning(tr("The tunnel did not answer."))
        }
        return reply
    }
}

/// True exactly once, from any thread.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func first() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

/// The core the app talks to: the one in the tunnel extension while
/// the VPN is on, the app's own while it is off. Both read and write
/// the same configuration file.
public struct PhoneCore: CoreTransport {
    private let live: @Sendable () async -> ProviderTransport?
    private let local: any CoreTransport

    public init(vpn: VPNController, local: any CoreTransport) {
        self.local = local
        live = { [weak vpn] in
            guard let vpn else { return nil }
            return await vpn.liveTransport()
        }
    }

    public func call(_ request: CoreRequest, timeout: Int) async throws -> CoreReply {
        if let tunnel = await live() {
            return try await tunnel.call(request, timeout: timeout)
        }
        return try await local.call(request, timeout: timeout)
    }
}
