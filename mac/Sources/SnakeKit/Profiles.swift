import Foundation

/// Editing profiles: named sets of the shared policies, switched by router.
extension ClientConfig {
    /// Adds a profile with a free id and returns it.
    @discardableResult
    public mutating func addProfile(name: String) -> Profile {
        let p = Profile(id: (profiles.map(\.id).max() ?? 0) + 1, name: name)
        profiles.append(p)
        return p
    }

    /// Removes a profile; a default or pick that named it is cleared.
    public mutating func removeProfile(id: Int) {
        profiles.removeAll { $0.id == id }
        if defaultProfile == id { defaultProfile = nil }
        if profilePick == id { profilePick = nil }
    }

    /// The profiles that use a policy, by id.
    public func profiles(using policyID: Int) -> Set<Int> {
        Set(profiles.filter { $0.policies.contains(policyID) }.map(\.id))
    }

    /// Puts a policy in exactly these profiles.
    public mutating func setProfiles(_ ids: Set<Int>, for policyID: Int) {
        for i in profiles.indices {
            let has = profiles[i].policies.contains(policyID)
            if ids.contains(profiles[i].id) && !has {
                profiles[i].policies.append(policyID)
            } else if !ids.contains(profiles[i].id) && has {
                profiles[i].policies.removeAll { $0 == policyID }
            }
        }
    }

    /// Links a router to a profile (nil: to none). A router is linked to
    /// one profile at most, so it leaves any other.
    public mutating func link(router key: String, to profileID: Int?) {
        for i in profiles.indices {
            profiles[i].routers.removeAll { $0 == key }
            if profiles[i].id == profileID { profiles[i].routers.append(key) }
        }
    }

    /// The profile a router is linked to.
    public func profile(linkedTo key: String) -> Profile? {
        profiles.first { $0.routers.contains(key) }
    }

    /// The profile that runs at a place (nil key: away), as the helper
    /// decides it (config.ProfileAt): a pick by hand, else the router's
    /// profile, else the default. nil: every policy runs.
    public func profileAt(router key: String?) -> Profile? {
        guard !profiles.isEmpty else { return nil }
        if let pick = profilePick, let p = profiles.first(where: { $0.id == pick }) { return p }
        if let key, let p = profile(linkedTo: key) { return p }
        if let d = defaultProfile { return profiles.first { $0.id == d } }
        return nil
    }
}
