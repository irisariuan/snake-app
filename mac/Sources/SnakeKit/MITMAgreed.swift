import Foundation

/// The MITM rules that a policy goes on with on this device while new ones from
/// elsewhere wait (config.MITMAgreed): those the person agreed to before.
public struct MITMAgreed: Codable, Equatable, Sendable {
    /// Its lines then, with those of its lists.
    @NullAsEmpty public var lines: [String] = []
    @NullAsEmpty public var content: [ContentRule] = []
    /// Policy.mitmAuto then.
    @MissingAsOff public var auto: Bool = false
    /// Its redirect: rules then, those in its rule lists too. The helper leaves
    /// a site alone that another one leads elsewhere.
    @NullAsEmpty public var redirects: [String] = []
    /// All texts that it went by then, if some of its MITM rules were in version 2.1, and
    /// the helper's mark for what they open. They are only kept and shown here.
    @NullAsEmpty public var texts: [String] = []
    public var mark: String?
    /// It took all traffic, without its rules.
    @MissingAsOff public var unused: Bool = false

    public init() {}

    /// Nothing is used meanwhile.
    public var isEmpty: Bool { lines.isEmpty && content.isEmpty && texts.isEmpty && !auto }

    /// The helper uses it for a policy that has these redirects now. In version 2 it
    /// opens nothing beside one that was not agreed to, nor lines of another
    /// version. It knows rules in version 2 by a mark that only it can make: with
    /// one, they may be the same.
    func goesOn(isHiss: Bool, redirects now: [String]) -> Bool {
        guard !isEmpty, lines.isEmpty || Hiss.isHiss(lines) == isHiss else { return false }
        let isMarked = redirects.contains { $0.hasPrefix(Hiss.head + " redirect ") }
        // The whole text is there for each line with that word: a site can have it too.
        return !isHiss || now.allSatisfy {
            Hiss.isHiss(text: $0) ? isMarked || $0.range(of: #"\bredirect\s*\("#, options: .regularExpression) == nil : redirects.contains($0)
        }
    }

    /// The first of its lines and of the names of its content rules, as they are
    /// shown (another device may have written them), and how many more there are.
    func shown(_ most: Int) -> (texts: [String], more: Int) {
        let rules = content.filter(\.isOn)
        // The MITM rules of texts that have others too.
        let lines = lines + texts.map { $0.components(separatedBy: "\n") }.filter { Hiss.placesMITM($0) }.flatMap(Hiss.onlyMITM)
        let first = lines.prefix(most)
        let texts = first + rules.prefix(most - first.count).map(\.title)
        return (texts.map { String($0.prefix(200)).escapingControls }, lines.count + rules.count - texts.count)
    }

    /// For a policy that takes other traffic now. Only rules that are names of
    /// sites say the same for it.
    mutating func takesOthers(_ p: Policy) {
        content = []
        // The lines with ! hold for `auto` too, and none of them says the same alone.
        if Hiss.isHiss(lines) { (lines, auto) = ([], false) }
        lines = lines.filter(Policy.isPlain)
        if p.takesNothing { self = MITMAgreed() }
    }
}

extension Policy {
    /// The person's yes: what its MITM tab says is used on this device.
    public mutating func useMITM() { (mitmHeld, mitmAgreed) = (nil, nil) }
}

extension ClientConfig {
    /// What the MITM tab of a policy whose rules are used says.
    func agreed(_ p: Policy) -> MITMAgreed {
        var a = MITMAgreed()
        (a.lines, a.content, a.auto, a.redirects) = (withListLines(p).mitm, p.content, p.mitmAuto, redirects(of: p))
        return a
    }

    /// The rules in a rule list; nil: there is none of that name.
    func rules(inList name: String) -> [String]? {
        ruleLists.first { $0.name == name }.map { $0.domains + $0.cidrs + $0.asns.map(String.init) }
    }

    /// The policy `p` of these settings is for the same traffic as `old` in the
    /// settings `was`, also by what is in its rule lists, whatever they are called.
    func takesSame(_ p: Policy, as old: Policy, in was: ClientConfig) -> Bool {
        p.takesSame(as: old) && p.lists.count == old.lists.count && zip(p.lists, old.lists).allSatisfy { new, before in
            guard let now = rules(inList: new), let then = was.rules(inList: before) else { return new == before && rules(inList: new) == was.rules(inList: before) }
            return now == then
        }
    }

    /// The policy `p` of these settings may open or change something that `old`,
    /// the same policy in the settings `was`, did not: it has other rules, or it
    /// is for other traffic and they are not only names (content rules would
    /// change that traffic too).
    func opensMore(_ p: Policy, than old: Policy, in was: ClientConfig) -> Bool {
        let lines = withListLines(p).mitm
        // In version 2.1 any change counts: what the rules open is not read here.
        if placesMITM(p), !takesSame(p, as: old, in: was) { return true }
        if lines != was.withListLines(old).mitm || p.content != old.content { return true }
        return !takesSame(p, as: old, in: was) && (p.takesNothing || !p.content.isEmpty || !lines.allSatisfy(Policy.isPlain))
    }

    /// The policy `p` of these settings, whose rules wait, with what it goes on
    /// with: what it used as `old` in the settings `was`. nil: it is new here.
    /// Where that is all it says now, nothing has to wait any more.
    func goingOn(_ p: Policy, from old: Policy?, in was: ClientConfig) -> Policy {
        var p = p
        guard let old else { return p }
        if placesMITM(p) {
            // Only the helper knows whether they open the same. It lets go of them then,
            // and else says what goes on (snake-core Config.HoldAsked).
            let isSame = old.mitmHeld == true && !opensMore(p, than: old, in: was) && p.mitmAuto == old.mitmAuto && redirects(of: p) == was.redirects(of: old)
            p.mitmAgreed = isSame ? old.mitmAgreed : nil
            return p
        }
        var a = old.mitmHeld == true ? old.mitmAgreed ?? MITMAgreed() : was.agreed(old)
        // Of no use outside of version 2.1.
        if !a.texts.isEmpty || was.placesMITM(old) { a = MITMAgreed() }
        if !takesSame(p, as: old, in: was) { a.takesOthers(p) }
        let new = agreed(p)
        if !a.isEmpty, new.lines == a.lines, new.content == a.content, a.auto || !new.auto, Set(new.redirects).isSubset(of: a.redirects) {
            p.useMITM()
        } else {
            // The helper tells an empty one as none.
            p.mitmAgreed = a.isEmpty && old.mitmAgreed == nil ? nil : a
        }
        return p
    }
}
