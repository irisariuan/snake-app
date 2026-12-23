import Foundation
import WidgetKit

/// Leaves the widgets' copy of the state in the app group's folder and
/// has the widgets drawn again when it changed. Used by the app and by
/// the tunnel extension, each for what it learns.
public final class GlanceFeed: @unchecked Sendable {
    /// The system draws a widget again only so many times a day (Apple:
    /// "typically includes from 40 to 70 refreshes"), so a change of the
    /// tunnels alone waits this long after the last one.
    /// https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date
    static let tunnelGap: TimeInterval = 15 * 60
    /// An unchanged copy is written again after this time, so that it
    /// does not look old.
    static let renewed: TimeInterval = 5 * 60

    private let file: GlanceFile?
    private let lock = NSLock()
    private var drawn = Date.distantPast
    /// A change of the tunnels that was not drawn yet.
    private var owed = false

    public init() { file = GlanceFile(group: SnakeShared.appGroup) }

    /// - active: the app is on screen, when drawing costs nothing.
    public func put(_ new: Glance, active: Bool) {
        guard let file else { return }
        lock.lock()
        defer { lock.unlock() }
        let old = file.read()
        let same = old.map(new.same(as:)) ?? false
        if !same || new.taken.timeIntervalSince(old?.taken ?? .distantPast) > Self.renewed {
            // Not written: the widgets keep the older copy, which they
            // stop trusting after a while.
            guard (try? file.write(new)) != nil else { return }
        }
        // After a long sleep the widgets say "unknown", also when nothing
        // changed.
        let lapsed = old.map { new.taken.timeIntervalSince($0.taken) > Glance.trusted } ?? true
        if !same || lapsed { owed = true }
        guard owed else { return }
        let atOnce = active || lapsed || !(old.map(new.sameSwitches(as:)) ?? false)
        guard atOnce || Date().timeIntervalSince(drawn) > Self.tunnelGap else { return }
        owed = false
        drawn = .now
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadAllControls()
    }

    /// Snake's VPN stops: whatever the copy said, it is off now.
    public func off() {
        guard var g = file?.read(), g.on else { return }
        g.on = false
        g.pause = nil
        g.tunnels = []
        g.taken = .now
        put(g, active: false)
    }
}

/// The tunnel extension's side: it goes on while the app does not run,
/// so it looks at its core once a minute, after every change the app
/// asked for, and at the end of a pause.
public final class TunnelGlance: @unchecked Sendable {
    private let core: TunnelCore
    private let feed = GlanceFeed()
    private let queue = DispatchQueue(label: "com.ariuan.snake.glance", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var config: ClientConfig?
    private var stopped = false
    /// The end of a pause for which a look is planned.
    private var planned: Date?

    public init(core: TunnelCore) { self.core = core }

    /// Before anything runs: the extension that ran last may have ended
    /// without a word, with "on" left in the copy.
    public static func nothingRuns() { GlanceFeed().off() }

    public func start() {
        queue.async { [self] in
            guard !stopped, timer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: queue)
            // Wide leeway: the system may join it with other work.
            t.schedule(deadline: .now() + 60, repeating: .seconds(60), leeway: .seconds(20))
            t.setEventHandler { [weak self] in self?.look() }
            timer = t
            t.resume()
            look()
            // By now the tunnels are connected, which the widgets would
            // otherwise show only with the next change allowed.
            queue.asyncAfter(deadline: .now() + 10) { [weak self] in self?.look(first: true) }
        }
    }

    /// After a call that may have changed something.
    public func changed() {
        queue.async { [weak self] in
            // Before the start nothing is routed yet.
            guard let self, timer != nil else { return }
            look()
        }
    }

    /// Returns once the widgets' copy says off.
    public func stop() {
        queue.sync {
            stopped = true
            timer?.cancel()
            timer = nil
            feed.off()
        }
    }

    private func look(first: Bool = false) {
        guard !stopped else { return }
        let said = core.call(CoreRequest(method: "GET", path: "/v1/status"))
        guard said.status == 200, let status = try? GoTime.decoder().decode(HelperStatus.self, from: said.body) else { return }
        // The configuration only when it is another one than last time.
        if config == nil || status.configRevision == nil || config?.revision != status.configRevision {
            let c = core.call(CoreRequest(method: "GET", path: "/v1/config"))
            guard c.status == 200, var read = try? ClientConfig.outline(c.body) else { return }
            read.adoptProfileSwitches()
            read.revision = status.configRevision
            config = read
        }
        guard let config else { return }
        feed.put(Glance(status: status, config: config, on: true), active: first)
        if let until = status.paused?.until, until > .now, until != planned {
            // One look a moment after the end.
            planned = until
            queue.asyncAfter(wallDeadline: .now() + until.timeIntervalSinceNow + 1) { [weak self] in self?.look() }
        }
    }
}
