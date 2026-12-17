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
    /// - sent: the copy that was saved.
    /// - complaint: what the save returned (nil: saved).
    /// - draft: the page's copy now; it differs from `sent` when the
    ///   person went on editing while the helper was asked.
    /// - sending: the newest copy the page has handed to a save.
    ///
    /// Returns the page's copy from here on and what to say (nil: nothing).
    ///
    /// A refusal takes a newer edit with it: that edit was made on top
    /// of the refused setting, so keeping it would keep showing the
    /// refused setting (a kill switch "on" the helper does not have)
    /// and send it again with the next save. The alert says so, unless
    /// that edit is already on its way: the save queue then counts it
    /// in the refusal's own words and does not send it.
    @MainActor
    public static func after(sent: ClientConfig, complaint: String?, draft: ClientConfig?,
                             sending: ClientConfig?) -> (draft: ClientConfig?, alert: String?) {
        let mine = draft == sent ? nil : draft
        guard let complaint else { return (mine, nil) }
        // Not sent, because a save before it was refused: that refusal
        // said so and took the page back. An edit made since stays.
        if complaint == SaveQueue<ClientConfig, HelperStatus>.undoneWithEarlier { return (mine, nil) }
        let later = mine != nil && mine != sending
        return (nil, complaint + (later ? SaveLine.alsoUndone(1) : ""))
    }
}
