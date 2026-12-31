import Foundation

// The routing core (Go, snake-core's package mobile) behind one Swift
// type. Built without Mobile.xcframework, TunnelCore.available is
// false and opening it fails with an explanation.

#if canImport(Mobile)
import Mobile
#endif

public enum CoreError: Error, LocalizedError {
    case missing
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .missing:
            return tr("This build of the app has no routing core. Build it with scripts/build-core.sh.")
        case .failed(let why):
            return why
        }
    }
}

#if canImport(Mobile)

/// The Go core. One per process: the tunnel extension routes with it,
/// the app uses it to read, check and save the configuration while the
/// VPN is off.
public final class TunnelCore: @unchecked Sendable {
    public static let available = true

    private let core: MobileCore
    private let host: Host
    private var zoneChanges: (any NSObjectProtocol)?

    private init(core: MobileCore, host: Host) {
        self.core = core
        self.host = host
        tellZone()
        zoneChanges = NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: nil) { [weak self] _ in
            self?.tellZone()
        }
    }

    deinit {
        if let zoneChanges { NotificationCenter.default.removeObserver(zoneChanges) }
    }

    /// The device's time zone, for rules that start by the clock: without it the
    /// core goes by UTC. The core keeps it in memory only, and it is not logged.
    /// Not NSTimeZone.system, whose value "is cached by the app".
    /// https://developer.apple.com/documentation/foundation/nstimezone/system
    private func tellZone() {
        let zone = TimeZone.autoupdatingCurrent
        core.setZone(zone.identifier, ahead: Int32(zone.secondsFromGMT()))
    }

    public static func open(directory: URL, log: @escaping @Sendable (String) -> Void) throws -> TunnelCore {
        let host = Host(log: log)
        var error: NSError?
        guard let core = MobileOpen(directory.path, host, &error) else {
            throw CoreError.failed(error?.localizedDescription ?? tr("The core could not be opened."))
        }
        return TunnelCore(core: core, host: host)
    }

    /// The core's version text.
    public static var version: String { MobileVersion() }

    public func call(_ request: CoreRequest) -> CoreReply {
        guard let r = core.call(request.method, path: request.path, body: request.body) else {
            return .failure(500, "The core did not answer.")
        }
        return CoreReply(status: r.status, body: r.body ?? Data())
    }

    /// Starts routing. sink receives the packets for the system, all
    /// the packets of one write of the core at a time, so they can go to
    /// NEPacketTunnelFlow.writePackets in one call.
    public func start(sink: @escaping @Sendable ([Data]) -> Void) throws {
        try core.startBatchFlow(Sink(sink))
    }

    public func inject(_ packet: Data) { core.inject(packet) }

    public func setNetwork(name: String, index: Int, resolvers: [String]) {
        core.setNetwork(name, ifIndex: index, resolvers: resolvers.joined(separator: ","))
    }

    /// The device lost its network (false) or has one again (true):
    /// offline, the tunnels stop trying to connect.
    public func setOnline(_ online: Bool) { core.setOnline(online) }

    /// Whether data costs on this network: nothing large is downloaded there
    /// to compare tunnels. True before setNetwork, false after it. Until it is
    /// told, the core takes it that it does.
    public func setMetered(_ metered: Bool) { core.setMetered(metered) }

    public func woke() {
        // It may have changed while the device slept.
        tellZone()
        core.woke()
    }
    public func stop() { core.stop() }

    /// What the core asks of the app. On the iPhone only the log is
    /// used: the core binds its sockets itself and iOS names no apps.
    private final class Host: NSObject, MobileHostProtocol, @unchecked Sendable {
        let write: @Sendable (String) -> Void

        init(log: @escaping @Sendable (String) -> Void) { write = log }

        func app(_ protocol: Int32, srcIP: String?, srcPort: Int32, dstIP: String?, dstPort: Int32) -> String { "" }
        func gateway() -> String { "" }
        func log(_ line: String?) { write(line ?? "") }
        func protect(_ fd: Int32) -> Bool { true }
        func resolvers() -> String { "" }
    }

    private final class Sink: NSObject, MobilePacketBatchSinkProtocol, @unchecked Sendable {
        let take: @Sendable ([Data]) -> Void

        init(_ take: @escaping @Sendable ([Data]) -> Void) { self.take = take }

        // The core's buffer is only valid during the call: split copies
        // each packet out of it.
        func packets(_ batch: Data?) {
            guard let batch else { return }
            let packets = PacketBatch.split(batch)
            if !packets.isEmpty { take(packets) }
        }
    }
}

#else

public final class TunnelCore: @unchecked Sendable {
    public static let available = false
    public static let version = "none"

    public static func open(directory: URL, log: @escaping @Sendable (String) -> Void) throws -> TunnelCore {
        throw CoreError.missing
    }

    public func call(_ request: CoreRequest) -> CoreReply { .failure(501, "no routing core") }
    public func start(sink: @escaping @Sendable ([Data]) -> Void) throws { throw CoreError.missing }
    public func inject(_ packet: Data) {}
    public func setNetwork(name: String, index: Int, resolvers: [String]) {}
    public func setOnline(_ online: Bool) {}
    public func setMetered(_ metered: Bool) {}
    public func woke() {}
    public func stop() {}
}

#endif

/// The app's own core, for the time the VPN is off: it reads, checks
/// and saves the configuration. Without the Go core the file is kept
/// by FileCore.
public enum LocalCore {
    public static func make(directory: URL) -> any CoreTransport {
        if TunnelCore.available, let core = try? TunnelCore.open(directory: directory, log: { _ in }) {
            return InProcess(core)
        }
        return FileCore(directory: directory)
    }
}

/// Calls a core in this process.
public struct InProcess: CoreTransport {
    let core: TunnelCore

    public init(_ core: TunnelCore) { self.core = core }

    public func call(_ request: CoreRequest, timeout: Int) async throws -> CoreReply {
        let core = core
        return await Task.detached { core.call(request) }.value
    }
}
