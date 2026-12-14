import AppIntents
import Foundation
import Observation
import SnakeMobile

enum AppTab: String, CaseIterable, Hashable {
    case overview, policies, tunnels, activity, settings
}

/// What the app shows: the core's state, read every two seconds, and
/// the configuration being edited. The same shape as the Mac app's
/// model; the core is reached through the tunnel extension while the
/// VPN is on and inside the app while it is off.
@MainActor
@Observable
final class AppModel {
    var tab: AppTab = .overview
    var status: HelperStatus?
    var config = ClientConfig()
    var records: [FlowRecord] = []
    /// Why the core cannot be reached.
    var problem: String?
    /// An error to show in an alert.
    var alert: String?
    /// The alert's title: "Could Not Save" for a refused configuration.
    var alertTitle = "Snake"

    /// Shows a refused configuration's reason.
    func couldNotSave(_ reason: String) {
        alertTitle = "Could Not Save"
        alert = reason
    }

    let helper: any HelperAPI
    let vpn: VPNController
    let demo: Bool

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var haveConfig = false

    init(helper: any HelperAPI, vpn: VPNController, demo: Bool) {
        self.helper = helper
        self.vpn = vpn
        self.demo = demo
    }

    /// SNAKE_DEMO=1 shows sample data; SNAKE_TAB opens a tab.
    static func make() -> AppModel {
        let env = ProcessInfo.processInfo.environment
        let demo = env["SNAKE_DEMO"] == "1"
        let vpn = VPNController()
        let helper: any HelperAPI = demo
            ? DemoHelper()
            : TransportHelper(transport: PhoneCore(vpn: vpn, local: LocalCore.make(directory: SnakeShared.coreDirectory())))
        let model = AppModel(helper: helper, vpn: vpn, demo: demo)
        if let tab = env["SNAKE_TAB"].flatMap(AppTab.init(rawValue:)) { model.tab = tab }
        return model
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            if self?.demo == false { await self?.vpn.load() }
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    func refresh() async {
        do {
            let s = try await helper.status()
            if !haveConfig {
                config = try await helper.config()
                haveConfig = true
                SnakeShortcuts.updateAppShortcutParameters()
            }
            let r = try await helper.records()
            if status != s { status = s }
            if records != r { records = r }
            problem = nil
        } catch {
            status = nil
            haveConfig = false
            problem = error.localizedDescription
        }
    }

    /// Sends a configuration to the core. Returns the core's complaint,
    /// or nil when it was saved and applied.
    func save(_ new: ClientConfig) async -> String? {
        do {
            status = try await helper.setConfig(new)
            config = new
            // Profile names in spoken Shortcuts phrases.
            SnakeShortcuts.updateAppShortcutParameters()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Saves and shows a complaint in an alert.
    func apply(_ new: ClientConfig) {
        Task {
            if let complaint = await save(new) { couldNotSave(complaint) }
        }
    }

    func checkHome() {
        Task {
            do {
                status = try await helper.checkHome()
            } catch {
                alert = error.localizedDescription
            }
        }
    }

    /// Pauses routing (0 minutes: until resumed): everything goes out
    /// directly, kill switches included; tunnels stay connected.
    func pause(minutes: Int) {
        Task {
            do {
                status = try await helper.pause(minutes: minutes)
            } catch {
                alert = error.localizedDescription
            }
        }
    }

    func resume() {
        Task {
            do {
                status = try await helper.resume()
            } catch {
                alert = error.localizedDescription
            }
        }
    }

    /// The VPN is on (in the demo: always).
    var routing: Bool { demo || vpn.isOn }

    func setRouting(_ on: Bool) {
        guard !demo else { return }
        Task {
            if on { await vpn.turnOn() } else { await vpn.turnOff() }
            // The core moves between the extension and the app.
            haveConfig = false
            await refresh()
        }
    }

    func tunnelName(_ id: String) -> String {
        config.tunnels.first { $0.id == id }?.label ?? id
    }
}

extension String {
    /// The core writes its reasons in lower case: as a sentence, with a
    /// capital first letter.
    var sentence: String { prefix(1).uppercased() + dropFirst() }
}
