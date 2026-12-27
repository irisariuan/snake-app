import Foundation
import Network
import NetworkExtension
import SnakeMobile
import os

/// The tunnel extension: the system starts it when the VPN goes on and
/// routes the device's traffic into it. It runs the routing core, which
/// decides every connection by the policies: through one of the
/// device's tunnels, directly, or not at all.
final class PacketTunnelProvider: NEPacketTunnelProvider, @unchecked Sendable {
    private let log = Logger(subsystem: "com.ariuan.snake.tunnel", category: "tunnel")
    private let queue = DispatchQueue(label: "com.ariuan.snake.tunnel")
    private var core: TunnelCore?
    /// Keeps the widgets' copy of the state. Used on `queue`, and read by
    /// the app's messages once `core` runs.
    private var glance: TunnelGlance?
    /// Runs the profile of a Focus filter once the core routes.
    @MainActor private var focus: FocusFollower?
    /// Answers Safari's extension while the core routes. Used on `queue`.
    private var safari: WireListener?
    /// Safari's extension may ask: from the start of the routing to the stop.
    private var takesSafari = false
    /// Notifies about problems.
    private let problems = ProblemReporter()
    private var monitor: NWPathMonitor?
    private var fallback: [String] = []
    /// The real interface the core's sockets use ("en0", index).
    private var real: (name: String, index: Int)?
    /// What the core is told about the network: false while the device
    /// has none, so the tunnels do not try to connect; nil until the
    /// first report. Used on `queue`.
    private var online: Bool?
    private var started = false
    /// The system asked the tunnel to stop: nothing starts any more.
    /// Used on `queue`.
    private var stopped = false
    /// The system's block for the start, until it was called. Used on
    /// `queue` once the monitor runs.
    private var pendingStart: ((Error?) -> Void)?
    /// The core no longer routes (the tunnel stopped, or its start
    /// failed): the packet reader stops asking the system for packets.
    /// Read from the reader's thread, so behind a lock.
    private let halted = OSAllocatedUnfairLock(initialState: false)

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let proto = protocolConfiguration as? NETunnelProviderProtocol
        fallback = proto?.providerConfiguration?[SnakeShared.fallbackResolversKey] as? [String]
            ?? FallbackResolvers.standard
        let log = log
        TunnelGlance.nothingRuns()
        do {
            let core = try TunnelCore.open(directory: SnakeShared.coreDirectory()) { line in
                log.notice("\(line, privacy: .public)")
            }
            self.core = core
            glance = TunnelGlance(core: core)
        } catch {
            log.error("core: \(error.localizedDescription, privacy: .public)")
            problems.failed { completionHandler(error) }
            return
        }
        // The core needs the real network (which interface, which
        // resolvers) before it starts; the first path report brings it.
        pendingStart = completionHandler
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in self?.pathChanged(path) }
        monitor.start(queue: queue)
        // Without any network there is no report worth waiting for.
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in self?.begin() }
    }

    /// Runs on `queue` at every change of the network.
    private func pathChanged(_ path: Network.NWPath) {
        // A report already queued when the monitor was cancelled.
        guard !stopped else { return }
        // Nothing large is downloaded on a network that costs: that is told
        // before the core moves to it, and that it does not only afterwards.
        // Expensive is "such as Cellular or a Personal Hotspot", constrained
        // "an interface in Low Data Mode".
        // https://developer.apple.com/documentation/network/nwpath/isexpensive
        // https://developer.apple.com/documentation/network/nwpath/isconstrained
        // Mobile data counts in any case: the apps say that nothing large is
        // downloaded there.
        let metered = path.isExpensive || path.isConstrained || path.usesInterfaceType(.cellular)
        if metered { core?.setMetered(true) }
        // The tunnel's own interface is of type "other".
        let physical = path.availableInterfaces.first {
            $0.type == .wifi || $0.type == .cellular || $0.type == .wiredEthernet
        }
        guard let physical else {
            // No network at all only when the path cannot be used
            // either (Apple, NWPath.Status.unsatisfied: "The path is
            // not available for use."): a usable path over an interface
            // of another kind still counts as a network.
            // https://developer.apple.com/documentation/network/nwpath/status-swift.enum
            let none = path.status == .unsatisfied
            log.notice("network: \(none ? "none" : "no Wi-Fi, mobile or wired interface", privacy: .public)")
            tell(online: !none)
            if !none { core?.setMetered(metered) }
            return
        }
        let before = real
        real = (physical.name, physical.index)
        // Before the tunnel's settings are in place this is the
        // network's own list; afterwards it may only name the tunnel,
        // and the core then keeps what it has or uses the fallback.
        let resolvers = SystemResolvers.usable(system: SystemResolvers.read(), fallback: started ? [] : fallback)
        log.notice("network: \(physical.name, privacy: .public) resolvers \(resolvers.joined(separator: " "), privacy: .public)")
        if started, before?.name != physical.name || before?.index != physical.index {
            // Another network: its resolvers are unknown until the
            // system names them, so the fallback stands in.
            core?.setNetwork(name: physical.name, index: physical.index,
                             resolvers: resolvers.isEmpty ? fallback : resolvers)
        } else {
            core?.setNetwork(name: physical.name, index: physical.index, resolvers: resolvers)
        }
        // After the interface: the tunnels connect over the right one.
        tell(online: true)
        core?.setMetered(metered)
        begin()
    }

    /// Tells the core whether the device has a network: without one the
    /// tunnels stop trying to connect, and when it is back they connect
    /// at once. The core ignores what it already knows, and everything
    /// before it runs. On `queue`.
    private func tell(online: Bool) {
        let was = self.online
        self.online = online
        guard let core else { return }
        if online, was != true {
            // Back, or the first network after a start without one. The
            // core also clears "offline" by itself when the device wakes
            // up; a plain "online" then changes nothing for it, and the
            // tunnels that failed meanwhile would stay down. Told
            // "offline" first, it renews every tunnel and opens the
            // missing ones either way.
            core.setOnline(false)
        }
        core.setOnline(online)
    }

    /// Applies the interface settings and starts the core, once. On
    /// `queue`.
    private func begin() {
        guard !stopped, !started, pendingStart != nil, let core else { return }
        started = true
        followFocus(core) { [weak self] in
            // A stop meanwhile took the block and told the system.
            guard let self, !self.stopped else { return }
            self.route(core)
        }
    }

    private func route(_ core: TunnelCore) {
        setTunnelNetworkSettings(TunnelSettings.make()) { [weak self] error in
            // Back on `queue`: a stop may have come while the settings
            // were applied, and it must not find the core starting
            // beside it.
            self?.queue.async { [weak self] in
                // A stop took the block and told the system.
                guard let self, let done = self.pendingStart else { return }
                self.pendingStart = nil
                if let error {
                    self.log.error("settings: \(error.localizedDescription, privacy: .public)")
                    self.failed(error, done)
                    return
                }
                let flow = self.packetFlow
                do {
                    // One call per batch of the core (Apple: "The number of
                    // NSData objects in packets must be exactly equal to
                    // the number of NSNumber objects in protocols").
                    // https://developer.apple.com/documentation/networkextension/nepackettunnelflow/writepackets(_:withprotocols:)
                    try core.start { packets in
                        flow.writePackets(packets, withProtocols: packets.map { NSNumber(value: TunnelSettings.family(of: $0)) })
                    }
                } catch {
                    self.log.error("start: \(error.localizedDescription, privacy: .public)")
                    self.failed(error, done)
                    return
                }
                self.readPackets()
                // A new core takes it that there is a network.
                if self.online == false { core.setOnline(false) }
                self.problems.start(core)
                done(nil)
                self.glance?.start()
                self.listenToSafari(core)
            }
        }
    }

    /// Makes the socket that Safari's extension asks through (browser/safari),
    /// unless it still works. On `queue`.
    private func listenToSafari(_ core: TunnelCore) {
        takesSafari = true
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SnakeShared.appGroup),
              safari == nil || !BrowserLink.answers(in: folder) else { return }
        safari?.stop()
        let glance = glance
        safari = BrowserLink.listen(in: folder) { question in
            await withCheckedContinuation { done in
                // It can wait for the tunnels, as in handleAppMessage.
                DispatchQueue.global(qos: .userInitiated).async {
                    let reply = core.call(CoreRequest(method: "POST", path: BrowserLink.path, body: question))
                    done.resume(returning: BrowserLink.answer(status: reply.status, body: reply.body))
                    // It may have paused Snake.
                    if !BrowserLink.isReport(question) { glance?.changed() }
                }
            }
        }
        if safari == nil { log.error("Safari's extension cannot reach the tunnel: no socket") }
    }

    /// Runs the profile the Focus asks for before anything is routed: the
    /// core would first open every tunnel of the old one. Then keeps
    /// following it. `then` is called on `queue`, after a few seconds even
    /// when the settings could not be changed by then.
    private func followFocus(_ core: TunnelCore, then: @escaping () -> Void) {
        let log = log, queue = queue
        var called = false // on `queue`
        let go = {
            if !called {
                called = true
                then()
            }
        }
        queue.asyncAfter(deadline: .now() + 4, execute: go)
        Task { @MainActor in
            let focus = FocusFollower(core: InProcess(core), directory: SnakeShared.coreDirectory()) { line in
                log.error("the Focus filter: \(line, privacy: .private)")
            }
            self.focus = focus
            FocusWish.watch { [weak self, weak focus] in
                focus?.check()
                Task { @MainActor in
                    await focus?.settled()
                    // The widgets show the profile.
                    self?.glance?.changed()
                }
            }
            focus.check()
            await within(seconds: 3, late: ()) { await focus.settled() }
            queue.async(execute: go)
        }
    }

    private func leaveFocus() {
        Task { @MainActor in
            self.focus?.stop()
            self.focus = nil
        }
    }

    /// The start failed: nothing of it keeps running. Apple does not
    /// say that the system calls stopTunnel after a start that reported
    /// an error, so the extension ends its own work here: the network
    /// monitor stops (it would go on telling a core that never runs),
    /// no later report or the five-second step starts the core, and the
    /// core is told to stop in case any of it runs. On `queue`.
    /// https://developer.apple.com/documentation/networkextension/nepackettunnelprovider/starttunnel(options:completionhandler:)
    private func failed(_ error: Error, _ done: @escaping (Error?) -> Void) {
        stopped = true
        leaveFocus()
        halted.withLock { $0 = true }
        monitor?.cancel()
        monitor = nil
        glance?.stop()
        core?.stop()
        problems.failed { done(error) }
    }

    /// Hands the system's packets to the core. Apple: each call reads
    /// once, so it is called again after every delivery
    /// (NEPacketTunnelFlow.readPackets: "The caller should call this
    /// method after each completionHandler execution in order to
    /// continue to receive packets"). Once the core is stopped it is
    /// not called again, so the loop ends with the tunnel.
    /// https://developer.apple.com/documentation/networkextension/nepackettunnelflow/readpackets(completionhandler:)
    private func readPackets() {
        packetFlow.readPackets { [weak self] packets, _ in
            guard let self, let core = self.core, !self.halted.withLock({ $0 }) else { return }
            for p in packets { core.inject(p) }
            self.readPackets()
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        log.notice("stopping, reason \(reason.rawValue)")
        // On `queue`, in turn with the start's steps.
        queue.async { [self] in
            stopped = true
            leaveFocus()
            monitor?.cancel()
            monitor = nil
            // A start that still waits (for the network's first report,
            // its five seconds, or the interface settings) ends here:
            // the core must not start after the stop, and Apple wants
            // the start's block called "when the tunnel cannot be
            // started due to an error".
            // https://developer.apple.com/documentation/networkextension/nepackettunnelprovider/starttunnel(options:completionhandler:)
            if let waiting = pendingStart {
                pendingStart = nil
                waiting(StoppedBeforeStart())
            }
            // The packet reader ends with its next delivery. The core
            // stays referenced: the app's messages may still look at it
            // from other threads, and a stopped core ignores them.
            halted.withLock { $0 = true }
            takesSafari = false
            safari?.stop()
            safari = nil
            // The widgets first: the system may end the extension once
            // the core is stopped.
            glance?.stop()
            core?.stop()
            problems.stopped(reason) { completionHandler() }
        }
    }

    /// The app's calls of the core's API (status, configuration, activity).
    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)? = nil) {
        let glance = glance
        guard let core, let request = CoreRequest.decode(messageData) else {
            completionHandler?(CoreReply.failure(503, "The tunnel is not running.").encoded())
            return
        }
        // A save waits for the tunnels to start; it must not hold up
        // the extension's other work.
        DispatchQueue.global(qos: .userInitiated).async {
            let reply = core.call(request)
            completionHandler?(reply.encoded())
            if request.method != "GET" { glance?.changed() }
        }
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    /// The device woke up: every tunnel gets a new session at once.
    override func wake() {
        core?.woke()
        // A wish that was left while the device slept.
        Task { @MainActor in self.focus?.check() }
        // Waking has the core try the tunnels again; without a network
        // they go back to waiting for one.
        queue.async { [weak self] in
            guard let self else { return }
            // The system may have taken the socket back while it slept.
            if let core = self.core, self.takesSafari { self.listenToSafari(core) }
            guard self.online == false else { return }
            self.core?.setOnline(false)
        }
    }
}

/// The reason given to the system for a start that a stop overtook.
private struct StoppedBeforeStart: LocalizedError {
    var errorDescription: String? { "Snake was switched off before it had started." }
}
