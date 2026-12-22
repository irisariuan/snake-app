import Testing

@testable import SnakeKit

@MainActor @Suite struct DefaultPages {
    /// The page's copy is older than the screen: its own settings are
    /// saved, and what changed elsewhere meanwhile stays.
    @Test func onlyThePagesSettingsAreTaken() {
        var saved = ClientConfig()
        saved.profilePick = 1
        var page = saved
        var g = PolicySettings()
        g.killSwitch = true
        page.global = g
        page.otherDNS = "wg0"
        page.dotMode = .always
        page.dohMode = .never
        page.canaryOn = false
        page.readsServerNames = true
        // Changed elsewhere while the page waited.
        saved.profilePick = 2
        saved.routerPort = 9000

        let new = saved.withDefaults(of: page)
        #expect(new.global?.killSwitch == true)
        #expect(new.otherDNS == "wg0")
        #expect(new.dotMode == .always)
        #expect(new.dohMode == .never)
        #expect(new.canaryOn == false)
        #expect(new.readsServerNames)
        #expect(new.profilePick == 2)
        #expect(new.routerPort == 9000)
    }

    /// Quitting: an edit that still waits its 0.8 s is handed over, on
    /// top of the screen's configuration and with the page's settings only.
    @Test func aQuitHandsOverTheEditThatStillWaits() {
        var shown = ClientConfig()
        shown.profilePick = 1
        var page = shown
        page.otherDNS = "wg0"
        // Changed elsewhere while the page waited.
        shown.profilePick = 2
        let owed = DefaultPage.unsent(shown: shown, draft: page, waiting: 0)
        #expect(owed?.otherDNS == "wg0")
        #expect(owed?.profilePick == 2)
    }

    /// Quitting with nothing waiting sends nothing: not without a copy,
    /// and not with one the screen already has.
    @Test func aQuitWithNothingWaitingSendsNothing() {
        var shown = ClientConfig()
        shown.otherDNS = "wg0"
        #expect(DefaultPage.unsent(shown: shown, draft: nil, waiting: 0) == nil)
        var page = shown
        page.profilePick = 7
        #expect(DefaultPage.unsent(shown: shown, draft: page, waiting: 0) == nil)
    }

    /// Quitting while a save is not answered yet: it may not have left
    /// the app, so what the screen shows goes again.
    @Test func aQuitSendsAgainWhatIsNotAnsweredYet() {
        var shown = ClientConfig()
        shown.otherDNS = "wg0"
        #expect(DefaultPage.unsent(shown: shown, draft: nil, waiting: 1) == shown)
        var page = shown
        page.otherDNS = "wg1"
        #expect(DefaultPage.unsent(shown: shown, draft: page, waiting: 2)?.otherDNS == "wg1")
    }

    /// A copy that changes nothing of the page's settings changes nothing.
    @Test func anUnchangedPageChangesNothing() {
        var saved = ClientConfig()
        saved.otherDNS = "wg0"
        let page = saved
        saved.profilePick = 3
        #expect(saved.withDefaults(of: page) == saved)
    }

    private func copy(_ dns: String?) -> ClientConfig {
        var c = ClientConfig()
        c.otherDNS = dns
        return c
    }

    @Test func aSavedCopyIsLetGo() {
        let a = copy("a")
        let end = DefaultPage.after(sent: a, complaint: nil, draft: a, sending: a)
        #expect(end.draft == nil)
        #expect(end.alert == nil)
        // The person went on editing: that copy stays and saves in its turn.
        let b = copy("b")
        #expect(DefaultPage.after(sent: a, complaint: nil, draft: b, sending: a).draft == b)
    }

    /// On, off (handed to a save), on again while the first save is
    /// under way: the last edit looks like the first copy but is newer
    /// than the "off" on its way, so it stays and is saved after it.
    @Test func anEditBackToTheSameValueIsKept() {
        let a = copy("a"), b = copy("b")
        let end = DefaultPage.after(sent: a, complaint: nil, draft: a, sending: b)
        #expect(end.draft == a)
        #expect(end.alert == nil)
    }

