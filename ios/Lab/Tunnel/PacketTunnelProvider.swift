import AppMatch
import Network
import NetworkExtension
import SnakeMobile
import os

/// The test app's tunnel: Snake's own routing core without any policy,
/// so every connection goes out directly, and an Observer that looks at
/// the packets on their way and at the filter's notes.
final class PacketTunnelProvider: NEPacketTunnelProvider, @unchecked Sendable {
    private let log = Logger(subsystem: Lab.tunnelID, category: "tunnel")
    private let queue = DispatchQueue(label: Lab.tunnelID)
    private let observer = Observer(resolvers: SystemResolvers.tunnel)
    private let halted = OSAllocatedUnfairLock(initialState: false)
    // Used on `queue`.
    private var core: TunnelCore?
    private var monitor: NWPathMonitor?
    private var pendingStart: ((Error?) -> Void)?
    private var started = false
    private var reader: LineReader?
    private var results: LineLog?
    private var watch: DispatchSourceFileSystemObject?
    private var timer: DispatchSourceTimer?

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        queue.async { [self] in
            do {
                guard let folder = Lab.folder, let notes = Lab.notes, let seen = Lab.seen,
                      let reader = LineReader(notes), let results = LineLog(seen) else { throw NoFolder() }
                self.reader = reader
                self.results = results
                let log = log
                core = try TunnelCore.open(directory: folder.appendingPathComponent("Core", isDirectory: true).made()) { line in
                    log.notice("\(line, privacy: .public)")
                }
            } catch {
                completionHandler(error)
                return
            }
            pendingStart = completionHandler
            let monitor = NWPathMonitor()
            self.monitor = monitor
            monitor.pathUpdateHandler = { [weak self] in self?.pathChanged($0) }
            monitor.start(queue: queue)
        }
    }

    /// The core sends through the real interface. On `queue`.
    private func pathChanged(_ path: Network.NWPath) {
        guard let real = path.availableInterfaces.first(where: {
            $0.type == .wifi || $0.type == .cellular || $0.type == .wiredEthernet
        }) else { return }
        // Once the tunnel is up the system may only name the tunnel's
        // own resolvers; the well-known ones stand in then.
        let resolvers = SystemResolvers.usable(system: SystemResolvers.read(), fallback: FallbackResolvers.standard)
        core?.setNetwork(name: real.name, index: real.index, resolvers: resolvers)
        core?.setOnline(true)
        begin()
    }

    /// On `queue`, once.
    private func begin() {
        guard !started, pendingStart != nil else { return }
        started = true
        setTunnelNetworkSettings(TunnelSettings.make()) { [weak self] error in
            self?.queue.async {
                guard let self, let done = self.pendingStart, let core = self.core else { return }
                self.pendingStart = nil
                do {
                    if let error { throw error }
                    let flow = self.packetFlow, observer = self.observer
                    try core.start { packets in
                        for p in packets { observer.incoming(p) }
                        flow.writePackets(packets, withProtocols: packets.map { NSNumber(value: TunnelSettings.family(of: $0)) })
                    }
                } catch {
                    self.log.error("start: \(error.localizedDescription, privacy: .public)")
                    self.end()
                    done(error)
                    return
                }
                self.follow()
                self.readPackets(core)
                done(nil)
            }
        }
    }

    private func readPackets(_ core: TunnelCore) {
        packetFlow.readPackets { [weak self] packets, _ in
            guard let self, !self.halted.withLock({ $0 }) else { return }
            let now = labNow()
            for p in packets {
                self.observer.outgoing(p, at: now)
                core.inject(p)
            }
            self.readPackets(core)
        }
    }

    /// Reads the notes as soon as the helper adds one: the time a note
    /// is known here counts, not the time it was written. On `queue`.
    private func follow() {
        guard let reader else { return }
        let watch = DispatchSource.makeFileSystemObjectSource(fileDescriptor: reader.fd, eventMask: [.write, .extend], queue: queue)
        watch.setEventHandler { [weak self] in self?.readNotes() }
        // The source uses the reader's file until it is cancelled.
        watch.setCancelHandler { withExtendedLifetime(reader) {} }
        watch.resume()
        self.watch = watch
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            // Also reads: a change the system did not tell about.
            self?.readNotes()
            self?.save(all: false)
        }
        timer.resume()
        self.timer = timer
    }

    private func readNotes() {
        for note in reader?.more(AppNote.self) ?? [] { observer.add(note, at: labNow()) }
    }

    private func save(all: Bool) {
        for s in observer.finished(at: labNow(), all: all) { results?.add(s) }
    }

    /// On `queue`.
    private func end() {
        halted.withLock { $0 = true }
        monitor?.cancel()
        monitor = nil
        watch?.cancel()
        watch = nil
        timer?.cancel()
        timer = nil
        core?.stop()
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        queue.async { [self] in
            if let waiting = pendingStart {
                pendingStart = nil
                waiting(CancellationError())
            }
            readNotes()
            save(all: true)
            end()
            completionHandler()
        }
    }

    override func sleep(completionHandler: @escaping () -> Void) { completionHandler() }
    override func wake() { queue.async { [self] in core?.woke() } }
}

private struct NoFolder: LocalizedError {
    var errorDescription: String? { "The app group's folder is missing: check the App Groups capability of all four targets." }
}

private extension URL {
    func made() throws -> URL {
        try FileManager.default.createDirectory(at: self, withIntermediateDirectories: true)
        return self
    }
}
