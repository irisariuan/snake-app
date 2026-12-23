import AppMatch
import Network
import NetworkExtension
import Observation
import UIKit

/// Switches the filter and the tunnel on and off, makes test
/// connections and reads the results.
@MainActor @Observable
final class LabModel {
    private(set) var running = false
    private(set) var busy = false
    private(set) var message = ""
    private(set) var report = Report(notes: [], seen: [], ownApp: Lab.appID)
    var mode = LabMode.askAtData

    /// A public site many devices open; both the app and Safari ask it.
    static let site = "www.apple.com"

    private var notes: [AppNote] = []
    private var seen: [Seen] = []
    private var noteReader: LineReader?
    private var seenReader: LineReader?
    private var probes: [NWConnection] = []

    var text: String { report.text(title: "Snake Lab, \(mode.title), iOS \(UIDevice.current.systemVersion)") }

    func load() async {
        openFiles()
        do {
            let filter = NEFilterManager.shared()
            try await filter.loadFromPreferences()
            if let name = filter.providerConfiguration?.vendorConfiguration?[Lab.modeKey] as? String, let m = LabMode(rawValue: name) { mode = m }
            running = try await tunnel()?.connection.status == .connected && filter.isEnabled
        } catch {
            message = error.localizedDescription
        }
    }

    func start() async {
        await work {
            Lab.clear()
            self.openFiles()
            let filter = NEFilterManager.shared()
            try await filter.loadFromPreferences()
            let c = NEFilterProviderConfiguration()
            c.filterSockets = true
            c.filterBrowsers = true
            c.vendorConfiguration = [Lab.modeKey: self.mode.rawValue]
            filter.providerConfiguration = c
            filter.localizedDescription = "Snake Lab"
            filter.isEnabled = true
            try await filter.saveToPreferences()

            let m = try await self.tunnel() ?? NETunnelProviderManager()
            let p = NETunnelProviderProtocol()
            p.providerBundleIdentifier = Lab.tunnelID
            p.serverAddress = "Snake Lab"
            m.protocolConfiguration = p
            m.localizedDescription = "Snake Lab"
            m.isEnabled = true
            try await m.saveToPreferences()
            // Apple's own rule: a saved configuration is loaded again
            // before it is used.
            try await m.loadFromPreferences()
            try m.connection.startVPNTunnel()
            for _ in 0..<40 {
                try await Task.sleep(for: .milliseconds(250))
                if m.connection.status == .connected { break }
                if m.connection.status == .disconnected { break }
            }
            guard m.connection.status == .connected else {
                do { try await m.connection.fetchLastDisconnectError() } catch {
                    throw Failed("The tunnel did not start: \(error.localizedDescription)")
                }
                throw Failed("The tunnel did not start.")
            }
            self.running = true
        }
        // Never leave a filter behind without the tunnel.
        if !running {
            let why = message
            await stop()
            message = why
        }
    }

    func stop() async {
        await work {
            self.probes.forEach { $0.cancel() }
            self.probes = []
            let m = try? await self.tunnel()
            m?.connection.stopVPNTunnel()
            self.running = false
            let filter = NEFilterManager.shared()
            try await filter.loadFromPreferences()
            if filter.isEnabled {
                filter.isEnabled = false
                try await filter.saveToPreferences()
            }
            // The tunnel writes its last results while it stops.
            for _ in 0..<20 where m?.connection.status != .disconnected { try await Task.sleep(for: .milliseconds(250)) }
        }
        refresh()
    }

    /// Takes both configurations off the iPhone.
    func remove() async {
        await stop()
        await work {
            try await self.tunnel()?.removeFromPreferences()
            let filter = NEFilterManager.shared()
            try await filter.loadFromPreferences()
            if filter.providerConfiguration != nil { try await filter.removeFromPreferences() }
            self.message = "Removed. You can delete the app now."
        }
    }

    /// Opens 20 connections one after the other and writes down the
    /// local port of each, the truth the matching is checked against.
    /// Safari opens the same site meanwhile, the hard case: two apps,
    /// one address.
    func burst(withSafari: Bool) async {
        guard let url = Lab.notes, let log = LineLog(url) else { return }
        var id = UIBackgroundTaskIdentifier.invalid
        id = UIApplication.shared.beginBackgroundTask {
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
        for i in 0..<20 {
            if i == 3, withSafari { await UIApplication.shared.open(URL(string: "https://\(Self.site)/")!) }
            let c = NWConnection(host: .init(Self.site), port: .https, using: .tls)
            c.stateUpdateHandler = { [weak c] state in
                guard case .ready = state, case .hostPort(_, let port)? = c?.currentPath?.localEndpoint else { return }
                log.add(AppNote(time: labNow(), stage: .truth, app: Lab.appID, proto: Proto.tcp, localPort: port.rawValue))
            }
            c.start(queue: .global())
            probes.append(c)
            try? await Task.sleep(for: .milliseconds(150))
        }
        try? await Task.sleep(for: .seconds(3))
        probes.forEach { $0.cancel() }
        probes = []
        if id != .invalid { UIApplication.shared.endBackgroundTask(id) }
    }

    func refresh() {
        let n = noteReader?.more(AppNote.self) ?? [], s = seenReader?.more(Seen.self) ?? []
        guard !n.isEmpty || !s.isEmpty else { return }
        notes += n
        seen += s
        report = Report(notes: notes, seen: seen, ownApp: Lab.appID)
    }

    private func openFiles() {
        notes = []
        seen = []
        report = Report(notes: [], seen: [], ownApp: Lab.appID)
        noteReader = Lab.notes.flatMap(LineReader.init)
        seenReader = Lab.seen.flatMap(LineReader.init)
        if noteReader == nil { message = "The app group's folder is missing: check the App Groups capability." }
        refresh()
    }

    private func tunnel() async throws -> NETunnelProviderManager? {
        try await NETunnelProviderManager.loadAllFromPreferences().first
    }

    private func work(_ body: () async throws -> Void) async {
        busy = true
        message = ""
        do { try await body() } catch { message = error.localizedDescription }
        busy = false
    }

    private struct Failed: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }
}

extension LabMode {
    var title: String {
        switch self {
        case .report: "Tell and Go On"
        case .askAtOpen: "Wait at Opening"
        case .askAtData: "Wait at First Data"
        }
    }
}
