import Foundation

// Rules made from a request of the live traffic, and tried on one
// (snake-core shared/tryrule and shared/parsed/compare.go, snake-hiss sitelist/make.go).
// The helper does both; nothing is sent.

extension HelperStatus {
    /// It makes and tries rules, and says what they changed.
    public var canTryRules: Bool { knows("mitm_try") }
    /// An older one does not ask which policy the rules are of.
    var canTryStars: Bool { knows("named_stars") }
}

/// What rules, extensions or the person changed of one part of a message.
public struct MessageChange: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        /// nil: it is the same on both sides. "old", "new"; "skip" stands
        /// for `n` lines that are the same, "more" for changes left out.
        public var kind: String?
        public var n: Int?
        @NullAsEmpty public var pieces: [Piece] = []
    }

    public struct Piece: Codable, Equatable, Sendable {
        public var text: String
        /// It is what is different in its line.
        public var changed: Bool?
    }

    /// "request" or "answer".
    public var of: String
    /// "address", "method", "status", "headers" or "body".
    public var part: String
    @NullAsEmpty public var lines: [Line] = []
    /// Only the start of the body is known.
    public var cut: Bool?

    public var title: String {
        switch (of, part) {
        case (_, "address"): tr("Address")
        case (_, "method"): tr("Method")
        case (_, "status"): tr("Status")
        case ("request", "headers"): tr("Request Headers")
        case ("request", _): tr("Request Body")
        case (_, "headers"): tr("Answer Headers")
        default: tr("Answer Body")
        }
    }
}

/// The form of a rule that is made from a request (sitelist.Make).
public struct RuleForm: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case block, change, fake

        public var title: String {
            switch self {
            case .block: tr("Block")
            case .change: tr("Change")
            case .fake: tr("Fake")
            }
        }
    }

    public enum What: String, Codable, CaseIterable, Sendable {
        case text, header, field

        public var title: String {
            switch self {
            case .text: tr("A Text")
            case .header: tr("A Header")
            case .field: tr("A JSON Field")
            }
        }
    }

    public var kind = Kind.block
    /// For all of the site, not only this address.
    public var whole = false
    /// Only for requests with this one; "": for all.
    public var method = ""
    public var what = What.text
    public var direction = ContentRule.Direction.download
    /// The text, or the field: user.name.
    public var find = ""
    /// Of the header.
    public var name = ""
    public var to = ""
    public var remove = false

    enum CodingKeys: String, CodingKey {
        case whole, method, what, find, name, to, remove
        case kind = "do"
        case direction = "in"
    }

    public init() {}
}

/// A rule made from a request (tryrule.Made).
public struct MadeRule: Codable, Equatable, Sendable {
    public var line: String?
    public var warning: String?
    /// What is wrong with the form.
    public var error: String?
    /// A line cannot say the address exactly: it takes more than that.
    public var wider: Bool?
    /// The form of a fake: line, with the site's answer in it.
    public var fake: FakeResponse?

    public init() {}
}

