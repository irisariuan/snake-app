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

extension FlowRecord {
    /// A policy's rule can change where such a connection goes. Not for what
    /// is refused for all apps. Of a lookup the record can name a later
    /// policy than the one that decides about the connection.
    public var canChangePolicies: Bool {
        !isLookup && !(verdict.matched && verdict.policy == nil)
    }
}

extension ClientConfig {
    /// The policies that a connection's rule can be added to, so that they
    /// take connections like it, and only those more. Left out are policies
    /// - that come after the one that takes it now: they are not asked;
    /// - that are off;
    /// - that leave it out: an exception wins over a rule;
    /// - where one more rule would narrow what they take: sites in a policy
    ///   for whole apps, or the other way round;
    /// - that take all traffic, or belong to a router.
    /// all: every rule of the connection, as an exception for its address
    /// counts for its site too.
    public func uses(of rule: RecordRule, all: [RecordRule] = [], taker: Int?, profile: Int?) -> [RuleUse] {
        guard let line = PolicyRules.parse(rule.text).first, line.problem == nil else { return [] }
        let lines = Self.lines(rule, all)
        return policies[..<firstTaker(of: lines, taker: taker, profile: profile)].compactMap { p in
            guard p.from == nil, p.allTraffic != true, runs(p, in: profile), !leaves(p, out: lines) else { return nil }
            var changed = p
            if p.isHiss {
                // An app's rule is one more there: it does not narrow the others.
                guard p.apps.isEmpty, p.excludeApps.isEmpty, p.takesSites, let new = Hiss.line(line), !p.domains.contains(where: Hiss.isPlaceLine) else { return nil }
                changed.domains = Hiss.adding(new, to: p.sayingVersion.domains)
                return RuleUse(rule: rule, policy: changed, isNew: false, before: nil)
            }
            switch line.kind {
            case .app:
                guard p.takesApps, !p.narrowsApps else { return nil }
                changed.apps.append(line.value)
            case .site, .address:
                guard p.apps.isEmpty, p.excludeApps.isEmpty, p.takesSites else { return nil }
                if line.kind == .site { changed.domains.append(line.value) } else { changed.cidrs.append(line.value) }
            default: return nil
            }
            return RuleUse(rule: rule, policy: changed, isNew: false, before: nil)
        }
    }

    /// A new policy with only this rule.
    public func newUse(of rule: RecordRule, all: [RecordRule] = [], taker: Int?, profile: Int?, intercepts: Bool) -> RuleUse {
        var p = newPolicy(intercepts: intercepts)
        p.name = rule.subject
        _ = PolicyRules.apply(PolicyRules.parse(rule.text), to: &p)
        let at = firstTaker(of: Self.lines(rule, all), taker: taker, profile: profile)
        return RuleUse(rule: rule, policy: p, isNew: true, before: at < policies.count ? policies[at].id : nil)
    }

    /// The place of the policy that takes such a connection now: the one that
    /// took it (taker), or one before it that has got a rule for it since.
    private func firstTaker(of lines: [PolicyRules.Line], taker: Int?, profile: Int?) -> Int {
        policies.firstIndex { p in
            p.id == taker || runs(p, in: profile) && lines.contains { p.takes($0) } && !leaves(p, out: lines)
        } ?? policies.count
    }

    private static func lines(_ rule: RecordRule, _ all: [RecordRule]) -> [PolicyRules.Line] {
        ([rule] + all).compactMap { PolicyRules.parse($0.text).first }
    }

