import Foundation

/// The tunnel extension's side: it goes on while the app does not run,
/// so it looks at its core once a minute, after every change the app
/// asked for, and at the end of a pause.
public final class TunnelGlance: @unchecked Sendable {
    private let core: TunnelCore
    private let feed = GlanceFeed(group: SnakeShared.appGroup)
    private let queue = DispatchQueue(label: "com.ariuan.snake.glance", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var config: ClientConfig?
    private var stopped = false
    /// The end of a pause for which a look is planned.
    private var planned: Date?

    public init(core: TunnelCore) { self.core = core }

    /// Before anything runs: the extension that ran last may have ended
    /// without a word, with "on" left in the copy.
    public static func nothingRuns() { GlanceFeed(group: SnakeShared.appGroup).off() }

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
