import Foundation

/// Hiss, version 2 of the rule language (https://github.com/irisariuan/snake-hiss).
/// Rules whose first line is `@rules 2` are in it, all others are in version 1:
/// there is no setting beside them (snake-core shared/config/hiss.go).
///
/// `Policy.domains` and `RuleList.domains` hold such a text line by line, just as
/// it is written: also empty lines, comments and spaces in front. The app does not
/// read the language: colours, mistakes, the form and the conversion all come from
/// the helper.
public enum Hiss {
    /// The line that says the version.
    public static let head = "@rules 2"
    /// The helper's word for it (HelperStatus.features).
    public static let feature = "hiss"
    /// The same for the MITM tab.
    public static let tabFeature = "hiss_mitm"
    /// What the language can do.
    public static let guide = URL(string: "https://github.com/irisariuan/snake-hiss/blob/main/LANGUAGE.md")!
    public static var olderHelper: String { tr("The Snake that runs the policies is older and does not know version 2 of the rules. Update it first.") }

    /// As config.IsHiss of the core. A version that nobody knows yet counts too:
    /// the helper refuses it.
    public static func isHiss(_ lines: some Sequence<String>) -> Bool {
        for l in lines {
            let t = bare(l)
            if !t.isEmpty { return t.hasPrefix("@rules") }
        }
        return false
    }

    public static func isHiss(text: String) -> Bool { head(of: text).hasPrefix("@rules") }

    /// The first line that is not empty. Texts can be long, so only that is copied.
    static func head(of text: String) -> String {
        var rest = text[...]
        while true {
            let end = rest.unicodeScalars.firstIndex(of: "\n") ?? rest.endIndex
            let t = bare(rest[..<end])
            if !t.isEmpty || end == rest.endIndex { return t }
            rest = rest[rest.unicodeScalars.index(after: end)...]
        }
    }