/// What rules would have done with a request (tryrule.Result).
public struct RuleTrial: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        public var state: String
        public var count: Int?
        public var error: String?

        /// "Matches", "Is for other requests".
        public var words: String {
            switch state {
            case "matched": (count ?? 1) > 1 ? tr("Matches \(count ?? 1) times") : tr("Matches")
            case "none": tr("Is for this request, but does not find its text")
            case "unreached": tr("Not reached: another rule came first")
            case "other": tr("Is for other requests")
            case "other_app": tr("Is for other apps")
            case "opens": tr("Has Snake open this site")
            case "leaves": tr("Leaves this site alone")
            case "untried": tr("Cannot be tested here")
            case "wrong": error.map { said($0) } ?? tr("Cannot be read")
            default: state
            }
        }

        /// It is about this request, or needs a look.
        public var counts: Bool { !["other", "other_app", "blank"].contains(state) }
        public var isWrong: Bool { state == "wrong" }
    }

    @NullAsEmpty public var lines: [Line] = []
    @NullAsEmpty public var content: [Line] = []
    public var opened: Bool
    public var blocked: String?
    public var faked: Bool?
    @NullAsEmpty public var changes: [MessageChange] = []
    /// What is known of the bodies: nil for all, "cut", "missing", "other".
    public var request: String?
    public var answer: String?
    public var noAnswer: Bool?
    /// The rules write more than is tried.
    public var long: Bool?

    enum CodingKeys: String, CodingKey {
        case lines, content, opened, blocked, faked, changes, request, answer, long
        case noAnswer = "no_answer"
    }

    /// What would have become of the request, in a sentence.
    public var outcome: String {
        if !opened { return tr("Snake would not open this site: no rule here lists it.") }
        if blocked == "upload" { return tr("The request would be blocked.") }
        if blocked != nil { return tr("The answer would be blocked.") }
        if faked == true { return tr("Snake would answer in place of the site.") }
        return changes.isEmpty ? tr("Nothing would change.") : tr("This would change:")
    }

    /// What it does not say.
    public var notes: [String] {
        var out: [String] = []
        if noAnswer == true, blocked != "upload", faked != true { out.append(tr("There is no answer from the site, so only the request was tested.")) }
        if request == "missing" || answer == "missing" { out.append(tr("A body was not kept, so rules that look into it find nothing here.")) }
        if request == "cut" || answer == "cut" { out.append(tr("Only the start of a body was kept, so only that was tested.")) }
        if long == true { out.append(tr("These rules make the body much longer. Only a part of that was tested.")) }
        if (lines + content).contains(where: { $0.state == "untried" }) { out.append(tr("Extensions and rules for WebSocket messages are not tested.")) }
        return out
    }
}

extension Policy {
    /// Adds a line to the MITM tab. The first fake: line that fits a request
    /// answers it, so a new one goes before the others. Rules that wait for a
    /// yes go on waiting, and this one with them.
    public mutating func add(rule lines: [String], isFake: Bool) {
        if Hiss.isNewer(domains) {
            domains = Hiss.addingMITM(lines, to: domains)
        } else {
            mitm = adding(lines, isFake: isFake)
            dropHead()
        }
    }

    /// Such a line is there, set in or not.
    func hasInTab(_ line: String) -> Bool {
        guard Hiss.isNewer(domains) else { return mitm.contains(line) }
        let l = line.trimmingCharacters(in: .whitespaces)
        return domains.contains { $0.trimmingCharacters(in: .whitespaces) == l }
    }

    /// The text that its MITM rules are in, with these.
    func adding(_ new: [String], isFake: Bool) -> [String] {
        if Hiss.isNewer(domains) { return Hiss.addingMITM(new, to: domains) }
        guard isHiss else { return isFake ? new + mitm : mitm + new }
        let old = mitm.isEmpty ? [Hiss.head] : mitm
        guard isFake, let head = old.firstIndex(where: { Hiss.isHiss([$0]) }) else { return new.reduce(old) { Hiss.adding($1, to: $0) } }
        return Array(old[...head]) + new + Array(old[(head + 1)...])
    }
}

private struct MakeQuestion: Encodable {
    var id: UInt64
    var make: RuleForm
}

private struct TryQuestion: Encodable {
    var id: UInt64
    var lines: [String]
    var content: [ContentRule]
    /// "*" stands for the sites in its rules.
    var policy: Policy?
}

extension HelperAPI {
    public func makeRule(_ id: UInt64, _ form: RuleForm) async throws -> MadeRule {
        try await askInterception("POST", "/rule", JSONEncoder().encode(MakeQuestion(id: id, make: form)))
    }

    /// The lines for a policy's MITM tab that say what a line of version 1 does.
    func tabLines(for line: String, in p: Policy?) async throws -> [String] {
        guard p?.isHiss == true else { return [line] }
        let c = try await convertRules(RulesToConvert(text: line, mode: .intercept))
        if c.lost > 0 { throw HelperError.refused(tr("This rule has no form in version 2 of the rules, which this policy uses.")) }
        return c.text.components(separatedBy: "\n").filter { !$0.allSatisfy(\.isWhitespace) && !Hiss.isHiss([$0]) }
    }

    /// Nothing is sent, saved or counted.
    public func tryRules(on id: UInt64, lines: [String], content: [ContentRule], of policy: Policy? = nil) async throws -> RuleTrial {
        try await askInterception("POST", "/try", JSONEncoder().encode(TryQuestion(id: id, lines: lines, content: content, policy: Hiss.isHiss(lines) || lines.contains(where: Stars.isLone) ? policy : nil)))
    }
}