    /// The policy, or a rule list it uses, leaves such a connection out.
    private func leaves(_ p: Policy, out lines: [PolicyRules.Line]) -> Bool {
        let texts = [p.domains] + p.lists.compactMap { name in ruleLists.first { $0.name == name }?.domains }
        // A ! among MITM rules leaves nothing out of the policy.
        let sites = texts.flatMap { Hiss.withoutMITM($0) ?? $0 }
        // In version 2 such a line can have spaces in front and a note behind it.
        let exceptions = sites.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("!") }
            .map { $0.components(separatedBy: " #")[0] }
        return lines.contains { p.leavesOut($0, exceptions) }
    }

    private func runs(_ p: Policy, in profile: Int?) -> Bool { folderOn(p) && isOn(p.id, in: profile) }

    /// Adds a new policy before another one, so that it is asked first. In a
    /// folder that the other one is not in, it goes to that folder's end.
    public mutating func add(_ p: Policy, before other: Int?) {
        guard let other, var at = policies.firstIndex(where: { $0.id == other }) else {
            policies.append(p)
            return
        }
        let chain = folderChain(policies[at].folder).map(\.name)  // innermost first
        // Before the whole folder that holds the other one, where this one
        // is not in it.
        let around: String?
        if let own = p.folder {
            guard let i = chain.firstIndex(of: own) else {
                policies.append(p)
                return
            }
            around = i > 0 ? chain[i - 1] : nil
        } else {
            around = chain.last
        }
        if let around {
            while at > 0, folder(policies[at - 1].folder, isIn: around) { at -= 1 }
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
        !asns.isEmpty || !lists.isEmpty || !cidrs.isEmpty || domains.contains { SitePattern.isPlain($0) } || !plainInHiss.isEmpty
    }

    /// Of rules in version 2, the lines that are a site or an address and nothing
    /// else. None where some count only in an if { }: which ones is not read.
    private var plainInHiss: [String] {
        guard Hiss.isHiss(domains), let domains = Hiss.withoutMITM(domains), !domains.contains(where: { $0.contains("{") || Hiss.isPlaceLine($0) }) else { return [] }
        return domains.map { $0.components(separatedBy: " #")[0].trimmingCharacters(in: .whitespaces) }.filter { SitePattern.isPlain($0) || PolicyRules.isAddress($0) }
    }

    /// One of its rules says that it takes this. Only plain rules are read:
    /// not lists, network numbers and patterns.
    fileprivate func takes(_ line: PolicyRules.Line) -> Bool {
        if Hiss.isHiss(domains) {
            guard apps.isEmpty else { return false }
            return plainInHiss.contains { line.kind == .address ? PolicyRules.range($0, contains: line.value) : line.kind == .site && SitePattern.isPlain($0) && SitePattern.covers($0, line.value) }
        }
        return switch line.kind {
        case .app: !narrowsApps && apps.contains(line.value)
        case .site: apps.isEmpty && domains.contains { SitePattern.isPlain($0) && SitePattern.covers($0, line.value) }
        case .address: apps.isEmpty && cidrs.contains { PolicyRules.range($0, contains: line.value) }
        default: false
        }
    }

    /// It leaves this out, or may: an exception that is no plain name or
    /// address is not read, and counts too.
    fileprivate func leavesOut(_ line: PolicyRules.Line, _ exceptions: [String]) -> Bool {
        if line.kind == .app { return !excludeApps.isEmpty }
        return exceptions.contains { rule in
            var out = rule.dropFirst().trimmingCharacters(in: .whitespaces)
            for word in ["cidr:", "ip:"] where out.hasPrefix(word) { out.removeFirst(word.count) }
            if PolicyRules.isAddress(out) { return line.kind == .address && PolicyRules.range(out, contains: line.value) }
            guard SitePattern.isPlain(out) else { return true }
            return line.kind == .site && SitePattern.covers(out, line.value)
        }
    }
}

private enum SitePattern {
    /// "example.com": a name and nothing else.
    static func isPlain(_ rule: String) -> Bool {
        rule.contains(".") && rule.allSatisfy { $0.isLetter || $0.isNumber || "-._".contains($0) }
    }

    /// A name stands for the names under it too.
    static func covers(_ rule: String, _ site: String) -> Bool {
        let rule = rule.lowercased(), site = site.lowercased()
        return site == rule || site.hasSuffix("." + rule)
    }
}
