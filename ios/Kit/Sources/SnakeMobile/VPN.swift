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
    /// The configuration was read from the system, or written to it,
    /// in this run of the app.
    @ObservationIgnored private var loaded = false
    /// The read under way, so a second caller waits for it.
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// Counts this app's writes of the configuration, so a read that
    /// was under way during one is not taken for newer than the write.
    @ObservationIgnored private var writes = 0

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
        case .connected: return "On"
        case .connecting: return "Starting"
        case .disconnecting: return "Stopping"
        case .reasserting: return "Reconnecting"
        case .disconnected: return "Off"
        default: return installed ? "Off" : "Not Set Up"
        }
    }

    /// Reads this app's VPN configuration from the system. One read at
    /// a time: a second caller (a Shortcut beside the app's own start)
    /// waits for the first instead of reading beside it.
    public func load() async {
        if let loading {
            await loading.value
            return
        }
        let reading = Task { await self.read() }
        loading = reading
        await reading.value
        loading = nil
    }

    /// For a step made away from the screens (a Shortcut), which may
    /// run before the app has read anything: reads the configuration
    /// if this run of the app has not yet. When it has, it only looks
    /// at the connection: a new read would swap the configuration
    /// object under a change that is under way.
    public func ready() async {
        if loaded {
            _ = look()
        } else {
            await load()
        }
    }

    private func read() async {
        let mark = writes
        do {
            let all = try await NETunnelProviderManager.loadAllFromPreferences()
            // Written meanwhile (switched on or off, settings changed):
            // what was read may be from before that write, and saving
            // an older copy later is refused (Apple,
            // NEVPNError.configurationStale: the configuration was
            // modified "since the last time the app loaded" it). The
            // written one stays.
            // https://developer.apple.com/documentation/networkextension/nevpnerror-swift.struct/code/configurationstale
            guard mark == writes else { return }
            adopt(all.first)
        } catch {
            problem = Self.explain(error)
        }
    }

    private func adopt(_ m: NETunnelProviderManager?) {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        loaded = true
        manager = m
        installed = m != nil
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
    /// the system asks the person to allow a VPN configuration.
    private func save(enabledOnDemand: Bool) async throws -> NETunnelProviderManager {
        let m = manager ?? NETunnelProviderManager()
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
        m.isEnabled = true
        let always = NEOnDemandRuleConnect()
        always.interfaceTypeMatch = .any
        m.onDemandRules = [always]
        m.isOnDemandEnabled = enabledOnDemand
        writes += 1
        try await m.saveToPreferences()
        // Apple: load again after saving, before the configuration is used.
        try await m.loadFromPreferences()
        adopt(m)
        return m
    }

    /// Switches the VPN on.
    public func turnOn() async {
        problem = nil
        do {
            let m = try await save(enabledOnDemand: keepOn)
            try m.connection.startVPNTunnel()
        } catch {
            problem = Self.explain(error)
        }
    }

    /// Switches the VPN off. "Keep on" is taken off first: otherwise
    /// the system would start it again at once.
    public func turnOff() async {
        problem = nil
        guard let m = manager else { return }
        do {
            if m.isOnDemandEnabled {
                m.isOnDemandEnabled = false
                writes += 1
                try await m.saveToPreferences()
            }
            m.connection.stopVPNTunnel()
        } catch {
            problem = Self.explain(error)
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
        problem = nil
        guard let m = manager, isOn else { return }
        do {
            if m.isOnDemandEnabled {
                m.isOnDemandEnabled = false
                writes += 1
                try await m.saveToPreferences()
            }
            m.connection.stopVPNTunnel()
        } catch {
            problem = Self.explain(error)
            return
        }
        for _ in 0..<40 where m.connection.status != .disconnected && m.connection.status != .invalid {
            try? await Task.sleep(for: .milliseconds(250))
        }
        await turnOn()
    }

    /// Applies changed settings (keep on, fallback resolvers) to an
    /// installed configuration.
    public func settingsChanged() async {
        guard manager != nil else { return }
        do {
            _ = try await save(enabledOnDemand: keepOn && isOn)
        } catch {
            problem = Self.explain(error)
        }
    }

    /// Removes the VPN configuration from the system.
    public func remove() async {
        guard let m = manager else { return }
        do {
            writes += 1
            try await m.removeFromPreferences()
            adopt(nil)
        } catch {
            problem = Self.explain(error)
        }
    }

    static func explain(_ error: Error) -> String {
        #if targetEnvironment(simulator)
        return "The Simulator has no VPN support. The policies and tunnels can be edited here; routing needs a real iPhone."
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
                if once.first() { c.resume(throwing: HelperError.notRunning("The tunnel did not answer.")) }
            }
        }
        guard let data, let reply = CoreReply.decode(data) else {
            throw HelperError.notRunning("The tunnel did not answer.")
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