    /// Without the mark that some editors put at the start of a file.
    static func bare(_ line: some StringProtocol) -> String {
        var s = String(line)
        if s.unicodeScalars.first == "\u{FEFF}" { s.unicodeScalars.removeFirst() }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The line says something: it is not empty, no comment, and neither says the version
    /// or the place of rules nor ends such a block.
    static func isRule(_ line: String) -> Bool {
        let t = bare(line)
        return !t.isEmpty && !t.hasPrefix("#") && !t.hasPrefix("@rules") && !t.hasPrefix("@place") && t != "}"
    }

    /// There is no line but the first one, not even a note.
    public static func isOnlyHead(_ text: String) -> Bool { isOnlyHead(text.components(separatedBy: "\n")) }

    static func isOnlyHead(_ lines: [String]) -> Bool {
        isHiss(lines) && lines.count { !bare($0).isEmpty } == 1
    }

    /// The spaces that the line at the cursor (in UTF-16 units) begins with, for the
    /// next one.
    public static func indent(of text: String, at cursor: Int) -> String {
        let ns = text as NSString, at = min(max(cursor, 0), ns.length)
        let start = ns.lineRange(for: NSRange(location: at, length: 0)).location
        return String(ns.substring(with: NSRange(location: start, length: at - start)).prefix { $0 == " " || $0 == "\t" })
    }

    /// Where the cursor (in UTF-16 units) stands when Format has made `new` of `old`: at the
    /// same sign, as it mostly changes blanks and line ends.
    public static func place(_ cursor: Int, in old: String, after new: String) -> Int {
        func blank(_ u: UInt16) -> Bool { u == 0x20 || u == 0x09 || u == 0x0A || u == 0x0D }
        let was = Array(old.utf16), now = Array(new.utf16), at = min(max(cursor, 0), was.count)
        let signs = was[..<at].count { !blank($0) }
        var n = 0, seen = 0
        while n < now.count, seen < signs {
            if !blank(now[n]) { seen += 1 }
            n += 1
        }
        // At the start of a word it stays there, and does not go to the end of the one before.
        if at < was.count, !blank(was[at]), at == 0 || blank(was[at - 1]) {
            while n < now.count, blank(now[n]) { n += 1 }
            return n
        }
        // Among blanks: in the same line, as far as there are as many.
        var lines = was[..<at].reversed().prefix { blank($0) }.count { $0 == 0x0A }
        var end = n
        while lines > 0, end < now.count, blank(now[end]) {
            end += 1
            if now[end - 1] == 0x0A { (lines, n) = (lines - 1, end) }
        }
        return n
    }

    /// How many lines say something. A rule can have several.
    public static func count(_ lines: some Sequence<String>) -> Int { lines.reduce(0) { $0 + (isRule($1) ? 1 : 0) } }

    /// How many rules for sites and addresses there are, in either version.
    public static func places(_ lines: [String]) -> Int { isHiss(lines) ? count(lines) : lines.count }

    /// How many MITM rules in version 2 stand beside the policy's other rules. Those that wait
    /// for a yes do not count, and the editor shows them apart.
    public static func mitmRules(_ p: Policy) -> Int { isHiss(p.mitm) && p.mitmHeld != true ? count(p.mitm) : 0 }

    /// A text that is taken just as it stands. In `"…"` a `\` stands before each
    /// sign that means something there.
    static func quoted(_ s: String) -> String {
        guard s.contains("'") else { return "'\(s)'" }
        return "\"" + s.map { #"\"$"#.contains($0) ? "\\\($0)" : String($0) }.joined() + "\""
    }

    /// A connection's rule from Activity (RecordRule), as a line of its own.
    static func line(_ rule: PolicyRules.Line) -> String? {
        switch rule.kind {
        case .site: rule.value
        case .app: "app(\(quoted(rule.value)))"
        case .address:
            // One address needs no length.
            rule.value.hasSuffix(rule.value.contains(":") ? "/128" : "/32") ? rule.value.components(separatedBy: "/")[0] : rule.value
        default: nil
        }
    }

    /// The rules with one more line at their end.
    static func adding(_ line: String, to lines: [String]) -> [String] {
        var out = lines
        while let last = out.last, last.trimmingCharacters(in: .whitespaces).isEmpty { out.removeLast() }
        return out + [line] + lines[out.count...]
    }

    /// The lines with a redirect.
    static func redirects(_ lines: [String]) -> [String] { lines.filter { isRule($0) && $0.contains("redirect") } }

    /// Whether rules name an extension, in quotation marks as its name stands in
    /// extension("…"), run("…") and from extension "…", or in a const that they use.
    static func asks(_ lines: [String], extension name: String) -> Bool {
        let code = lines.filter(isRule)
        guard code.contains(where: { $0.contains("extension") || $0.contains("run") }) else { return false }
        return code.contains { l in ["'\(name)'", "\"\(name)\""].contains { l.range(of: $0, options: .caseInsensitive) != nil } }
    }
}

// What the editors of the Mac and the iPhone say.
extension Hiss {
    static var olderForTab: String {
        tr("The Snake that runs the policies is older and does not know version 2 of the rules for the MITM tab. Update it first.")
    }

    static var noTabLists: String {
        tr("MITM rule lists are in version 1, and a policy in version 2 cannot use them yet. Copy their rules into the MITM tab and switch the lists off there first.")
    }

    static var notOnlyHere: String {
        tr("Rules in version 2 count together, so single ones cannot be only on this device. Take them out of that box, or keep the whole policy only here.")
    }

    /// Beside a list that a policy in version 1 cannot use.
    public static var listNeedsHiss: String { tr("In version 2 of the rules: only for policies in version 2.") }

    /// Under an editor.
    public static var help: String {
        tr("example.com is a site and its subdomains, and !example.com leaves one out. AS13335 is a network and 203.0.113.0/24 an address range. After -> stands what happens: ads.example.com -> drop blocks it. Conditions join with and, or and not: app(\"curl\") and example.com. A line that begins with # is a note. Everything is kept just as you write it.")
    }

    /// The same for version 2.1.
    public static var oneHelp: String {
        tr("Rules between @place mitm { and } are for HTTPS interception: a site there is opened with its subdomains, and Snake can read everything sent to it, passwords too. * is every site that the other rules here name, and ** is every site there is. example.com/ads -> drop blocks what is below a path, and !example.com leaves a site alone. The order of the lines does not count.")
    }

    /// What a policy does with what it blocks.
    public static var blockedHelp: String {
        tr("For drop and for a policy that blocks. Left unanswered, a connection opens and stays silent, so the app does not learn that it is blocked and waits. A rule can say it for itself: ads.example.com -> drop(reply: pretend), or refuse. drop(dns: true) refuses the lookup of the name too.")
    }

    public static var redirectHelp: String {
        tr("To connect to another server in place of a site’s own, write old.example.com -> redirect(new.example.com). The new server is asked for the old name and needs a certificate for it. Some apps use an address without looking up a name: **.example.com -> route(reverse_dns: true) matches the address’s own name too. Many addresses have no such name or only a general one, so do not rely on it alone.")
    }
}

extension Hiss {
    /// Under the box of the MITM tab.
    static var tabHelp: String {
        tr("A site on a line of its own is opened with its subdomains, and !example.com leaves one alone whatever else is listed. List only the sites you want to look into: Snake can read everything sent to them, passwords too. * is every site that this policy’s rules name, and ** is every site there is.")
    }

    /// What can stand after a site there.
    static var tabCommands: [String] {
        [tr("After -> stands what happens with a site’s traffic: example.com/ads -> drop blocks what is below a path, example.com -> record marks it in the live traffic, example.com -> replace(\"old\", \"new\") changes what the site sends, and example.com/api -> fake(\"not here\", status: 404) has Snake answer instead of the site."),
         tr("Conditions join with and, or and not: example.com and method == POST -> drop, or example.com and anywhere contains \"secret\" -> drop. The guide lists all of them, and what else a rule can do.")]
    }
}

extension Policy {
    /// Its rules are in version 2. Where it has no other rules than its MITM tab,
    /// that one says it: the two are always in the same version.
    var isHiss: Bool { Hiss.isHiss(domains) || Hiss.isHiss(mitm) }

    /// For an editor, whose box of rules says the version.
    public var sayingVersion: Policy {
        guard from == nil, Hiss.isHiss(mitm), domains.isEmpty, asns.isEmpty, cidrs.isEmpty else { return self }
        var p = self
        p.domains = [Hiss.head]
        return p
    }

    /// The tab of a policy that names no traffic counts for what no policy takes.
    /// Its first line alone would make it one whose rules take nothing.
    mutating func dropHead() {
        guard from == nil, Hiss.isHiss(mitm), Hiss.isOnlyHead(domains), allTraffic != true, apps.isEmpty, excludeApps.isEmpty, lists.isEmpty else { return }
        domains = []
    }
}

/// Rules of version 1 as the helper wrote them in version 2 (POST
/// /v1/rules/convert). Nothing is saved by that.
public struct RuleConversion: Codable, Equatable, Sendable {
    /// A rule that is not quite the same in version 2.
    public struct Note: Codable, Equatable, Sendable {
        /// As it was, and what there is to say.
        public var rule: String
        public var text: String
        /// It has no form in version 2, so it is only a comment there.
        @MissingAsOff public var lost: Bool = false

        public init(rule: String, text: String, lost: Bool = false) {
            (self.rule, self.text) = (rule, text)
            self.lost = lost
        }
    }

    /// Those of the policy that stay in its box.
    @NullAsEmpty public var apps: [String] = []
    public var text: String
    @NullAsEmpty public var notes: [Note] = []
    /// How many rules are only comments.
    public var lost: Int

    public init(apps: [String] = [], text: String, notes: [Note] = [], lost: Int = 0) {
        (self.text, self.lost) = (text, lost)
        self.apps = apps
        self.notes = notes
    }
}

/// What is to be converted.
public struct RulesToConvert: Codable, Equatable, Sendable {
    public var apps: [String]
    public var text: String
    public var mode = ""
    public var allTraffic: Bool
    public var lists: Bool

    enum CodingKeys: String, CodingKey {
        case apps, text, mode, lists
        case allTraffic = "all_traffic"
    }

    public init(apps: [String] = [], text: String, mode: RuleCheck.Mode = .any, allTraffic: Bool = false, lists: Bool = false) {
        (self.apps, self.text, self.mode, self.allTraffic, self.lists) = (apps, text, mode.rawValue, allTraffic, lists)
    }
}

/// The rules of an editor in one version and, until they are saved, those from
/// before the change: version 2 cannot be converted back.
public struct RulesVersion: Equatable, Sendable {
    /// The rules, the policy's apps (as their box has them) and its MITM tab.
    public struct Rules: Equatable, Sendable {
        public var text: String
        public var apps: String
        public var sites: String

        public init(text: String, apps: String = "", sites: String = "") {
            (self.text, self.apps, self.sites) = (text, apps, sites)
        }
    }

    /// What going from one version to the other does.
    public enum Step: Equatable, Sendable {
        /// These rules are the ones now.
        case take(Rules)
        /// The helper has to convert them, and the person looks at them first.
        case convert
        /// What was changed since, or notes, would be lost: asked first.
        case ask(Rules)
        /// There is no way back.
        case never
    }

    /// The rules in version 1, and what became of them.
    public private(set) var before: Rules?
    private var made: Rules?

    public init() {}

    /// The way to version 2.
    /// - Parameter one: to 2.1, which has no MITM tab.
    public func toHiss(_ now: Rules, one: Bool = false) -> Step {
        // An app with options is not allowed there; what they say moves into the rules.
        let named = PolicyRules.parse(now.apps, mode: .apps).contains { $0.kind == .app && $0.value.hasPrefix("[") || $0.problem != nil }
        guard (now.text + now.sites).allSatisfy(\.isWhitespace), !named else { return .convert }
        return .take(one ? Rules(text: Hiss.newHead + "\n", apps: now.apps) : Rules(text: Hiss.head + "\n", apps: now.apps, sites: Hiss.head + "\n"))
    }

    /// The way back.
    public func toFirst(_ now: Rules) -> Step {
        if let before { return now == made ? .take(before) : .ask(before) }
        let boxes = [now.text, now.sites].map { $0.components(separatedBy: "\n") }, empty = Rules(text: "", apps: now.apps)
        guard boxes.allSatisfy({ Hiss.count($0) == 0 }) else { return .never }
        // Rules that got lost on the way here stand in the notes.
        return boxes.contains { $0.count(where: { !$0.allSatisfy(\.isWhitespace) }) > 1 } ? .ask(empty) : .take(empty)
    }

    /// Notes what was before `new` took its place.
    public mutating func took(_ new: Rules, from old: Rules) {
        if Hiss.isHiss(text: new.text), !Hiss.isHiss(text: old.text) { (before, made) = (old, new) } else { (before, made) = (nil, nil) }
    }
}

extension ClientConfig {
    /// The rule lists in version 2, by their names.
    public var hissLists: Set<String> { Set(ruleLists.filter { Hiss.isHiss($0.domains) }.map(\.name)) }

    /// What keeps a policy from being saved: rules and a MITM tab in different
    /// versions, or a list that its version cannot read.
    public func hissComplaint(about p: Policy) -> String? {
        let rules = Hiss.isHiss(p.domains), tab = Hiss.isHiss(p.mitm)
        if p.from == nil, !p.mitm.isEmpty, Hiss.isNewer(p.domains) || Hiss.isNewer(p.mitm) {
            return tr("In version 2.1 a policy has one text. Put its MITM rules among its other rules, in @place mitm { }, and empty the MITM tab.")
        }
        if rules, !tab, !p.mitm.isEmpty {
            return tr("The rules of this policy are in version 2, so its MITM tab has to begin with the line @rules 2 too. If you wrote both in version 1, take that line out of the rules and choose version 2 above them: this converts both.")
        }
        if tab, !rules, !(p.domains.isEmpty && p.asns.isEmpty && p.cidrs.isEmpty) {
            return tr("The MITM tab is in version 2 of the rules and the other rules of this policy are in version 1. Change their version under Rules.")
        }
        if rules || tab, !p.mitmLists.isEmpty { return Hiss.noTabLists }
        guard !p.lists.isEmpty, !Hiss.isHiss(p.domains), let l = p.lists.first(where: hissLists.contains) else { return nil }
        return tr("The rule list “\(l)” is in version 2 of the rules, so only a policy in version 2 can use it. Change the version of this policy too, or switch the list off here.")
    }

    /// The same for a list as it is saved in place of `old`.
    func hissComplaint(about l: RuleList, replacing old: String) -> String? {
        Hiss.isHiss(l.domains) ? hissComplaint(usedBy: old) : nil
    }

    func hissComplaint(usedBy list: String) -> String? {
        guard let p = policies(usingList: list).first(where: { !Hiss.isHiss($0.domains) }) else { return nil }
        return tr("The policy “\(p.name)” uses this list and is in version 1 of the rules, so it cannot read a list in version 2. Change the version of that policy first.")
    }
}

extension HelperStatus {
    /// Why this helper would not take settings that came from another device: it
    /// is from before rules in version 2, which it reads as a wrong site.
    public func refusesHiss(of c: ClientConfig) -> String? {
        if !knows(Hiss.feature), !c.hissLists.isEmpty || c.policies.contains(where: \.isHiss) { return Hiss.olderHelper }
        return !knows(Hiss.tabFeature) && c.policies.contains { Hiss.isHiss($0.mitm) } ? Hiss.olderForTab : nil
    }
}
