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
            // What the last run told; whether it still holds shows again.
            // Always, as taking it back is not waited for when the
            // extension ends.
            takeBack()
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
            // Also what is still waiting: Snake stopped by itself and was
            // coming back when the person switched it off.
            takeBack()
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

    /// Nothing is told any more, nor waiting to be told.
    private func takeBack() {
        _ = watch.forget()
        reports.watch = watch
        reports.stopTold = false
        if reports.isAllowed { ProblemNotice.withdraw() }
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
        // The system's stop or start waits for `done`: not longer than two
        // seconds, should the notification center not answer.
        let once = Once(done)
        ProblemNotice.post(reports.offWords, after: 120) { [queue] in queue.async { once.run() } }
        queue.asyncAfter(deadline: .now() + 2) { once.run() }
    }

    /// Runs a block the first time only. Used on `queue` alone.
    private final class Once: @unchecked Sendable {
        private var block: (() -> Void)?

        init(_ block: @escaping () -> Void) { self.block = block }

        func run() {
            let now = block
            block = nil
            now?()
        }
    }

    /// Not the person's doing, and not a normal change of the network.
    /// Another VPN chosen in the system's settings takes this one's place
    /// ("superceded by a higher-priority configuration") or disables it.
    /// https://developer.apple.com/documentation/networkextension/neproviderstopreason
    static func byItself(_ reason: NEProviderStopReason) -> Bool {
        switch reason {
        case .providerFailed, .providerDisabled, .unrecoverableNetworkChange, .configurationFailed,
             .connectionFailed, .internalError, .idleTimeout, .authenticationCanceled: return true
        default: return false
        }
    }
}
