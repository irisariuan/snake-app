import Foundation

/// The parts of a policy (or folder, list, profile) that change on their
/// own: two devices can change different ones of the same policy, and both
/// changes stay. Fields that mean something only together are one part.
struct SyncUnits: Equatable {
    var parts: [String: SyncValue] = [:]

    private static let way = ["action", "via", "via_fallback"]
    private static let wayOfExit = ["kind", "router", "router_policy", "router_tunnel", "fallback"]
    private static let leak: [String: String] = [
        "dns_server": "dns", "dns_protocol": "dns", "dns_tls_name": "dns", "dns_doh_path": "dns",
        "block_dot": "dot", "own_dot": "dot", "block_doh": "doh", "own_doh": "doh",
    ]

    init(_ fields: SyncFields) {
        // A policy from before exits has a router_policy of its own.
        let isExit = fields["kind"] != nil || fields["router"] != nil
        for (k, v) in fields {
            switch k {
            case "leak":
                for (field, v) in v.fields ?? [:] { add(field, v, to: "leak/" + (Self.leak[field] ?? field)) }
            case "at_routers":
                for (key, v) in v.fields ?? [:] { parts["at_routers/" + key] = v }
            case "exits":
                for (key, v) in v.fields ?? [:] { parts["exits/" + key] = v }
            case _ where Self.way.contains(k) || isExit && Self.wayOfExit.contains(k):
                add(k, v, to: "way")
            default:
                parts[k] = v
            }
        }
    }

    private mutating func add(_ field: String, _ value: SyncValue, to part: String) {
        var o = parts[part]?.fields ?? [:]
        o[field] = value
        parts[part] = .object(o)
    }

    var fields: SyncFields {
        var out: SyncFields = [:], leak: SyncFields = [:], places: SyncFields = [:], exits: SyncFields = [:]
        for (k, v) in parts {
            if k == "way" {
                out.merge(v.fields ?? [:]) { a, _ in a }
            } else if k.hasPrefix("leak/") {
                leak.merge(v.fields ?? [:]) { a, _ in a }
            } else if k.hasPrefix("at_routers/") {
                places[String(k.dropFirst("at_routers/".count))] = v
            } else if k.hasPrefix("exits/") {
                exits[String(k.dropFirst("exits/".count))] = v
            } else {
                out[k] = v
            }
        }
        if !leak.isEmpty { out["leak"] = .object(leak) }
        if !places.isEmpty { out["at_routers"] = .object(places) }
        if !exits.isEmpty { out["exits"] = .object(exits) }
        return out
    }

    subscript(_ part: String) -> SyncValue? {
        get { parts[part] }
        set { parts[part] = newValue }
    }

    /// Where the traffic goes.
    static func isPlace(_ part: String) -> Bool {
        part == "way" || part == "other_routers" || part.hasPrefix("at_routers/") || part == "exit" || part.hasPrefix("exits/")
    }

    /// Which traffic the policy takes.
    static let takes: Set<String> = ["all_traffic", "apps", "exclude_apps", "domains", "asns", "cidrs", "lists"]

    /// What it opens of that.
    static let opens: Set<String> = ["mitm", "mitm_lists", "mitm_auto", "content"]

    /// Somewhere the traffic goes out as it is.
    /// - Parameter exits: those that do so.
    func goesDirect(_ exits: Set<String>) -> Bool {
        parts.contains { k, v in
            Self.isPlace(k) && (v.string.map(exits.contains) ?? false) || Self.isPlace(k) && ["direct", "router_decides"].contains(v.fields?.text("action"))
        }
    }

    /// In version 2. A policy without rules of its own can have only its MITM tab
    /// in it.
    var isHiss: Bool { ["domains", "mitm"].contains { Hiss.isHiss(parts[$0]?.strings ?? []) } }

    /// How the rules say what a policy takes: in version 1, in version 2, or from version
    /// 2.2 on with its rule lists and apps in the text.
    var form: Int { Hiss.isNewer22(parts["domains"]?.strings ?? []) ? 3 : isHiss ? 2 : 1 }

    /// A site line for a tag of the policy's apps means nothing without them.
    var usesTags: Bool { (parts["domains"]?.strings ?? []).contains { $0.range(of: "tag=", options: .caseInsensitive) != nil } }
}
