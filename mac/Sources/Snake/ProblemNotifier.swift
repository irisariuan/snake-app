import AppKit
import SnakeKit
import UserNotifications

/// The Mac app's notification about problems. The app does it, not the
/// helper: a daemon has no notifications of its own. With the app quit
/// Snake routes nothing, so there is nothing to tell either.
@MainActor
final class ProblemNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let key = "notifyAboutProblems"
    private static let watchKey = "problemWatch"

    /// nil without an app bundle (`swift run`), where the system's
    /// notification center cannot be used.
    static let shared: ProblemNotifier? =
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" ? ProblemNotifier() : nil

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    let permission = NoticePermission()
    private var watch: ProblemWatch
    /// The helper answered in this run of the app, and was not removed since.
    private var helperSeen = false
    private var checked: ContinuousClock.Instant?

    private override init() {
        watch = UserDefaults.standard.data(forKey: Self.watchKey)
            .flatMap { try? JSONDecoder().decode(ProblemWatch.self, from: $0) } ?? ProblemWatch()
        super.init()
    }

    /// Before the app has finished launching (Apple,
    /// UNUserNotificationCenter.delegate).
    func start() { UNUserNotificationCenter.current().delegate = self }

    /// A reading of the helper (nil: it does not run).
    func look(at status: HelperStatus?) {
        guard Self.isOn else { return }
        if status != nil { helperSeen = true } else if !helperSeen { return }
        switch permission.state {
        case .allowed: act(watch.look(at: status))
        // What was told before the app was opened again stays for now.
        case .unknown: break
        // Not told now, so it counts from the start once it can be.
        case .notAsked, .denied: _ = watch.forget()
        }
        checkPermission(status)
    }

    /// The person removes the helper, quits Snake or turns the setting off.
    func stop() {
        helperSeen = false
        act(watch.forget())
    }

    private func act(_ step: ProblemWatch.Step?) {
        guard let step else { return }
        ProblemNotice.act(step)
        UserDefaults.standard.set(try? JSONEncoder().encode(watch), forKey: Self.watchKey)
    }

    /// Reads the permission until it is there: it can also be given in
    /// System Settings. Asks for it once Snake routes something and the
    /// person is looking at it, so the question has a context.
    private func checkPermission(_ status: HelperStatus?) {
        guard permission.state != .allowed,
              checked.map({ $0.duration(to: .now) > .seconds(10) }) ?? true else { return }
        checked = .now
        let routes = status.map { $0.stopped != true && $0.policies?.contains { $0.state != "off" } == true } ?? false
        Task {
            await permission.read()
            if permission.state == .notAsked, routes, NSApp.isActive { await permission.ask() }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    /// Clicked: the Overview, in a window when none is open.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run {
            AppModel.current?.page = .overview
            AppDelegate.showWindow()
        }
    }
}
