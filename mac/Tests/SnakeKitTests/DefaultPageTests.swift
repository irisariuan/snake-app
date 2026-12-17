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
        // Changed elsewhere while the page waited.
        saved.profilePick = 2
        saved.routerPort = 9000

        let new = saved.withDefaults(of: page)
        #expect(new.global?.killSwitch == true)
        #expect(new.otherDNS == "wg0")
        #expect(new.dotMode == .always)
        #expect(new.dohMode == .never)
        #expect(new.canaryOn == false)
        #expect(new.profilePick == 2)
        #expect(new.routerPort == 9000)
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

    /// The bug this guards: a refusal while a newer edit waited left the
    /// refused setting on the page and sent it again 0.8 s later.
    @Test func aRefusalTakesANewerEditWithItAndSaysSo() {
        let a = copy("a"), b = copy("b")
        let end = DefaultPage.after(sent: a, complaint: "no a.", draft: b, sending: a)
        #expect(end.draft == nil)
        #expect(end.alert == "no a." + SaveLine.alsoUndone(1))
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
        // An edit made after the page went back is kept.
        let c = copy("c")
        #expect(DefaultPage.after(sent: b, complaint: undone, draft: c, sending: b).draft == c)
    }
}
