import Foundation

/// One round: this device's settings and what iCloud holds become the same.
public struct SyncRound: Sendable {
    /// The settings this device should have now.
    public let config: ClientConfig
    /// What iCloud should hold now.
    public let doc: SyncDoc
    public let notices: [SyncNotice]
    /// iCloud lacks something of `doc`.
    public let uploads: Bool
    /// What to keep once `config` is saved, and once `doc` is in iCloud.
    public let pulled: SyncState
    public let done: SyncState

    /// - Parameters:
    ///   - config: this device's settings now.
    ///   - state: what the last round kept.
    ///   - cloud: what iCloud holds; nil: nothing.
    public init(_ config: ClientConfig, state: SyncState, cloud: SyncDoc?, newID: @escaping () -> String = { UUID().uuidString.lowercased() }) {
        var c = config
        c.adoptProfileSwitches()
        c.fillUIDs(newID)
        // Nothing there though something was: iCloud was emptied, which is
        // no word about the policies. This device's go there again.
        let theirs = cloud ?? state.base
        let links = Self.linked(state.links, theirs ?? SyncDoc(), c)

        func export() -> (SyncDoc, [String: String]) {
            var e = SyncExport(c, state: state, links: links, known: theirs?.tunnels ?? [:], newID: newID)
            let d = e.doc()
            return (d, e.links)
        }
        var (mine, all) = export()
        if let theirs {
            let twins = SyncMerge.twins(base: state.base, mine: mine, theirs: theirs)
            if !twins.isEmpty {
                for i in c.policies.indices { c.policies[i].uid = c.policies[i].uid.map { twins[$0] ?? $0 } }
                for i in c.profiles.indices { c.profiles[i].uid = c.profiles[i].uid.map { twins[$0] ?? $0 } }
                (mine, all) = export()
            }
            var m = SyncMerge(base: state.base, mine: mine, theirs: theirs, newID: newID)
            doc = m.doc()
            notices = m.notices
        } else {
            doc = mine
            notices = []
        }
        uploads = cloud != doc
        self.config = Self.applied(doc, to: c, links: all)

        var s = SyncState()
        s.links = all
        s.base = theirs
        s.local = theirs.map { SyncLocal(Self.applied($0, to: c, links: all)) } ?? SyncLocal()
        pulled = s
        s.base = doc
        s.local = SyncLocal(self.config)
        done = s
    }

    /// The tunnels the document names that this device has: linked before,
    /// or of the same kind and name.
    private static func linked(_ links: [String: String], _ doc: SyncDoc, _ c: ClientConfig) -> [String: String] {
        let mine = Set(c.tunnels.map(\.id))
        var out = links
        for (ref, t) in doc.tunnels where out[ref].map({ !mine.contains($0) }) ?? true {
            if let same = c.tunnels.first(where: { $0.type == t.type && Tunnel.nameKey($0.name) == Tunnel.nameKey(t.name) }) {
                out[ref] = same.id
            }
        }
        return out
    }
}
