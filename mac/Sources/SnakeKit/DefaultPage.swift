import Foundation

extension ClientConfig {
    /// This configuration with the Default page's settings taken from
    /// `page`: the settings folders and policies inherit, where other
    /// lookups go, and encrypted DNS.
    ///
    /// The page holds a copy of the configuration while it waits a
    /// moment before saving. Saving that whole copy would undo whatever
    /// changed elsewhere meanwhile (a policy switched in the menu bar, a
    /// profile picked), so only the page's own settings are taken from it.
    public func withDefaults(of page: ClientConfig) -> ClientConfig {
        var c = self
        c.global = page.global
        c.otherDNS = page.otherDNS
        c.blockDoT = page.blockDoT
        c.blockDoH = page.blockDoH
        c.dohCanary = page.dohCanary
        return c
    }
}

/// What the Default page does when a save of its copy has come back.
public enum DefaultPage {
    /// Added to an alert when an edit that was not handed to a save
    /// yet goes with a refusal.
    public static let newerUndone = " The edit made on this page since was undone too."

    /// - sent: the copy that was saved.
    /// - complaint: what the save returned (nil: saved).
    /// - draft: the page's copy now; it differs from `sent` when the
    ///   person went on editing while the helper was asked.
    /// - sending: the newest copy the page has handed to a save.
    ///
    /// Returns the page's copy from here on and what to say (nil: nothing).
    ///
    /// A save that did not go through takes a newer edit with it,
    /// whether the helper refused this copy or a change before it (from
    /// this page or from elsewhere): the newer edit was made on top of
    /// this one, so keeping it would keep showing the setting that was
    /// just undone (a kill switch "on" the helper does not have) and
    /// send it again with the next save. The alert says so, unless that
    /// edit is already on its way: the save queue then counts it in the
    /// refusal's own words and does not send it.
    @MainActor
    public static func after(sent: ClientConfig, complaint: String?, draft: ClientConfig?,
                             sending: ClientConfig?) -> (draft: ClientConfig?, alert: String?) {
        // The page's copy is this one only while no newer one was
        // handed over: edited there and back, it is a newer edit that
        // happens to look the same, and stays to be saved in its turn.
        let newer = draft == sent && sending == sent ? nil : draft
        guard let complaint else { return (newer, nil) }
        let lost = newer != nil && newer != sending
        // Not sent, because a save before it was refused: that refusal
        // said so already, also for this copy.
        if complaint == SaveQueue<ClientConfig, HelperStatus>.undoneWithEarlier {
            return (nil, lost ? complaint + newerUndone : nil)
        }
        return (nil, complaint + (lost ? newerUndone : ""))
    }
}
