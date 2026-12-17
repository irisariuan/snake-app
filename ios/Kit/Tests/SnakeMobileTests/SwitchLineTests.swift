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
    /// Whether an old session was still stopping at each step.
    var stoppingWhenAsked: [Bool] = []
    /// Refuses the next steps with this.
    var refuse: String?
    /// Pauses a step takes before it returns, and before the state follows.
    var stepPauses = 0
    var settlePauses = 1
    private var settle: [(left: Int, on: Bool)] = []
    /// Runs at a given pause count (the person's flips during a change).
    var at: [Int: () -> Void] = [:]
    private(set) var pauses = 0

    func turn(_ want: Bool) async -> String? {
        asked.append(want)
        stoppingWhenAsked.append(stopping)
        for _ in 0..<stepPauses { await pause() }
        if let refuse { return refuse }
        if !want, on { stopping = true }
        settle.append((settlePauses, want))
        return nil
    }

    func pause() async {
        pauses += 1
        at.removeValue(forKey: pauses)?()
        settle = settle.compactMap { s in
            if s.left > 1 { return (s.left - 1, s.on) }
            on = s.on
            stopping = false
            return nil
        }
        await Task.yield()
    }

    lazy var line = SwitchLine(
        turn: { [unowned self] in await self.turn($0) }, isOn: { [unowned self] in self.on },
        stopping: { [unowned self] in self.stopping }, pause: { [unowned self] in await self.pause() })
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
        vpn.settlePauses = 3
        #expect(vpn.line.flip(false))
        vpn.at[1] = { _ = vpn.line.flip(true) }
        #expect(await vpn.line.follow() == .reached)
        #expect(vpn.asked == [false, true])
        #expect(vpn.stoppingWhenAsked == [false, false])
        #expect(vpn.on)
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
        #expect(!vpn.on)
        #expect(vpn.line.wish == nil)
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
