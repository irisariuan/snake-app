import Testing
@testable import SnakeMobile

/// A stand-in for the system's VPN: a step only begins the change, and
/// the state follows some pauses later.
@MainActor
private final class FakeVPN {
    var on = false
    var stopping = false
    /// Every step asked of the system, in order.
    var asked: [Bool] = []
    /// What the system was doing at each step.
    var phaseWhenAsked: [SwitchLine.Phase] = []
    /// Refuses the next steps with this.
    var refuse: String?
    /// Pauses a step takes before it returns.
    var stepPauses = 0
    /// Pauses before the system shows that a stop has begun (as the
    /// real one does: the call returns before the state moves).
    var stopLag = 0
    /// Pauses a start or a stop then takes.
    var settlePauses = 1
    private var later: [(left: Int, run: () -> Void)] = []
    /// Runs at a given pause count (the person's flips during a change).
    var at: [Int: () -> Void] = [:]
    private(set) var pauses = 0

    var phase: SwitchLine.Phase { stopping ? .stopping : on ? .on : .off }

    private func after(_ pauses: Int, _ run: @escaping () -> Void) {
        if pauses <= 0 { run() } else { later.append((pauses, run)) }
    }

    /// A stop was asked for and is not through yet (shown or not).
    private var stopUnderWay = false
    /// A start was asked for and does not show yet.
    private var startUnderWay = false
    /// Counts the steps, so a start that a stop overtook does not land.
    private var step = 0

    func turn(_ want: Bool) async -> String? {
        asked.append(want)
        phaseWhenAsked.append(phase)
        for _ in 0..<stepPauses { await pause() }
        if let refuse { return refuse }
        step += 1
        let mine = step
        if want {
            // A start asked for while the old session is on its way off
            // is lost: what the line must not let happen.
            guard !stopUnderWay else { return nil }
            startUnderWay = true
            after(settlePauses) {
                self.startUnderWay = false
                if self.step == mine { self.on = true }
            }
        } else if startUnderWay {
            // A stop asked for before the start shows finds nothing to
            // stop, and the start lands after it: the mirror hazard.
            step = mine - 1
        } else if on {
            stopUnderWay = true
            after(stopLag) {
                self.stopping = true
                self.after(self.settlePauses) {
                    self.on = false
                    self.stopping = false
                    self.stopUnderWay = false
                }
            }
        }
        return nil
    }

    /// Lets the system finish what it began.
    func settle() async {
        for _ in 0..<10 { await pause() }
    }

    func pause() async {
        pauses += 1
        at.removeValue(forKey: pauses)?()
        let due = later
        later = []
        for e in due {
            if e.left > 1 { later.append((e.left - 1, e.run)) } else { e.run() }
        }
        await Task.yield()
    }

    lazy var line = SwitchLine(
        turn: { [unowned self] in await self.turn($0) }, phase: { [unowned self] in self.phase },
        pause: { [unowned self] in await self.pause() })
}

@MainActor @Suite struct SwitchLines {
    @Test func aFlipIsShownAtOnceAndReached() async {
        let vpn = FakeVPN()
        #expect(vpn.line.flip(true))
        #expect(vpn.line.wish == true)
        #expect(await vpn.line.follow() == .reached)
        #expect(vpn.on)
        #expect(vpn.asked == [true])
        #expect(vpn.line.wish == nil)
    }

