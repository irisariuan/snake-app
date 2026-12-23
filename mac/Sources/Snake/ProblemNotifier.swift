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
        act(watch.look(at: status))
        askWhenItHelps(status)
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

    /// Asks for the permission once Snake routes something and the person
    /// is looking at it, so the question has a context.
    private func askWhenItHelps(_ status: HelperStatus?) {
        guard permission.state == .unknown || permission.state == .notAsked,
              let status, status.stopped != true, status.policies?.contains(where: { $0.state != "off" }) == true,
              NSApp.isActive, checked.map({ $0.duration(to: .now) > .seconds(10) }) ?? true else { return }
        checked = .now
        Task {
            await permission.read()
            if permission.state == .notAsked { await permission.ask() }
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
