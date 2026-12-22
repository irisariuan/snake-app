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
        c.sniffSNI = page.sniffSNI
        return c
    }
}

/// What the Default page does when a save of its copy has come back.
public enum DefaultPage {
    /// Added to an alert when an edit that was not handed to a save
    /// yet goes with a refusal.
    public static let newerUndone = tr(" The edit made on this page since was undone too.")

    /// What an app that quits now still has to hand to the helper, nil
    /// when the helper has answered for everything on screen.
    ///
    /// - shown: the configuration on screen (every change handed to a
    ///   save is in it).
    /// - draft: the page's copy that still waits its 0.8 s, if any.
    /// - waiting: saves the helper has not answered yet. One of them may
    ///   not have left the app, so the screen's configuration is sent
    ///   again: the same configuration twice changes nothing.
    public static func unsent(shown: ClientConfig, draft: ClientConfig?, waiting: Int) -> ClientConfig? {
        let new = draft.map { shown.withDefaults(of: $0) } ?? shown
        return new != shown || waiting > 0 ? new : nil
    }

    /// An older copy's save did not go through (refused, or undone with
    /// a refusal before it) after its page was left: the page may have
    /// been opened again and edited since, on top of that copy (its
    /// settings were on screen from the moment it was handed over).
    /// That edit goes with the refusal, as it does on the same page
    /// (`after`). Returns the copy to drop, nil when there is none.
    ///
    /// - writtenSince: the page's copy was written since the older one
    ///   was handed over (by a page shown again, or this one).
    /// - draft: the page's copy now.
    /// - sending: the newest copy handed to a save: it is in line behind
    ///   the refused one, and the save queue undoes it and says so.
    ///   Never the refused copy itself: its save has answered.
    public static func newerOnTop(writtenSince: Bool, draft: ClientConfig?,
                                  sending: ClientConfig?) -> ClientConfig? {
        guard writtenSince, let draft, draft != sending else { return nil }
        return draft
    }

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
