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

    public init() {}

    /// Nothing is used meanwhile.
    public var isEmpty: Bool { lines.isEmpty && content.isEmpty && !auto }

    /// Its lines and what its content rules are called, as they are shown:
    /// another device may have written them.
    var shown: [String] {
        (lines + content.filter(\.isOn).map(\.title)).map { String($0.prefix(200)).escapingControls }
    }

    /// For a policy that takes other traffic now. Only rules that are names of
    /// sites say the same for it.
    mutating func takesOthers(_ p: Policy) {
        content = []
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

    /// The policy `p` of these settings, whose rules wait, with what it goes on
    /// with: what it used as `old` in the settings `was`. nil: it is new here.
    /// Where that is all it says now, nothing has to wait any more.
    func goingOn(_ p: Policy, from old: Policy?, in was: ClientConfig) -> Policy {
        var p = p
        guard let old else { return p }
        var a = old.mitmHeld == true ? old.mitmAgreed ?? MITMAgreed() : was.agreed(old)
        if !p.takesSame(as: old) { a.takesOthers(p) }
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
