#if canImport(SwiftUI)
import SwiftUI

extension FollowHost {
    /// Why the rules of a policy cannot be in version 2 now; nil: they can.
    /// - Parameters:
    ///   - sites: the text of its MITM tab.
    ///   - elsewhere: it is about another computer, which takes that tab only from itself.
    public func hissStop(_ p: Policy, sites: String, here: RulesHereText, elsewhere: Bool) -> String? {
        if status?.knows(Hiss.feature) == false { return Hiss.olderHelper }
        let tab = !Lines.split(sites).isEmpty
        if tab || p.hasMITM, status?.knows(Hiss.tabFeature) == false { return Hiss.olderForTab }
        if !p.mitmLists.isEmpty { return Hiss.noTabLists }
        if tab, elsewhere { return tr("The MITM tab can be changed only on \(self.here) itself, so choose the version there.") }
        // The helper, which moves apps into the rules, does not know of these.
        return Lines.split([here.apps, here.rules, here.sites].joined(separator: "\n")).isEmpty ? nil : Hiss.notOnlyHere
    }

    /// Version 2.1 can be chosen, in the place of version 2.
    public var offersOneText: Bool { status?.offersOneText == true }

    /// The same for a rule list. old: its name as it is saved.
    public func hissStop(list old: String?) -> String? {
        if status?.knows(Hiss.feature) == false { return Hiss.olderHelper }
        return old.flatMap { config.hissComplaint(usedBy: $0) }
    }
}

/// Under a box of rules: the guide of version 2 and, for rules in it, the button
/// that puts them in the usual form.
struct HissTools: View {
    let helper: any HelperAPI
    @Binding var text: String
    var isWorking = false
    @State private var formatting = false
    @State private var problem: String?

    var body: some View {
        HStack {
            Link("What Hiss Can Do", destination: Hiss.guide)
            Spacer()
            if isWorking || formatting { ProgressView().controlSize(.small) }
            if Hiss.isHiss(text: text) {
                Button("Format") { format() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(isWorking || formatting)
            }
        }
        .buttonStyle(.borderless)
        .onChange(of: text) { problem = nil }
        if let problem { RulesProblem(text: problem) }
    }

    private func format() {
        let from = text
        (formatting, problem) = (true, nil)
        Task {
            do {
                let new = try await helper.formatRules(from)
                if text == from, new != from { text = new }
            } catch { problem = error.localizedDescription }
            formatting = false
        }
    }
}

private struct RulesProblem: View {
    let text: String

    var body: some View {
        Label { Text(verbatim: text) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
            .font(.callout)
    }
}

/// Which version of the rule language an editor's rules are in, and the way from
/// one to the other. It stands in the section of the rules. Nothing is saved here,
/// and rules that the helper converted take the place of the old ones only when the
/// person says so.
public struct RulesVersionRow: View {
    private let helper: any HelperAPI
    /// Why the rules cannot go to version 2.
    private let stop: String?
    @Binding private var rules: RulesVersion.Rules
    /// Held by the editor: this row goes away with its tab.
    @Binding private var version: RulesVersion
    private let allTraffic: Bool
    private let lists: Bool
    private let offersOne: Bool

    private enum Version: Hashable {
        case first, hiss
        /// 2.1 or later: MITM rules stand in the same text.
        case one

        init(_ text: String) { self = !Hiss.isHiss(text: text) ? .first : Hiss.isNewer(text: text) ? .one : .hiss }
    }

    private struct Converted {
        var notes: [RuleConversion.Note]
        var lost: Int
        var from: RulesVersion.Rules
        var new: RulesVersion.Rules
        /// Route All Traffic, and whether the policy uses lists.
        var all: [Bool]
        var isOne: Bool { Hiss.isNewer(text: new.text) }
    }

    @State private var converted: Converted?
    @State private var working: Task<Void, Never>?
    @State private var problem: String?
    @State private var confirming = false
    @State private var returning: RulesVersion.Rules?

