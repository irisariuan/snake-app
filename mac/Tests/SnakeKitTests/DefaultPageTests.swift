import Testing

@testable import SnakeKit

@Suite struct DefaultPages {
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
}
