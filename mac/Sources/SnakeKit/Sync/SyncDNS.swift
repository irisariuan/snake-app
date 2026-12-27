import Foundation

// The encrypted DNS settings of the whole device (ClientConfig.blockDoT and
// what is with it), each a part of its own. Not where other lookups go: that
// names a tunnel. Only in a document with exits.

extension SyncFields {
    private static let dotKey = "block_dot", dohKey = "block_doh", canaryKey = "doh_canary", sniffKey = "sniff_sni"
    private static let lists: [(key: String, kind: DNSLists.Kind)] = [("doh_domains", .names), ("doh_addresses", .addresses), ("canary_domains", .canary)]

    /// nil: all as Snake has them by itself.
    static func dns(of c: ClientConfig) -> SyncFields? {
        var f: SyncFields = [:]
        f[dotKey] = c.blockDoT.map(SyncValue.string)
        f[dohKey] = c.blockDoH.map(SyncValue.string)
        f[canaryKey] = c.dohCanary.map(SyncValue.bool)
        f[sniffKey] = c.sniffSNI.map(SyncValue.bool)
        // An empty list is not the built-in one.
        for l in lists { f[l.key] = c.dnsLists?[keyPath: l.kind.path].map { .array($0.map(SyncValue.string)) } }
        return f.isEmpty ? nil : f
    }

    /// Where both devices changed what is blocked, "always" holds.
    static func saferDNS(_ a: inout SyncFields, _ b: inout SyncFields, since base: SyncFields) {
        let always = SyncValue.string("always")
        for k in [dotKey, dohKey] where a[k] != base[k] && b[k] != base[k] && (a[k] == always || b[k] == always) {
            (a[k], b[k]) = (always, always)
        }
    }

    /// Puts these settings in the place of `c`'s.
    func putDNS(in c: inout ClientConfig) throws {
        func read<T>(_ key: String, _ get: (SyncValue) -> T?) throws -> T? {
            guard let v = self[key] else { return nil }
            guard let out = get(v) else { throw SyncError.unreadable }
            return out
        }
        func flag(_ v: SyncValue) -> Bool? { if case .bool(let b) = v { b } else { nil } }
        (c.blockDoT, c.blockDoH) = (try read(Self.dotKey, \.string), try read(Self.dohKey, \.string))
        (c.dohCanary, c.sniffSNI) = (try read(Self.canaryKey, flag), try read(Self.sniffKey, flag))
        var all = DNSLists()
        for l in Self.lists {
            all[keyPath: l.kind.path] = try read(l.key) { v in
                guard case .array(let a) = v, a.allSatisfy({ $0.string != nil }) else { return nil }
                return v.strings
            }
        }
        c.dnsLists = all.isEmpty ? nil : all
    }
}
