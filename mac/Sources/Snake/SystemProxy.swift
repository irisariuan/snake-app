import Foundation
import NetworkExtension
import Observation
import SnakeKit
import SwiftUI
import SystemExtensions

/// Turning macOS's network extension on and off: the system extension
/// inside the app (mac/Extension), and the transparent proxy
/// configuration that runs it.
///
/// Only a build signed with a paid Apple developer team has it (see
/// scripts/bundle.sh); others work with the helper's virtual interface
/// alone, as this one does while it is off.
@MainActor
@Observable
final class SystemProxy: NSObject {
    nonisolated static let identifier = "com.ariuan.snake.proxy"

    static let shared: SystemProxy? = {
        let inside = Bundle.main.bundleURL.appending(path: "Contents/Library/SystemExtensions/\(identifier).systemextension")
        return FileManager.default.fileExists(atPath: inside.path(percentEncoded: false)) ? SystemProxy() : nil
    }()

    enum State: Equatable {
        case off
        case turningOn
        /// macOS waits for the person's word in System Settings.
        case needsApproval
        case on
    }

    private(set) var state = State.off
    /// Why the last change did not work.
    private(set) var problem: String?

    /// What the person last chose here. Answers of the system are acted
    /// on for this, not for what was chosen when it was asked.
    @ObservationIgnored private var wanted = false
    @ObservationIgnored private var manager: NETransparentProxyManager?
    /// The request on its way (one at a time), and whether it waits for
    /// the person's approval.
    @ObservationIgnored private var request: OSSystemExtensionRequest?
    @ObservationIgnored private var unapproved = false
    /// It was started, so that it stops is news.
    @ObservationIgnored private var started = false
    @ObservationIgnored private var restarted = Date.distantPast
    @ObservationIgnored private var watch: NSObjectProtocol?

    /// Was it on? Then it is started again, and replaced when the app
    /// brought a newer one.
    func appOpened() {
        Task {
            guard let saved = try? await Self.saved(), saved.isEnabled, !wanted else { return }
            wanted = true
            state = .turningOn
            follow(saved)
            activate()
        }
    }

    func set(on: Bool) {
        guard on != wanted else { return }
        wanted = on
        started = false
        restarted = .distantPast
        problem = nil
        if on {
            state = .turningOn
            activate()
        } else {
            state = .off
            Task { await turnOff() }
        }
    }

    private static func saved() async throws -> NETransparentProxyManager? {
        try await NETransparentProxyManager.loadAllFromPreferences().first {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == identifier
        }
    }

    private func activate() {
        // One is still waiting, from before it was turned off again.
        guard request == nil else {
            state = unapproved ? .needsApproval : .turningOn
            return
        }
        let r = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: Self.identifier, queue: .main)
        r.delegate = self
        request = r
        OSSystemExtensionManager.shared.submitRequest(r)
    }

    /// The extension is there: its configuration is saved and started.
    private func configure() async {
        do {
            let m = try await Self.saved() ?? NETransparentProxyManager()
            guard wanted else { return }
            let proto = NETunnelProviderProtocol()
            proto.providerBundleIdentifier = Self.identifier
            // Shown by the system; the extension connects to no server.
            proto.serverAddress = "Snake on this Mac"
            m.protocolConfiguration = proto
            m.localizedDescription = "Snake"
            m.isEnabled = true
            try await m.saveToPreferences()
            // The saved configuration is only usable once it is read back.
            try await m.loadFromPreferences()
            guard wanted else { return await turnOff() }
            follow(m)
            started = true
            if m.connection.status != .connected { try m.connection.startVPNTunnel() }
            show()
        } catch {
            failed(tr("macOS did not start it: \(error.localizedDescription)"))
        }
    }

    private func turnOff() async {
        var found: NETransparentProxyManager?
        do {
            found = try await Self.saved()
            guard let m = found, !wanted else { return }
            m.isEnabled = false
            try await m.saveToPreferences()
            // Turned on again meanwhile: that saves it as on after this.
            guard !wanted else { return }
            m.connection.stopVPNTunnel()
        } catch {
            guard !wanted else { return }
            problem = tr("It could not be turned off: \(error.localizedDescription) You can also turn it off in System Settings, under Network > VPN & Filters.")
            // The switch shows what is: still on, if it runs.
            guard let m = found, m.connection.status == .connected else { return }
            wanted = true
            started = true
            follow(m)
        }
    }

    /// configured: this copy of the app had its configuration saved.
    private func failed(_ why: String, configured: Bool = true) {
        guard wanted else { return }
        wanted = false
        started = false
        state = .off
        problem = why
        // Not left half on: it would start with the app again. But when
        // not even the extension was accepted, a configuration that is
        // there belongs to another copy of the app, and works.
        if configured { Task { await turnOff() } }
    }

    private func follow(_ m: NETransparentProxyManager) {
        if let watch { NotificationCenter.default.removeObserver(watch) }
        manager = m
        watch = NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange, object: m.connection, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.show()
                self?.startAgain()
            }
        }
        show()
    }

    /// It stopped by itself: once more, unless that was just tried.
    private func startAgain() {
        guard wanted, started, let manager else { return }
        // "Doesn't exist in the preferences or isn't enabled."
        if manager.connection.status == .invalid { return failed(tr("It was turned off in System Settings.")) }
        guard manager.connection.status == .disconnected else { return }
        guard restarted.timeIntervalSinceNow < -60 else {
            return failed(tr("It stopped by itself. Connections go through the helper as before."))
        }
        restarted = Date()
        do {
            try manager.connection.startVPNTunnel()
        } catch {
            failed(tr("It was stopped: \(error.localizedDescription)"))
        }
    }

    private func show() {
        guard wanted, state != .needsApproval, let manager else { return }
        switch manager.connection.status {
        case .connected: state = .on
        case .connecting, .reasserting: state = .turningOn
        default: if state == .on { state = .turningOn }
        }
    }
}