    /// The bug this guards: a refusal while a newer edit waited left the
    /// refused setting on the page and sent it again 0.8 s later.
    @Test func aRefusalTakesANewerEditWithItAndSaysSo() {
        let a = copy("a"), b = copy("b")
        let end = DefaultPage.after(sent: a, complaint: "no a.", draft: b, sending: a)
        #expect(end.draft == nil)
        #expect(end.alert == "no a." + DefaultPage.newerUndone)
        // Nothing newer: only the refusal.
        let plain = DefaultPage.after(sent: a, complaint: "no a.", draft: a, sending: a)
        #expect(plain.draft == nil)
        #expect(plain.alert == "no a.")
    }

    /// The newer edit is already on its way: the queue's refusal counts
    /// it, and its own answer ("undone with an earlier one") says nothing.
    @Test func aNewerEditOnItsWayIsNotCountedTwice() {
        let a = copy("a"), b = copy("b")
        let first = DefaultPage.after(sent: a, complaint: "no a." + SaveLine.alsoUndone(1), draft: b, sending: b)
        #expect(first.draft == nil)
        #expect(first.alert == "no a." + SaveLine.alsoUndone(1))
        let undone = SaveQueue<ClientConfig, HelperStatus>.undoneWithEarlier
        let second = DefaultPage.after(sent: b, complaint: undone, draft: nil, sending: b)
        #expect(second.draft == nil)
        #expect(second.alert == nil)
    }

    /// A change from elsewhere (the menu bar) is refused while this
    /// page's save waits behind it and the person has edited again: the
    /// newer edit holds the setting that was just undone, so it goes
    /// too, with a word, instead of being sent 0.8 s later.
    @Test func aRefusalFromElsewhereTakesANewerEditToo() {
        let a = copy("a"), b = copy("b")
        let undone = SaveQueue<ClientConfig, HelperStatus>.undoneWithEarlier
        let end = DefaultPage.after(sent: a, complaint: undone, draft: b, sending: a)
        #expect(end.draft == nil)
        #expect(end.alert == undone + DefaultPage.newerUndone)
        // Nothing newer: the refusal before it has said everything.
        let plain = DefaultPage.after(sent: a, complaint: undone, draft: a, sending: a)
        #expect(plain.draft == nil)
        #expect(plain.alert == nil)
    }

    /// The page was left while its copy's save waited, shown again and
    /// edited: when that save is refused, the new edit (made on top of
    /// the refused settings) goes too, and the alert says so.
    @Test func aRefusalTakesTheEditOfAPageShownAgain() {
        var sent = ClientConfig()
        sent.otherDNS = "wg0"
        var newer = sent
        newer.dotMode = .always
        let dropped = DefaultPage.newerOnTop(writtenSince: true, draft: newer, sending: nil)
        #expect(dropped == newer)
        let alert = DefaultPage.after(sent: sent, complaint: "no", draft: dropped, sending: nil).alert
        #expect(alert == "no" + DefaultPage.newerUndone)
        // Undone with an earlier refusal: that one told already, this adds the edit.
        let undone = SaveQueue<ClientConfig, HelperStatus>.undoneWithEarlier
        #expect(DefaultPage.after(sent: sent, complaint: undone, draft: dropped, sending: nil).alert
            == undone + DefaultPage.newerUndone)
    }

    /// Nothing written since, nothing held, or the newer copy already
    /// in line (the save queue undoes it and counts it): nothing to drop.
    @Test func nothingDroppedWithoutANewerUnsentEdit() {
        var c = ClientConfig()
        c.otherDNS = "wg0"
        #expect(DefaultPage.newerOnTop(writtenSince: false, draft: c, sending: nil) == nil)
        #expect(DefaultPage.newerOnTop(writtenSince: true, draft: nil, sending: nil) == nil)
        #expect(DefaultPage.newerOnTop(writtenSince: true, draft: c, sending: c) == nil)
        var other = c
        other.dotMode = .always
        #expect(DefaultPage.newerOnTop(writtenSince: true, draft: other, sending: c) == other)
    }
}
