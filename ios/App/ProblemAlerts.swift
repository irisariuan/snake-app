import SnakeMobile
import SwiftUI
import UserNotifications

/// The app's part of the notifications about problems: the permission,
/// the words and the switch. The tunnel extension sends them.
@MainActor
final class ProblemAlerts: NSObject, UNUserNotificationCenterDelegate {
    let permission = NoticePermission()
    private let reports = ProblemReports()
    private weak var model: AppModel?

    /// Before the app has finished launching (Apple,
    /// UNUserNotificationCenter.delegate).
    func start(_ model: AppModel) {
        self.model = model
        UNUserNotificationCenter.current().delegate = self
        reports.writeWords()
    }

    var isOn: Bool { reports.isOn }

    func turn(_ on: Bool) {
        reports.isOn = on
        if on { Task { await permission.ask(); told() } } else { ProblemNotice.withdraw() }
    }

    /// The app came to the front: the permission may have changed in Settings.
    func read() async {
        await permission.read()
        told()
    }

    /// Asks for the permission once Snake is on with a policy, so the
    /// question has a context.
    func askWhenItHelps(_ config: ClientConfig) {
        guard isOn, permission.state == .notAsked, !config.policies.isEmpty else { return }
        Task { await permission.ask(); told() }
    }

    /// The person switched Snake off, or saw why it does not start.
    func seen() {
        guard reports.stopTold else { return }
        reports.stopTold = false
        ProblemNotice.withdraw()
    }

    private func told() {
        guard permission.state != .unknown else { return }
        reports.isAllowed = permission.state == .allowed
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { model?.tab = .overview }
    }
}

/// The switch on the Settings page.
struct ProblemAlertsSection: View {
    @Environment(\.openURL) private var openURL
    let alerts: ProblemAlerts
    @State private var on = true

    var body: some View {
        Section {
            Toggle("Notify About Problems", isOn: Binding(get: { on }, set: { on = $0; alerts.turn($0) }))
            if on, alerts.permission.state == .denied {
                Button("Allow Notifications in Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
            }
        } header: {
            Text("Notifications")
        } footer: {
            Text("When a tunnel stays down, when traffic goes out directly or is blocked because of that, and when Snake stops by itself. Notifications name no tunnels, sites or addresses.")
        }
        .onAppear { on = alerts.isOn }
    }
}
