import Foundation
import WidgetKit

/// Leaves the widgets' copy of the state in the app group's folder and
/// has the widgets drawn again when it changed. Used by the app and by
/// the iPhone's tunnel extension, each for what it learns.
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

    /// - group: the app group; a build without it has no widgets, and
    ///   nothing is written.
    public init(group: String?) { file = group.flatMap(GlanceFile.init(group:)) }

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
        redraw()
    }

    /// Also without a new copy: when the app no longer answers buttons.
    public func redraw() {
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
