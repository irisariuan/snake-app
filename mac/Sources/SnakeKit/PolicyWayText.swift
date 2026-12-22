import Foundation

/// How a policy's connections go right now, for the policy lists of the
/// Mac and iPhone apps. The helper words it (PolicyWay.text); the app
/// answers itself only where it knows better at once: a policy just
/// switched off shows "Off" straight away (instant result), one just
/// switched on shows "Connecting" until the helper's next word.
public enum PolicyWayText {
    public static func line(_ policy: Policy, config: ClientConfig, status: HelperStatus?, profile: Int?) -> String? {
        if !config.folderOn(policy) { return tr("Off: its folder is off") }
        if !config.isOn(policy.id, in: profile) { return tr("Off") }
        guard let status, status.stopped != true else { return nil }
        if status.paused != nil { return tr("Paused") }
        guard let way = status.way(of: policy.id) else { return nil }
        // On here, off at the helper: the switch was just turned on.
        if way.state == "off" { return tr("Connecting") }
        return said(way.text)
    }

    /// The line under a connection in the Activity list: the helper's
    /// phrase for the way it went; nil for a lookup, a failure or an
    /// older helper (the app words those itself).
    public static func went(_ r: FlowRecord) -> String? {
        guard !r.isLookup, r.error?.isEmpty ?? true, let way = r.way, !way.isEmpty else { return nil }
        return said(way)
    }
}