    /// On, then off before the system answered: the VPN ends off.
    @Test func theLastFlipWins() async {
        let vpn = FakeVPN()
        vpn.stepPauses = 2
        #expect(vpn.line.flip(true))
        // During the step: the second flip starts no step of its own.
        vpn.at[1] = { #expect(!vpn.line.flip(false)) }
        #expect(await vpn.line.follow() == .reached)
        #expect(vpn.asked == [true, false])
        await vpn.settle()
        #expect(!vpn.on)
        #expect(vpn.line.wish == nil)
    }

    /// Flipped there and back during one step: nothing more is asked.
    @Test func thereAndBackAsksNothingMore() async {
        let vpn = FakeVPN()
        vpn.stepPauses = 3
        #expect(vpn.line.flip(true))
        vpn.at[1] = { _ = vpn.line.flip(false) }
        vpn.at[2] = { _ = vpn.line.flip(true) }
        #expect(await vpn.line.follow() == .reached)
        #expect(vpn.asked == [true])
        #expect(vpn.on)
    }

    /// Off, then on again: the start waits until the old session stopped.
    @Test func aStartWaitsForTheStop() async {
        let vpn = FakeVPN()
        vpn.on = true
        vpn.stepPauses = 1
        vpn.settlePauses = 3
        #expect(vpn.line.flip(false))
        vpn.at[1] = { _ = vpn.line.flip(true) }
        #expect(await vpn.line.follow() == .reached)
        #expect(vpn.asked == [false, true])
        #expect(vpn.phaseWhenAsked == [.on, .off])
        #expect(vpn.on)
    }

    /// The system shows a stop a moment after it was asked for. Flipped
    /// on again in that moment, the start still waits for the stop: it
    /// was asked while the old session was on its way off before, and
    /// the VPN could end off with the switch left on.
    @Test func aStartWaitsForAStopTheSystemHasNotShownYet() async {
        let vpn = FakeVPN()
        vpn.on = true
        vpn.stepPauses = 1
        vpn.stopLag = 2
        vpn.settlePauses = 2
        #expect(vpn.line.flip(false))
        // During the stop's step: on again before the system shows anything.
        vpn.at[1] = { _ = vpn.line.flip(true) }
        #expect(await vpn.line.follow() == .reached)
        #expect(vpn.asked == [false, true])
        #expect(vpn.phaseWhenAsked == [.on, .off])
        #expect(vpn.on)
    }

    /// On, then off before the system shows the start: the stop waits
    /// for the start to show, so it has something to stop.
    @Test func aStopWaitsForAStartTheSystemHasNotShownYet() async {
        let vpn = FakeVPN()
        vpn.stepPauses = 1
        vpn.settlePauses = 3
        #expect(vpn.line.flip(true))
        vpn.at[1] = { _ = vpn.line.flip(false) }
        #expect(await vpn.line.follow() == .reached)
        #expect(vpn.asked == [true, false])
        #expect(vpn.phaseWhenAsked == [.off, .on])
        await vpn.settle()
        #expect(!vpn.on)
    }

    /// An action that flipped the switch hears how the change ended,
    /// also when a change under way took its flip along.
    @Test func settledWaitsForTheChangeAndTellsItsEnd() async {
        let vpn = FakeVPN()
        vpn.stepPauses = 2
        #expect(await vpn.line.settled(looks: 50) == .reached)
        #expect(vpn.line.flip(true))
        // Before the change has even begun, the line counts as busy.
        #expect(await vpn.line.settled(looks: 0) == nil)
        async let change = vpn.line.follow()
        await Task.yield()
        vpn.refuse = "no"
        #expect(!vpn.line.flip(false))
        #expect(await vpn.line.settled(looks: 50) == .refused(on: false, why: "no"))
        #expect(await change == .refused(on: false, why: "no"))
    }

    @Test func aRefusalIsToldAndTheSwitchGoesBack() async {
        let vpn = FakeVPN()
        vpn.refuse = "The system said no."
        #expect(vpn.line.flip(true))
        #expect(await vpn.line.follow() == .refused(on: true, why: "The system said no."))
        #expect(vpn.line.wish == nil)
        // The line is free again.
        vpn.refuse = nil
        #expect(vpn.line.flip(true))
        #expect(await vpn.line.follow() == .reached)
    }

    /// A refused step whose wish was replaced meanwhile says nothing:
    /// the newer wish is tried.
    @Test func aRefusalOfAnOlderWishIsNotTold() async {
        let vpn = FakeVPN()
        vpn.on = true
        vpn.refuse = "busy"
        vpn.stepPauses = 1
        #expect(vpn.line.flip(false))
        vpn.at[1] = { _ = vpn.line.flip(true); vpn.refuse = nil }
        #expect(await vpn.line.follow() == .reached)
        #expect(vpn.asked == [false, true])
        #expect(vpn.on)
    }

    /// A flip during a restart is followed after it, not across it.
    @Test func aFlipDuringARestartComesAfterIt() async {
        let vpn = FakeVPN()
        vpn.on = true
        var steps: [String] = []
        let result = await vpn.line.restart {
            steps.append("stop")
            #expect(vpn.line.wish == true)
            #expect(!vpn.line.flip(false))
            await vpn.pause()
            steps.append("start")
            return nil
        }
        #expect(result.problem == nil)
        #expect(result.after == .reached)
        #expect(steps == ["stop", "start"])
        #expect(vpn.asked == [false])
        await vpn.settle()
        #expect(!vpn.on)
        #expect(vpn.line.wish == nil)
    }

    /// Flipped off while the restart is at its start: the stop waits
    /// until the system shows that start, or the start would land
    /// after the stop and leave the VPN on.
    @Test func anOffFlipDuringARestartWaitsForItsStart() async {
        let vpn = FakeVPN()
        vpn.on = true
        vpn.settlePauses = 3
        let result = await vpn.line.restart {
            _ = await vpn.turn(false)
            await vpn.settle()
            _ = vpn.line.flip(false)
            return await vpn.turn(true)
        }
        #expect(result.problem == nil)
        #expect(result.after == .reached)
        #expect(vpn.asked == [false, true, false])
        #expect(vpn.phaseWhenAsked == [.on, .off, .on])
        await vpn.settle()
        #expect(!vpn.on)
    }

    /// A restart waits for a change under way, and does nothing to a VPN that is off.
    @Test func aRestartTakesItsTurn() async {
        let vpn = FakeVPN()
        vpn.stepPauses = 2
        #expect(vpn.line.flip(true))
        async let change = vpn.line.follow()
        await Task.yield()
        var ran = false
        let result = await vpn.line.restart {
            // The change before it is through: the VPN is on.
            #expect(vpn.on)
            ran = true
            return nil
        }
        #expect(await change == .reached)
        #expect(ran)
        #expect(result.after == .reached)

        let off = FakeVPN()
        let nothing = await off.line.restart { Issue.record("restarted a VPN that is off"); return nil }
        #expect(nothing.problem == nil)
        #expect(off.line.wish == nil)
    }

    @Test func aFailedRestartLeavesTheSystemsState() async {
        let vpn = FakeVPN()
        vpn.on = true
        let result = await vpn.line.restart { "no" }
        #expect(result.problem == "no")
        #expect(result.after == .reached)
        #expect(vpn.asked.isEmpty)
        #expect(vpn.line.wish == nil)
    }
}
