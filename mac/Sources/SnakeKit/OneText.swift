import Foundation

// From version 2.1 of the rules on a policy has one text (snake-hiss VERSION-2.1.md, 8):
// its MITM rules stand in it, in "@place mitm { }", and rule lists can have some too. The
// app does not read the rules. What it looks for here are only lines that begin with @ and
// the { } around them. Where that is not certain it says so, and the helper decides.

extension Hiss {
    /// The line that says the version with one text.
    public static let newHead = "@rules 2.1"
    /// The helper's word for it: all of 2.1 is there.
    public static let oneFeature = "hiss_extensions"
    static let blockStart = "@place mitm {"
    /// Each place with a block, from version 2.2 on also that of the apps.
    static let blockStarts = [blockStart, "@place policy {", "@place app {"]

    /// Version 2.1 or a later one, as config.IsNewer of the core.
    public static func isNewer(text: String) -> Bool {
        let first = head(of: text)
        return first.hasPrefix("@rules") && words(first) != ["@rules", "2"]
    }
    public static func isNewer(_ lines: [String]) -> Bool { lines.first { !bare($0).isEmpty }.map { isNewer(text: $0) } ?? false }

    /// A MITM tab without anything in it, notes included.
    public static func hasNone(_ sites: String) -> Bool { isOnlyHead(sites) || sites.allSatisfy(\.isWhitespace) }

    /// The versions of two texts differ: what was typed in one cannot be undone in the other.
    public static func differ(_ a: String, _ b: String) -> Bool { isHiss(text: a) != isHiss(text: b) || isNewer(text: a) != isNewer(text: b) }

    static func words(_ line: String) -> [String] { line.split(whereSeparator: { $0.isWhitespace }).map(String.init) }

    /// It may have MITM rules. Never false where it has some: only so is their place named,
    /// however the line is written. The helper lets go of what need not wait.
    static func placesMITM(_ lines: [String]) -> Bool {
        isNewer(lines) && lines.contains { l in
            l.contains("mitm") && !bare(l).hasPrefix("#")
        }
    }

    public static func placesMITM(text: String) -> Bool { isNewer(text: text) && text.contains("mitm") && placesMITM(text.components(separatedBy: "\n")) }

    /// A line that says for which place all rules of its text are.
    static func isPlaceLine(_ line: String) -> Bool {
        let w = words(line.components(separatedBy: "#")[0])
        return w == ["@place", "mitm"] || w == ["@place", "policy"] || w == ["@place", "app"]
    }

    /// Where the blocks for MITM rules are, each from its first line to its }. nil: that
    /// is not certain, or a line says the place of the whole text.
    static func blocks(_ lines: [String]) -> [ClosedRange<Int>]? {
        guard !lines.contains(where: isPlaceLine) else { return nil }
        var out: [ClosedRange<Int>] = [], start: Int?, isMITM = false, depth = 0
        for (i, l) in lines.enumerated() {
            let t = bare(l)
            guard !t.isEmpty, !t.hasPrefix("#") else { continue }
            if t.hasPrefix("@place") {
                guard depth == 0, start == nil, blockStarts.contains(words(t).joined(separator: " ")) else { return nil }
                (start, isMITM) = (i, words(t)[1] == "mitm")
            }
            let braces = t.contains("{") || t.contains("}")
            // In a text, a pattern or a note a { means nothing.
            if braces, t.contains(where: { "'\"#/`".contains($0) }) { return nil }
            depth += t.count { $0 == "{" } - t.count { $0 == "}" }
            if depth < 0 { return nil }
            if depth == 0, let s = start {
                guard t == "}" else { return nil }
                if isMITM { out.append(s...i) }
                start = nil
            }
        }
        return depth == 0 ? out : nil
    }

    /// The lines that are not MITM rules; nil: that is not certain.
    static func withoutMITM(_ lines: [String]) -> [String]? {
        guard isNewer(lines), lines.contains(where: { bare($0).hasPrefix("@place") }) else { return lines }
        guard let blocks = blocks(lines) else { return nil }
        return lines.enumerated().filter { i, _ in !blocks.contains { $0.contains(i) } }.map(\.element)
    }

    /// The lines with MITM rules, to look at; all, where that is not certain.
    static func onlyMITM(_ lines: [String]) -> [String] {
        guard let blocks = blocks(lines) else { return lines.filter(isRule) }
        return blocks.flatMap { lines[$0.lowerBound...$0.upperBound] }.filter(isRule).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// The rules with MITM rules more: in the last block for them, else in a new one.
    static func addingMITM(_ new: [String], to lines: [String]) -> [String] {
        if let place = lines.first(where: isPlaceLine), words(place)[1] == "mitm" { return new.reduce(lines) { adding($1, to: $0) } }
        let set = new.map { "  " + $0 }
        if let last = blocks(lines)?.last { return Array(lines[..<last.upperBound]) + set + Array(lines[last.upperBound...]) }
        return ([blockStart] + set + ["}"]).reduce(lines) { adding($1, to: $0) }
    }

    /// What goes in the place of a text that is pasted into rules in version 2.1 and says
    /// its place in a line: a block, so that its rules are for that place, also below
    /// others. nil: it goes in as it is.
    /// - Parameter range: what it replaces, in UTF-16 units.
    public static func pasted(_ new: String, into text: String, at range: NSRange) -> String? {
        guard new.contains("@place"), isNewer(text: text) else { return nil }
        var lines = new.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        // Above it only the version and notes can stand.
        guard let at = lines.firstIndex(where: { isRule($0) || isPlaceLine($0) }), isPlaceLine(lines[at]) else { return nil }
        let ns = text as NSString
        guard range.location >= 0, NSMaxRange(range) <= ns.length else { return nil }
        let before = ns.substring(to: range.location), after = ns.substring(from: NSMaxRange(range))
        // The whole text is replaced: there the line can stay. In a block no other one can be.
        guard isHiss(text: before), before.contains("\n"), before.count(where: { $0 == "{" }) == before.count(where: { $0 == "}" }) else { return nil }
        let head = words(lines[at]).prefix(2).joined(separator: " ") + " {"
        lines.remove(at: at)
        lines.removeAll { isHiss([$0]) }
        while lines.first.map({ bare($0).isEmpty }) == true { lines.removeFirst() }
        while lines.last.map({ bare($0).isEmpty }) == true { lines.removeLast() }
        let block = ([head] + lines.map { $0.isEmpty ? "" : "  " + $0 } + ["}"]).joined(separator: "\n")
        func breaks(_ s: String) -> Bool { s.reversed().first { $0 != " " && $0 != "\t" }.map { $0 == "\n" } ?? true }
        return (breaks(before) ? "" : "\n") + block + (after.isEmpty || after.hasPrefix("\n") ? "" : "\n")
    }
}

/// Rules of version 2 as one text of version 2.1 (POST /v1/rules/upgrade). Nothing is
/// saved by that.
public struct RuleUpgrade: Codable, Equatable, Sendable {
    public var text: String
    @NullAsEmpty public var notes: [RuleConversion.Note] = []
    /// How many rules are only comments.
    public var lost: Int

