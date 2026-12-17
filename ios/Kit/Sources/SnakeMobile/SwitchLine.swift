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

    /// What the person asked for, until the system agrees or refuses;
    /// nil: the switch shows the system's state.
    public private(set) var wish: Bool?

    @ObservationIgnored private var busy = false
    @ObservationIgnored private let turn: @MainActor (Bool) async -> String?
    @ObservationIgnored private let isOn: @MainActor () -> Bool
    @ObservationIgnored private let stopping: @MainActor () -> Bool
    @ObservationIgnored private let pause: @MainActor () async -> Void

    /// How many pauses a change waits for the system: fifteen seconds
    /// for the new state, ten for an old session to stop.
    static let looks = 30
    static let stopLooks = 20

    /// - turn: asks the system to switch on (true) or off; returns why it could not.
    /// - isOn: the system's VPN is on or starting.
    /// - stopping: the system's VPN is on its way off.
    /// - pause: waits half a second.
    public init(turn: @escaping @MainActor (Bool) async -> String?, isOn: @escaping @MainActor () -> Bool,
                stopping: @escaping @MainActor () -> Bool, pause: @escaping @MainActor () async -> Void) {
        self.turn = turn
        self.isOn = isOn
        self.stopping = stopping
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
        await follow(asked: nil)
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
        if isOn() {
            wish = true
            problem = await work()
            if problem == nil {
                asked = true
                for _ in 0..<Self.looks where !isOn() && wish == true { await pause() }
            } else if wish == true {
                // The VPN is as the system reports it.
                wish = nil
            }
        }
        return (problem, await follow(asked: asked))
    }

    /// `asked`: what the system was last asked for, when that is known.
    private func follow(asked: Bool?) async -> End {
        var asked = asked
        while let want = wish, want != asked {
            if want {
                // A start waits until an old session has stopped, as
                // the restart does between its stop and its start.
                for _ in 0..<Self.stopLooks where stopping() && wish == want { await pause() }
                guard wish == want else { continue }
            }
            let problem = await turn(want)
            asked = want
            if let problem {
                // Flipped again meanwhile: that wish is tried next.
                guard wish == want else { continue }
                wish = nil
                busy = false
                return .refused(on: want, why: problem)
            }
            // The system reports the new state a moment later; the
            // switch keeps showing the wish until then.
            for _ in 0..<Self.looks where isOn() != want && wish == want { await pause() }
        }
        wish = nil
        busy = false
        return .reached
    }
}