    /// - Parameters:
    ///   - allTraffic: Route All Traffic is on.
    ///   - lists: the policy uses rule lists.
    ///   - offersOne: FollowHost.offersOneText.
    public init(helper: any HelperAPI, stop: String?, rules: Binding<RulesVersion.Rules>, version: Binding<RulesVersion>, allTraffic: Bool = false, lists: Bool = false, offersOne: Bool = false) {
        self.offersOne = offersOne
        self.helper = helper
        self.stop = stop
        _rules = rules
        _version = version
        self.allTraffic = allTraffic
        self.lists = lists
    }

    public var body: some View {
        let now = rules, is1 = Version(now.text)
        Picker(selection: Binding(get: { is1 }, set: { choose($0) })) {
            Text("Version 1").tag(Version.first)
            if is1 == .hiss || !offersOne && is1 == .first { Text("Version 2 (Hiss)").tag(Version.hiss) }
            if is1 == .one || offersOne { Text("Version 2.1 (Hiss)").tag(Version.one) }
        } label: {
            Text("Rule Language")
            if is1 == .first, let stop { Text(verbatim: stop) }
        }
        .disabled(working != nil || is1 == .first && stop != nil)
        // What was converted counts only for the policy as it was then.
        .onChange(of: now) { if let c = converted, c.from != now { converted = nil } }
        .onChange(of: [allTraffic, lists]) {
            working?.cancel()
            converted = nil
        }
        .confirmationDialog(tr("Go back to the rules in version 1?"), isPresented: Binding(get: { returning != nil }, set: { if !$0 { returning = nil } }),
                            titleVisibility: .visible, presenting: returning) { old in
            Button("Go Back", role: .destructive) { take(old) }
        } message: { _ in
            if version.before != nil { Text("What you changed since you left version 1 is lost.") } else { Text("The notes here are deleted.") }
        }
        HissTools(helper: helper, text: $rules.text, isWorking: working != nil)
        if let problem { RulesProblem(text: problem) }
        if let converted { preview(converted) }
    }

    @ViewBuilder private func preview(_ c: Converted) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(c.isOne ? tr("Your rules in version 2.1") : tr("Your rules in version 2")).font(.headline)
            text(c.new.text)
            if !c.isOne, !Lines.split(c.from.sites).isEmpty {
                Text("The MITM tab").font(.subheadline)
                text(c.new.sites)
            }
            if c.lost > 0 {
                note(Self.losing(c.lost, one: c.isOne), "exclamationmark.triangle.fill", .orange)
            }
            ForEach(Array(c.notes.prefix(50).enumerated()), id: \.offset) { _, n in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: n.rule).font(.caption.monospaced())
                    note(said(n.text), n.lost ? "exclamationmark.triangle.fill" : "info.circle", n.lost ? .orange : .secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if c.notes.count > 50 { Text(tr("and \(c.notes.count - 50) more")).font(.caption) }
            HStack {
                Button(c.isOne ? tr("Use Version 2.1") : tr("Use Version 2")) { if c.lost > 0 { confirming = true } else { use(c) } }
                    .buttonStyle(.borderedProminent)
                Button(Hiss.isHiss(text: c.from.text) ? tr("Keep Version 2") : tr("Keep Version 1")) { converted = nil }
                    .buttonStyle(.bordered)
            }
            Text("Nothing is saved before you save.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .confirmationDialog(c.isOne ? tr("Use version 2.1 without these rules?") : tr("Use version 2 without these rules?"), isPresented: $confirming, titleVisibility: .visible) {
            Button(c.isOne ? tr("Use Version 2.1") : tr("Use Version 2"), role: .destructive) { use(c) }
        } message: {
            Text(verbatim: Self.losing(c.lost, one: c.isOne))
        }
    }

