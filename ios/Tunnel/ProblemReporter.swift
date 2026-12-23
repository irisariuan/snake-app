import Foundation
import NetworkExtension
import SnakeMobile

/// Notifies about problems while Snake is on, also with the app closed.
/// The extension may: UNUserNotificationCenter is "the central object for
/// managing notification-related activities for your app or app extension".
/// https://developer.apple.com/documentation/usernotifications/unusernotificationcenter
final class ProblemReporter: @unchecked Sendable {
    /// Everything runs here: a status is asked in process, but may wait
    /// for the core's lock.
    private let queue = DispatchQueue(label: "com.ariuan.snake.problems", qos: .utility)
    private let reports = ProblemReports()
    private var watch = ProblemWatch()
    private var timer: DispatchSourceTimer?

    /// Snake routes: whatever was told before is over, and the core is
    /// looked at twice a minute. (A plain timer does not wake the device.)
    func start(_ core: TunnelCore) {
        queue.async { [self] in
            watch = reports.watch
            // The words of the last run; whether it still holds shows again.
            let old = watch.forget()
            if reports.isAllowed, old != nil || reports.stopTold { ProblemNotice.withdraw() }
            reports.stopTold = false
            reports.watch = watch
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 30, repeating: 30, leeway: .seconds(5))
            timer.setEventHandler { [weak self] in self?.look(core) }
            timer.activate()
            self.timer = timer
        }
    }

    private func look(_ core: TunnelCore) {
        guard reports.isOn, reports.isAllowed else {
            // Switched off: the app took the notification away.
            _ = watch.forget()
            return
        }
        let reply = core.call(CoreRequest(method: "GET", path: "/v1/status"))
        guard reply.status == 200, let status = try? GoTime.decoder().decode(HelperStatus.self, from: reply.body),
              let step = watch.look(at: status) else { return }
        ProblemNotice.act(step, words: reports.words)
        reports.watch = watch
    }

    /// The VPN stopped. By itself: told, unless it is on again within two
    /// minutes ("Keep Snake On" has the system start it again). Otherwise
    /// what was told is over. `done` runs once the system has it.
    func stopped(_ reason: NEProviderStopReason, done: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            end()
            if Self.byItself(reason) { return tellOff(done) }
            if watch.forget() != nil {
                ProblemNotice.withdraw()
                reports.watch = watch
            }
            done()
        }
    }

    /// The VPN could not start.
    func failed(done: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            end()
            tellOff(done)
        }
    }

    private func end() {
        timer?.cancel()
        timer = nil
    }

    private func tellOff(_ done: @escaping @Sendable () -> Void) {
        // Once: the system may try again and again, and each try would
        // put the notification off.
        guard reports.isOn, reports.isAllowed, !reports.stopTold else { return done() }
        reports.stopTold = true
        _ = watch.forget()
        reports.watch = watch
        ProblemNotice.post(reports.offWords, after: 120, done: done)
    }

    /// Not the person's doing, and not a normal change of the network.
    /// https://developer.apple.com/documentation/networkextension/neproviderstopreason
    static func byItself(_ reason: NEProviderStopReason) -> Bool {
        switch reason {
        case .providerFailed, .providerDisabled, .unrecoverableNetworkChange, .configurationFailed, .configurationDisabled,
             .superceded, .connectionFailed, .internalError, .idleTimeout, .authenticationCanceled: return true
        default: return false
        }
    }
}