    public init(text: String, notes: [RuleConversion.Note] = [], lost: Int = 0) {
        (self.text, self.lost) = (text, lost)
        self.notes = notes
    }
}

/// A policy in version 2, which its editor shows as one text. It is saved that way only
/// when something of it is changed.
public struct ShownAsOne: Equatable, Sendable {
    /// The two texts as they are saved.
    public let rules: String, sites: String
    public let shown: RuleUpgrade

    /// nil: it is not to be shown so, as rules would be lost.
    public init?(rules: String, sites: String, _ upgrade: RuleUpgrade) {
        guard upgrade.lost == 0, Hiss.isNewer(text: upgrade.text) else { return nil }
        (self.rules, self.sites, shown) = (rules, sites, upgrade)
    }

    /// The texts to save for these: as they were, while nothing is changed in them.
    public func saved(_ rules: String, _ sites: String) -> (rules: String, sites: String) {
        rules == shown.text && sites.isEmpty ? (self.rules, self.sites) : (rules, sites)
    }
}

extension HelperStatus {
    /// Version 2.1 of the rules can be chosen.
    public var offersOneText: Bool { knows(Hiss.oneFeature) }
}

extension Policy {
    /// Its own text may have MITM rules.
    public var placesMITM: Bool { Hiss.placesMITM(domains) }

    /// For the end of an edit: with nothing left that could wait, nothing waits. Rules of
    /// the lists of a policy in version 2 are not seen from here, so there the helper sees
    /// to it.
    mutating func settleHold() {
        if !hasMITM, !placesMITM, !(isHiss && !lists.isEmpty) { useMITM() }
    }
}

extension ClientConfig {
    /// Those of the rule lists with these names that may have MITM rules.
    func placing(_ names: [String]) -> [String] {
        names.filter { n in ruleLists.contains { $0.name == n && Hiss.placesMITM($0.domains) } }
    }

    /// Rules in version 2.1, of the policy or of its lists, may open sites.
    public func placesMITM(_ p: Policy) -> Bool {
        p.placesMITM || p.isHiss && !placing(p.lists).isEmpty
    }

    /// The lists with MITM rules that a policy did not use before: it asks once whether it
    /// uses these too.
    public func newMITM(of p: Policy, since old: Policy?) -> [String] {
        guard p.from == nil, p.isHiss, p.mitmHeld != true else { return [] }
        return placing(p.lists).filter { old?.lists.contains($0) != true }
    }

    /// What waits in these settings since an editor opened the policy still waits after its
    /// save: nobody saw it there, or it is not what the person said yes to.
    /// - Parameter opened: the settings that the editor began with.
    public func keepHold(_ p: inout Policy, since opened: ClientConfig?) {
        guard p.from == nil, p.mitmHeld != true, let now = policies.first(where: { $0.id == p.id }), now.mitmHeld == true,
              p.hasMITM || placesMITM(p) else { return }
        let old = opened?.policies.first { $0.id == p.id }
        let asSeen = p.lists.allSatisfy { rules(inList: $0) == opened?.rules(inList: $0) }
            && p.mitmLists.allSatisfy { n in mitmLists.first { $0.name == n }?.lines == opened?.mitmLists.first { $0.name == n }?.lines }
        if old?.mitmHeld != true || !asSeen { (p.mitmHeld, p.mitmAgreed) = (true, placesMITM(p) ? nil : now.mitmAgreed) }
    }

    /// The policies that use a list wait with their MITM rules until the person says yes:
    /// the list has some, or "*" in their own stands for other sites now.
    /// The helper lets go of those for which nothing changed, and says what goes on
    /// meanwhile.
    mutating func holdMITM(usingList name: String) {
        for i in policies.indices where policies[i].from == nil && policies[i].mitmHeld != true && policies[i].lists.contains(name) && placesMITM(policies[i]) {
            (policies[i].mitmHeld, policies[i].mitmAgreed) = (true, nil)
        }
    }

    /// The helper says what becomes of rules that wait: these settings are read again once
    /// they are saved.
    public var asksAboutHolds: Bool { policies.contains { $0.mitmHeld == true && $0.mitmAgreed == nil } }
}
