import Foundation

/// Privacy options that reach past the policy that has them. What such a
/// policy refuses (snake-core decide.leak) is refused before its sites are
/// looked at: when it names no apps, for every app, and so also for the
/// policies below it, whose own switch may be off. The policies above it take
/// their connections first and are not affected.
///
/// The other options (name server, plain DNS for browsers, calls) are only
/// about a policy's own traffic. The same in Kotlin and C#.
public enum WideOption: CaseIterable, Sendable {
    case dnsOverTLS, dnsOverHTTPS, quic, ipv6

    func isBlocked(by leak: Leak) -> Bool {
        switch self {
        case .dnsOverTLS: leak.blockDoT == true
        case .dnsOverHTTPS: leak.blockDoH == true
        case .quic: leak.blockQUIC == true
        case .ipv6: leak.ipv6 == "block"
        }
    }
}

/// Whose options an editor shows.
public enum LeakOwner: Equatable, Sendable {
    /// Every policy that has the exit while the profile of this place runs.
    case exit(String)
    /// One followed from a router, which has its own.
    case policy(Int)
}

extension ClientConfig {
    /// Why an option that is off here is blocked all the same, in a sentence.
    /// nil: it is not. key: the saved router the device is at.
    public func stillBlocked(_ option: WideOption, for owner: LeakOwner, at key: String?) -> String? {
        let profile = profileAt(router: key)?.id
        func isOwn(_ p: Policy) -> Bool {
            switch owner {
            case .exit(let id): exitID(of: p, in: profile) == id
            case .policy(let id): p.id == id
            }
        }
        var above: [Policy] = [], by: [Policy] = [], hit: [Policy] = [], own = 0, open = true
        for p in policies {
            if isOwn(p) {
                own += 1
                let reaching = above.filter { $0.reaches(p) }
                if !reaching.isEmpty { hit.append(p) }
                for b in reaching where !by.contains(where: { $0.id == b.id }) { by.append(b) }
            } else if open, blocksForAll(p, option, in: profile, at: key) {
                above.append(p)
            }
            // Nothing gets past this one, so none below it counts.
            if p.takesEverything, folderOn(p), isOn(p.id, in: profile) { open = false }
        }
        guard !hit.isEmpty else { return nil }
        func names(_ list: [Policy]) -> String { list.map { "“\($0.name)”" }.joined(separator: ", ") }
        return hit.count == own ? tr("Still blocked because of a policy higher in the list: \(names(by))")
            : tr("Still blocked for \(names(hit)) because of a policy higher in the list: \(names(by))")
    }

    /// The policy runs, uses a tunnel here and blocks this for every app.
    private func blocksForAll(_ p: Policy, _ option: WideOption, in profile: Int?, at key: String?) -> Bool {
        guard folderOn(p), isOn(p.id, in: profile) else { return false }
        let now = effective(p, in: profile)
        guard option.isBlocked(by: now.leak ?? Leak()) else { return false }
        let kind = place(of: now, at: key).kind
        return (kind == .tunnel || kind == .via) && coversEveryApp(p)
    }

    /// Not when it names apps, or has nothing but sites for single apps
    /// (snake-core decide: policy.base).
    private func coversEveryApp(_ p: Policy) -> Bool {
        guard p.coveredApps.isEmpty else { return false }
        if p.allTraffic == true { return true }
        let lists = ruleLists.filter { p.lists.contains($0.name) }
        // Of rules in version 2 only this is told: they are for all while none of
        // them asks who connects.
        if Hiss.isHiss(p.domains) {
            return !(p.domains + lists.flatMap(\.domains)).contains { l in ["app(", "device(", "group(", "app:", "app["].contains(where: l.contains) }
        }
        func acts(_ line: String) -> Bool { !line.isEmpty && !line.hasPrefix("#") && !line.hasPrefix("!") && !line.isForOneApp }
        if !p.asns.isEmpty || p.domains.contains(where: acts) || p.cidrs.contains(where: acts) { return true }
        if lists.contains(where: { !$0.asns.isEmpty || $0.domains.contains(where: acts) || $0.cidrs.contains(where: acts) }) { return true }
        return p.apps.isEmpty && !p.domains.contains(where: \.isForOneApp) && !lists.contains { $0.domains.contains(where: \.isForOneApp) }
    }
}

extension Policy {
    /// Every connection of every app.
    fileprivate var takesEverything: Bool {
        allTraffic == true && allTrafficRules != true && coveredApps.isEmpty && excludeApps.isEmpty
    }

    /// Without those that it only gives a name ([tag=a;route=false]:).
    fileprivate var coveredApps: [String] {
        apps.filter { $0.range(of: #"^\s*\[[^\]]*\broute\s*=\s*(false|0)\s*[;,\]]"#, options: [.regularExpression, .caseInsensitive]) == nil }
    }

    /// Not when it leaves out all the apps the other one is about.
    fileprivate func reaches(_ other: Policy) -> Bool {
        let apps = other.coveredApps, out = excludeApps.map(\.withoutOptions)
        return apps.isEmpty || !apps.allSatisfy { out.contains($0.withoutOptions) }
    }
}

extension String {
    /// app[tag=a]:SITE or app:(APP):SITE.
    fileprivate var isForOneApp: Bool {
        // Most lines are something else, and a list can have very many.
        guard utf8.prefix(2).contains(where: { $0 | 0x20 == UInt8(ascii: "a") }) else { return false }
        return range(of: #"^!?app(\[|:\s*\()"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The app without its name for rules ([tag=a]:).
    fileprivate var withoutOptions: String {
        replacingOccurrences(of: #"^\s*\[[^\]]*\]:\s*"#, with: "", options: .regularExpression)
    }
}
