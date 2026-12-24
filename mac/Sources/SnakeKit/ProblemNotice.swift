import Foundation
import Observation
import UserNotifications

/// The words of the notification about problems. No names, sites or
/// addresses: it can show on the Lock Screen.
public struct ProblemWords: Codable, Equatable, Sendable {
    public var title: String
    public var text: String

    public init(title: String, text: String) {
        self.title = title
        self.text = text
    }

    public init(_ kinds: Set<ProblemWatch.Kind>) {
        if kinds.contains(.stopped) {
            self.init(title: tr("Snake Has Stopped"),
                      text: tr("Its helper is not running, so your policies and tunnels do not work."))
        } else if kinds.contains(.direct), kinds.contains(.blocked) {
            self.init(title: tr("Tunnels Are Not Working"),
                      text: tr("Some policies cannot use their tunnel or router. Part of their traffic goes out directly, and part does not get through."))
        } else if kinds.contains(.direct) {
            self.init(title: tr("Traffic Goes Out Directly"),
                      text: tr("Some policies cannot use their tunnel or router. Until it works again, their traffic is not tunnelled."))
        } else if kinds.contains(.blocked) {
            self.init(title: tr("Traffic Does Not Get Through"),
                      text: tr("Some policies cannot use their tunnel or router. Until it works again, their traffic is stopped."))
        } else if kinds.contains(.extension) {
            self.init(title: tr("An Extension Is Paused"),
                      text: tr("It failed three times in a row. Snake tries it again after a minute. The Extensions page says why."))
        } else {
            self.init(title: tr("A Tunnel Is Down"), text: tr("Another tunnel carries its traffic for now."))
        }
    }
}

/// The one notification about problems. A newer one takes the place of
/// the older ("If you use the same identifier when scheduling a new
/// notification, the system removes the previously scheduled notification
/// with that identifier and replaces it with the new one").
/// https://developer.apple.com/documentation/usernotifications/unnotificationrequest/identifier
///
/// Only for a program in an app's bundle, and in an extension only once
/// the app was allowed to notify.
public enum ProblemNotice {
    static let id = "problem"

    /// quietly: no sound and no banner, for changed words. after: shown
    /// only then, unless it is withdrawn before.
    public static func post(_ words: ProblemWords, quietly: Bool = false, after: TimeInterval? = nil,
                            done: @escaping @Sendable () -> Void = {}) {
        let content = UNMutableNotificationContent()
        content.title = words.title
        content.body = words.text
        content.interruptionLevel = quietly ? .passive : .active
        if !quietly { content.sound = .default }
        let trigger = after.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request) { _ in done() }
    }

    public static func withdraw() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }

    /// Does what the watch says, with `words` for the problems.
    public static func act(_ step: ProblemWatch.Step, words: (Set<ProblemWatch.Kind>) -> ProblemWords = { ProblemWords($0) }) {
        switch step {
        case .tell(let kinds): post(words(kinds))
        case .update(let kinds): post(words(kinds), quietly: true)
        case .withdraw: withdraw()
        }
    }
}

/// Whether the system lets the app notify.
@MainActor
@Observable
public final class NoticePermission {
    public enum State: Sendable { case unknown, notAsked, allowed, denied }

    public private(set) var state = State.unknown
    @ObservationIgnored private var asking = false
    @ObservationIgnored private var asked = false

    public init() {}

    /// Reads it: the person can change it in the system's settings at any time.
    public func read() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let new: State
        switch settings.authorizationStatus {
        // Refused without a question (an app the system does not know): not asked again and again.
        case .notDetermined: new = asked ? .denied : .notAsked
        case .denied: new = .denied
        default: new = .allowed
        }
        if state != new { state = new }
    }

    /// Asks the person, once: the system shows the question only the first time.
    public func ask() async {
        guard !asking else { return }
        asking = true
        defer { asking = false }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        asked = true
        await read()
    }
}
