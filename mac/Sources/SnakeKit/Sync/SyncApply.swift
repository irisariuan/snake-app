import Foundation

extension SyncRound {
    /// The document as this device's settings: its own tunnels in place of
    /// the document's, and what it lacks said in `missing`.
    static func applied(_ doc: SyncDoc, to config: ClientConfig, links: [String: String]) -> ClientConfig {
        var c = config
        let brought = FromRouters(c)
        let tunnels = Set(c.tunnels.map(\.id)), routers = Set(c.routers.map(\.key))

        /// A policy, folder or the global settings in this device's words.
        func here(_ fields: SyncFields) -> SyncFields {
            var f = fields, own: [String] = [], missing: [Missing] = []
            for ref in fields.texts("tunnels") {
                if let id = links[ref], tunnels.contains(id) {
                    if !own.contains(id) { own.append(id) }
                } else {
                    let t = doc.tunnels[ref]
                    missing.append(Missing(kind: Missing.tunnel, id: ref, name: t?.name.isEmpty == false ? t?.name : ref, type: t?.type))
                }
            }
            f.set("tunnels", own)
            if var places = f["at_routers"]?.fields {
                places = places.filter { routers.contains($0.key) }
                f["at_routers"] = places.isEmpty ? nil : .object(places)
            }
            var seen = Set<String>()
            for key in f.routersNamed where !routers.contains(key) && seen.insert(key).inserted {
                missing.append(Missing(kind: Missing.router, id: key, name: doc.routers[key].flatMap { $0.isEmpty ? nil : $0 } ?? RouterLink.fingerprint(of: key) ?? key))
            }
            f["missing"] = missing.isEmpty ? nil : .array(missing.map { .object(SyncFields(of: $0)) })
            return f
        }

        c.global = (try? here(doc.global).decoded(PolicySettings.self)).flatMap { $0.isEmpty ? nil : $0 }

        // Folders and lists: what a router brought stays.
        var folders = doc.folders.compactMap { try? here($0).decoded(Folder.self) }
        let names = Set(folders.map(\.name))
        folders += c.folders.filter { !names.contains($0.name) && brought.folders.contains($0.name) }
        c.ruleLists = doc.lists.compactMap { try? $0.decoded(RuleList.self) }.filter { !brought.lists.contains($0.name) }
            + c.ruleLists.filter { brought.lists.contains($0.name) }

        // Policies keep their number here, and the places among those of a router.
        let ids = Dictionary(c.policies.compactMap { p in p.uid.map { ($0, p.id) } }, uniquingKeysWith: { a, _ in a })
        var next = c.nextPolicyID
        var list = doc.policies.compactMap { f -> Policy? in
            var f = here(f)
            let id = f.text("uid").flatMap { ids[$0] } ?? next
            f["id"] = .int(Int64(id))
            if f["enabled"] == nil { f["enabled"] = .bool(false) }
            if f["name"] == nil { f["name"] = .string("") }
            guard let p = try? f.decoded(Policy.self) else { return nil }
            if id == next { next += 1 }
            return p
        }[...]
        var policies: [Policy] = []
        for p in c.policies {
            if brought.policies.contains(p.id) { policies.append(p) } else if let q = list.popFirst() { policies.append(q) }
        }
        c.policies = policies + list
        c.folders = folders
        c.groupFolders()

        // Profiles, with the switches of a router's policies as they are.
        let numbers = Dictionary(c.policies.compactMap { p in p.uid.map { ($0, p.id) } }, uniquingKeysWith: { a, _ in a })
        let had = c.profiles
        var nextProfile = (had.map(\.id).max() ?? 0) + 1
        var profiles: [Profile] = []
        for f in doc.profiles {
            guard let uid = f.text("uid") else { continue }
            let old = had.first { $0.uid == uid }
            var p = f
            p["id"] = .int(Int64(old?.id ?? nextProfile))
            p["policies"] = nil
            if p["name"] == nil { p["name"] = .string("") }
            guard var q = try? p.decoded(Profile.self) else { continue }
            if old == nil { nextProfile += 1 }
            q.routers = f.texts("routers").filter(routers.contains)
            q.policies = f.texts("policies").compactMap { numbers[$0] } + (old?.policies.filter(brought.policies.contains) ?? [])
            profiles.append(q)
        }
        let routersProfiles = had.filter { brought.profiles.contains($0.id) }
        let theirLinks = Set(profiles.flatMap(\.routers))
        c.profiles = profiles + routersProfiles.map { p in
            var p = p
            p.routers.removeAll(where: theirLinks.contains)
            return p
        }
        if !routersProfiles.contains(where: { $0.id == c.defaultProfile }) {
            c.defaultProfile = c.profiles.first { $0.uid != nil && $0.uid == doc.defaultProfile }?.id
        }
        if !c.profiles.contains(where: { $0.id == c.profilePick }) { c.profilePick = nil }

        // A policy that names no way this device can use, such as one that
        // only a router's policy carries, on a device that works alone.
        for i in c.policies.indices where !brought.policies.contains(c.policies[i].id) {
            let p = c.policies[i], uses = c.effective(p)
            if p.awayAction == .tunnel, uses.tunnels.isEmpty, (uses.missing ?? []).isEmpty,
               c.mode != Mode.connected || !c.routerCarries(p) {
                c.policies[i].missing = [Missing(kind: Missing.choice)]
            }
        }
        return c
    }
}
