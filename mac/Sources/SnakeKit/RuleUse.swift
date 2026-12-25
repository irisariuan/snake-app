import Foundation

/// A policy as its editor opens it from Activity: with the rule of a
/// connection added, not saved yet.
public struct RuleUse: Identifiable, Equatable, Sendable {
    public let rule: RecordRule
    public let policy: Policy
    public let isNew: Bool
    /// A new policy goes before this one, which takes the connection now: the
    /// first policy that matches decides.
    public let before: Int?
    public var id: String { "\(policy.id) \(rule.text)" }
}

extension ClientConfig {
    /// The policies that a connection's rule can be added to, so that they
    /// take connections like it, and only those more. Left out are policies
    /// - that come after the one that takes it now: they are not asked;
    /// - that are off;
    /// - where one more rule would narrow what they take: sites in a policy
    ///   for whole apps, or the other way round;
    /// - that take all traffic, or belong to a router.
    public func uses(of rule: RecordRule, taker: Int?, profile: Int?) -> [RuleUse] {
        guard let line = PolicyRules.parse(rule.text).first, line.problem == nil else { return [] }
        let end = policies.firstIndex { $0.id == taker } ?? policies.count
        return policies[..<end].compactMap { p in
            guard p.from == nil, p.allTraffic != true, folderOn(p), isOn(p.id, in: profile) else { return nil }
            switch line.kind {
            case .app: guard p.takesApps, !p.narrowsApps else { return nil }
            case .site, .address: guard p.apps.isEmpty, p.excludeApps.isEmpty, p.takesSites else { return nil }
            default: return nil
            }
            var changed = p
            let lines = PolicyRules.parse(PolicyRules.text(of: p)).filter { $0.kind != .blank }
            guard !lines.contains(where: { $0.kind == line.kind && $0.value == line.value }),
                  !p.excludeApps.contains(line.value), !p.domains.contains("!" + line.value), !p.cidrs.contains("!" + line.value) else { return nil }
            switch line.kind {
            case .app: changed.apps.append(line.value)
            case .address: changed.cidrs.append(line.value)
            default: changed.domains.append(line.value)
            }
            return RuleUse(rule: rule, policy: changed, isNew: false, before: nil)
        }
    }

    /// A new policy with only this rule.
    public func newUse(of rule: RecordRule, taker: Int?, intercepts: Bool) -> RuleUse {
        var p = newPolicy(intercepts: intercepts)
        p.name = rule.subject
        _ = PolicyRules.apply(PolicyRules.parse(rule.text), to: &p)
        return RuleUse(rule: rule, policy: p, isNew: true, before: taker)
    }

    /// Adds a new policy before another one, so that it is asked first. In
    /// another folder it goes to the end of that folder.
    public mutating func add(_ p: Policy, before other: Int?) {
        guard let other, var at = policies.firstIndex(where: { $0.id == other }),
              p.folder == nil || p.folder == policies[at].folder
        else {
            policies.append(p)
            return
        }
        // Not into the middle of a folder it is not in.
        if p.folder == nil, let root = folderChain(policies[at].folder).last?.name {
            while at > 0, folder(policies[at - 1].folder, isIn: root) { at -= 1 }
        }
        policies.insert(p, at: at)
    }
}

extension Policy {
    /// It takes an app whole: with only rules that leave apps out, one app
    /// would change what it is for.
    fileprivate var takesApps: Bool { apps.contains { PolicyRules.optionsEnd($0) == nil } }

    /// It has rules besides its apps, so it does not take them whole.
    fileprivate var narrowsApps: Bool {
        !domains.isEmpty || !asns.isEmpty || !cidrs.isEmpty || !lists.isEmpty
    }

    /// It has a rule that takes a site or address: with only exceptions and
    /// commands (drop:, redirect:), one site would change what it is for.
    fileprivate var takesSites: Bool {
        !asns.isEmpty || !lists.isEmpty || cidrs.contains { !$0.hasPrefix("!") }
            || domains.contains { d in d.contains(".") && d.allSatisfy { $0.isLetter || $0.isNumber || "-.*_".contains($0) } }
    }
}
