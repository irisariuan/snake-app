import Foundation
import Observation

/// The VPN switch: what the person last asked for, and the one change
/// of the system's VPN that is under way.
///
/// Switching the VPN takes the system a moment, and each step only
/// begins the change. Flips made meanwhile used to start their own
/// steps, which crossed: on, then off at once, could end with the VPN
/// on. Here a flip made while a change is under way only replaces the
/// wish, and the change under way goes on until the system is where the
/// last wish wants it. A restart takes the same turn.
@MainActor
@Observable
public final class SwitchLine {
    /// How a change ended.
    public enum End: Equatable, Sendable {
        /// The system was asked for the last wish.
        case reached
        /// The system refused the last wish; the switch shows the system's state again.
        case refused(on: Bool, why: String)
    }

    /// The system's VPN as it is this moment.
    public enum Phase: Equatable, Sendable {
        /// On, or starting.
        case on
        /// On its way off.
        case stopping
        case off
    }

    /// What the person asked for, until the system agrees or refuses;
    /// nil: the switch shows the system's state.
    public private(set) var wish: Bool?

    @ObservationIgnored private var busy = false
    @ObservationIgnored private var last = End.reached
    @ObservationIgnored private let turn: @MainActor (Bool) async -> String?
    @ObservationIgnored private let phase: @MainActor () -> Phase
    @ObservationIgnored private let pause: @MainActor () async -> Void

    /// How many pauses a change waits for the system: fifteen seconds
    /// for the new state, ten for an old session to stop.
    static let looks = 30
    static let stopLooks = 20

    /// - turn: asks the system to switch on (true) or off; returns why it could not.
    /// - phase: the system's VPN this moment.
    /// - pause: waits half a second.
    public init(turn: @escaping @MainActor (Bool) async -> String?, phase: @escaping @MainActor () -> Phase,
                pause: @escaping @MainActor () async -> Void) {
        self.turn = turn
        self.phase = phase
        self.pause = pause
    }

    /// The switch was flipped: it shows `on` at once. True: no change
    /// is under way, the caller runs `follow()`. False: the change
    /// under way goes on to this wish.
    public func flip(_ on: Bool) -> Bool {
        wish = on
        if busy { return false }
        busy = true
        return true
    }

    /// Brings the system to the last wish, however often the switch is
    /// flipped meanwhile. Call it after `flip` returned true.
    public func follow() async -> End {
        await follow(asked: nil, startAsked: false)
    }

    /// Waits until no change is under way and returns how the last one
    /// ended: for an action that must report the result of a flip,
    /// also of one that a change under way took along. nil: a change
    /// is still under way after `looks` pauses.
    public func settled(looks: Int) async -> End? {
        for _ in 0..<looks where busy { await pause() }
        return busy ? nil : last
    }

    /// A restart of the VPN takes the line. `work` stops and starts the
    /// VPN and returns why it could not; it runs only when the VPN is
    /// on, and the switch shows "on" meanwhile. A change under way ends
    /// first; flips made during the restart are followed after it.
    ///
    /// Returns the restart's problem, and how the flips made meanwhile
    /// ended (`.reached` when there were none).
    public func restart(_ work: @MainActor () async -> String?) async -> (problem: String?, after: End) {
        while busy { await pause() }
        busy = true
        var asked: Bool?
        var problem: String?
        if phase() == .on {
            wish = true
            problem = await work()
            if problem == nil {
                asked = true
                for _ in 0..<Self.looks where phase() != .on && wish == true { await pause() }
            } else if wish == true {
                // The VPN is as the system reports it.
                wish = nil
            }
        }
        // The restart ends with a start: a flip to off made meanwhile
        // waits for that start to show, like any other.
        return (problem, await follow(asked: asked, startAsked: asked == true && phase() != .on))
    }

    /// `asked`: what the system was last asked for, when that is known.
    /// `startAsked`: it was asked to start and has not shown it yet.
    private func follow(asked: Bool?, startAsked: Bool) async -> End {
        var asked = asked
        // This line asked the system to stop, and has not seen it off
        // since; and the same for a start.
        var stopAsked = false
        var startAsked = startAsked
        while let want = wish, want != asked {
            if !want, startAsked {
                // The mirror of the wait below: a stop waits until the
                // system shows the start it was just asked for. Asked
                // before that, it may find nothing to stop, and the
                // start would land after it.
                for _ in 0..<Self.stopLooks where wish == want && phase() == .off { await pause() }
                guard wish == want else { continue }
            }
            if want {
                // A start waits until an old session has stopped, as
                // the restart does between its stop and its start.
                // After a stop asked here, "off" must be seen first:
                // the system reports the stop a moment after the call
                // ("returns immediately", NEVPNConnection
                // stopVPNTunnel), so "not stopping" right after it
                // proves nothing. Otherwise only while it is stopping.
                for _ in 0..<Self.stopLooks
                where wish == want && (stopAsked ? phase() != .off : phase() == .stopping) {
                    await pause()
                }
                guard wish == want else { continue }
            }
            let problem = await turn(want)
            asked = want
            stopAsked = !want && problem == nil
            startAsked = want && problem == nil
            if let problem {
                // Flipped again meanwhile: that wish is tried next.
                guard wish == want else { continue }
                return end(.refused(on: want, why: problem))
            }
            // The system reports the new state a moment later; the
            // switch keeps showing the wish until then.
            for _ in 0..<Self.looks where (phase() == .on) != want && wish == want { await pause() }
            if !want, phase() == .off { stopAsked = false }
            if want, phase() == .on { startAsked = false }
        }
        return end(.reached)
    }

    /// The line is free again, in one step with the wish taken away.
    private func end(_ how: End) -> End {
        wish = nil
        busy = false
        last = how
        return how
    }
}
