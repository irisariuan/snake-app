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