extension SystemProxy: OSSystemExtensionRequestDelegate {
    // The requests name the main queue.
    nonisolated func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties,
                             withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        MainActor.assumeIsolated {
            unapproved = true
            if wanted { state = .needsApproval }
        }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        MainActor.assumeIsolated {
            self.request = nil
            unapproved = false
            guard wanted else { return }
            if result == .willCompleteAfterReboot {
                state = .turningOn
                problem = tr("macOS finishes this when the Mac restarts.")
                return
            }
            state = .turningOn
            Task { await configure() }
        }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        let why = Self.explain(error)
        MainActor.assumeIsolated {
            self.request = nil
            unapproved = false
            failed(why, configured: false)
        }
    }

    private nonisolated static func explain(_ error: Error) -> String {
        switch (error as? OSSystemExtensionError)?.code {
        case .unsupportedParentBundleLocation:
            return tr("Move Snake to the Applications folder first: macOS loads extensions only from apps there.")
        case .missingEntitlement, .codeSignatureInvalid, .validationFailed:
            return tr("macOS did not accept this app's signature for an extension. Build it with your Apple developer team (scripts/bundle.sh with TEAM). (\(error.localizedDescription))")
        case .forbiddenBySystemPolicy:
            return tr("This Mac's settings do not allow this extension.")
        default:
            return tr("macOS did not install it: \(error.localizedDescription)")
        }
    }
}

/// The Helper page's section for it.
struct SystemProxySection: View {
    @Environment(AppModel.self) private var model
    let proxy: SystemProxy

    var body: some View {
        Section {
            Toggle("Use macOS’s Network Extension", isOn: Binding(
                get: { proxy.state != .off },
                set: { proxy.set(on: $0) }))
            if proxy.state != .off {
                LabeledContent("Status", value: status)
            }
            if proxy.state == .on {
                if let n = model.status?.stats.fromExtension {
                    LabeledContent("Connections Through It", value: n.formatted())
                } else if model.status != nil {
                    Text("The helper that is running is older and does not use it. Update the helper above.")
                        .foregroundStyle(.secondary)
                }
            }
            if let problem = proxy.problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Network Extension (Experimental)")
        } footer: {
            Text("macOS then tells Snake which app opened a connection and for which site, so per-app and site policies match more exactly. It works beside the helper: whatever it does not take goes through the helper as before, under the same policies. macOS asks for your permission the first time.")
        }
    }

    private var status: String {
        switch proxy.state {
        case .off: return tr("Off")
        case .turningOn: return tr("Turning On…")
        case .needsApproval: return tr("Allow Snake in System Settings, under General > Login Items & Extensions > Network Extensions")
        case .on: return tr("On")
        }
    }
}