    private static func losing(_ n: Int, one: Bool) -> String {
        if one {
            return n == 1 ? tr("1 rule has no form in version 2.1. It would only be a comment and do nothing: a site that it blocks opens again, and one that it leads through a tunnel no longer goes there.")
                : tr("\(n) rules have no form in version 2.1. They would only be comments and do nothing: sites that they block open again, and those that they lead through a tunnel no longer go there.")
        }
        return n == 1 ? tr("1 rule has no form in version 2. It would only be a comment and do nothing: a site that it blocks opens again, and one that it leads through a tunnel no longer goes there.")
            : tr("\(n) rules have no form in version 2. They would only be comments and do nothing: sites that they block open again, and those that they lead through a tunnel no longer go there.")
    }

    private func text(_ s: String) -> some View {
        ScrollView {
            Text(verbatim: s)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 220)
    }

    private func note(_ text: String, _ symbol: String, _ color: Color) -> some View {
        Label { Text(verbatim: text) } icon: { Image(systemName: symbol).foregroundStyle(color) }
            .font(.caption)
    }

    private func choose(_ new: Version) {
        problem = nil
        converted = nil
        let now = rules, old = Version(now.text)
        guard new != old else { return }
        if new == .one, old == .hiss { return upgrade() }
        switch new == .first ? version.toFirst(now) : version.toHiss(now, one: new == .one) {
        case .take(let new): take(new)
        case .ask(let old): returning = old
        case .never:
            problem = Hiss.count(now.text.components(separatedBy: "\n")) > 0
                ? tr("Rules in version 2 cannot be converted back. To write them in version 1, delete the rules here first.")
                : tr("Rules in version 2 cannot be converted back. To write them in version 1, delete the rules in the MITM tab first.")
        case .convert: convert(one: new == .one)
        }
    }

    private func use(_ c: Converted) {
        if c.from == rules, c.all == [allTraffic, lists] { take(c.new) } else { converted = nil }
    }

    private func take(_ new: RulesVersion.Rules) {
        var next = version
        next.took(new, from: rules)
        converted = nil
        rules = new
        version = next
    }

    private func upgrade() {
        let from = rules, all = [allTraffic, lists]
        run(from) {
            let got = try await helper.upgradeRules(from.text, tab: Hiss.count(from.sites.components(separatedBy: "\n")) == 0 ? "" : from.sites)
            try Task.checkCancellation()
            converted = Converted(notes: got.notes, lost: got.lost, from: from, new: .init(text: got.text, apps: from.apps), all: all)
        }
    }

    /// one: and that to version 2.1.
    private func convert(one: Bool) {
        let from = rules, apps = PolicyRules.appLines(from.apps), all = [allTraffic, lists]
        if let wrong = (PolicyRules.problems(apps) + PolicyRules.problems(PolicyRules.parse(from.text, mode: .sites))).first {
            problem = tr("Put the rules right first: \(wrong)")
            return
        }
        var p = Policy(id: 0, name: "")
        _ = PolicyRules.apply(apps, to: &p)
        let q = RulesToConvert(apps: p.apps, text: from.text, allTraffic: allTraffic, lists: lists)
        run(from) {
            let got = try await helper.convertRules(q)
            var parts = [got], sites = one ? "" : Hiss.head + "\n"
            if !Lines.split(from.sites).isEmpty {
                let tab = try await helper.convertRules(RulesToConvert(text: from.sites, mode: .intercept))
                parts.append(tab)
                sites = tab.text
            }
            try Task.checkCancellation()
            p.apps = got.apps
            var notes = parts.flatMap(\.notes), lost = parts.reduce(0) { $0 + $1.lost }, text = got.text
            if one {
                let up = try await helper.upgradeRules(text, tab: sites)
                try Task.checkCancellation()
                (text, sites, notes, lost) = (up.text, "", notes + up.notes, lost + up.lost)
            }
            converted = Converted(notes: notes, lost: lost, from: from, new: .init(text: text, apps: PolicyRules.appsText(of: p), sites: sites), all: all)
        }
    }

    /// The answer counts only for the rules it is about.
    private func run(_ from: RulesVersion.Rules, _ call: @escaping @MainActor () async throws -> Void) {
        working = Task {
            do { try await call() } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            working = nil
            if converted?.from != rules { converted = nil }
        }
    }
}
#endif
