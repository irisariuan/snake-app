import ActivityKit
import BackgroundTasks
import Foundation

/// Starts, corrects and ends the countdown shown outside the app while
/// Snake is paused (a Live Activity; drawn in Widgets/).
///
/// The app calls `follow` whenever it learns the state. While the app
/// does not run nobody can end the countdown, so for that time:
/// - at the pause's end the system itself marks it as out of date, and
///   it then says that the pause is over;
/// - iOS is asked to start the app in the background around that time
///   (it picks the moment), which takes the countdown away.
/// Not covered: the VPN switched off or restarted in the Settings app
/// during a pause while Snake's app does not run. The countdown then
/// goes on until one of the two above, or until the app is opened.
///
/// https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities
@MainActor
final class PauseCountdown {
    enum Pause: Equatable {
        /// Paused; nil: until resumed.
        case running(until: Date?)
        case none
        /// The core did not say: what is shown stays.
        case unknown
    }

    static let refreshTask = "com.ariuan.snake.pause-ended"
    /// Apple: a Live Activity "can be active for up to eight hours".
    private static let longest: TimeInterval = 8 * 3600
    private static let key = "pauseCountdown"

    private typealias Shown = Activity<PauseAttributes>

    /// Ended by us, but perhaps still in the system's list.
    private var ending: Set<String> = []
    /// Updates and ends run one after another.
    private var work: Task<Void, Never>?

    /// The pause a countdown was started for, kept across launches: when
    /// it is gone although the pause goes on, the person took it away,
    /// and it does not come back for the same pause. 0: a pause without
    /// an end.
    private var startedFor: Double? {
        get { UserDefaults.standard.object(forKey: Self.key) as? Double }
        set { UserDefaults.standard.set(newValue, forKey: Self.key) }
    }

    func follow(_ pause: Pause) {
        switch pause {
        case .unknown:
            return
        case .none:
            end()
        case .running(let until):
            if let until, until <= .now { return end() }
            show(until)
        }
    }

    /// The person asks for a pause: its countdown shows, also when they
    /// took away the one of an earlier pause that looks the same.
    func newPause() { startedFor = nil }

    /// Waits until the updates and ends asked for so far are through (an
    /// app in the background may be stopped right after).
    func settled() async { await work?.value }

    private func show(_ until: Date?) {
        let content = ActivityContent(
            state: PauseAttributes.ContentState(until: until),
            staleDate: min(until ?? .distantFuture, .now + Self.longest))
        let running = Shown.activities.filter {
            !ending.contains($0.id) && ($0.activityState == .active || $0.activityState == .stale)
        }
        if let first = running.first {
            for extra in running.dropFirst() { end(extra) }
            if Self.same(first.content.state.until, until, within: 1) {
                if startedFor == nil { startedFor = until?.timeIntervalSince1970 ?? 0 }
                return
            }
            startedFor = until?.timeIntervalSince1970 ?? 0
            wake(at: until)
            then { await first.update(content) }
            return
        }
        // The core's own end of the pause comes a moment after the
        // app's guess, so nearly the same end is the same pause.
        if let startedFor, Self.same(startedFor == 0 ? nil : Date(timeIntervalSince1970: startedFor), until, within: 30) { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            _ = try Shown.request(attributes: PauseAttributes(began: .now), content: content)
            startedFor = until?.timeIntervalSince1970 ?? 0
            wake(at: until)
        } catch {
            // Refused, for example while the app is in the background:
            // the next look at the state tries again.
        }
    }

    private func end() {
        if startedFor != nil {
            startedFor = nil
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTask)
        }
        for a in Shown.activities where !ending.contains(a.id) && a.activityState != .dismissed { end(a) }
    }

    private func end(_ a: Shown) {
        ending.insert(a.id)
        then { await a.end(nil, dismissalPolicy: .immediate) }
    }

    private func then(_ step: @escaping @MainActor () async -> Void) {
        let before = work
        work = Task {
            await before?.value
            await step()
        }
    }

    private func wake(at until: Date?) {
        guard let until else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
        request.earliestBeginDate = until + 2
        // Refused where background refresh is off: the countdown still
        // says by itself that the pause is over.
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func same(_ a: Date?, _ b: Date?, within seconds: TimeInterval) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return abs(a.timeIntervalSince(b)) <= seconds
    }
}
