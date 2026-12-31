import SwiftUI

extension FollowHost {
    /// Why the rules of a policy cannot be in version 2 now; nil: they can.
    /// - Parameter sites: the text of its MITM tab.
    public func hissStop(_ p: Policy, sites: String, here: RulesHereText) -> String? {
        if status?.knows(Hiss.feature) == false { return Hiss.olderHelper }
        if !p.content.isEmpty || !p.mitmLists.isEmpty || !Lines.split(sites).isEmpty || !Lines.split(here.sites).isEmpty { return Hiss.noInterception }
        return here.lines == here.lines.fitting ? nil : Hiss.notOnlyHere
    }

    /// The same for a rule list. old: its name as it is saved.
    public func hissStop(list old: String?) -> String? {
        if status?.knows(Hiss.feature) == false { return Hiss.olderHelper }
        return old.flatMap { config.hissComplaint(usedBy: $0) }
    }
}

extension Hiss {
    public static var noInterception: String {
        tr("HTTPS interception does not work yet for a policy whose rules are in version 2. Take out what its MITM tab has, and switch off “Intercept Sites That Need It” there.")
    }

    static var noInterceptionYet: String { tr("HTTPS interception does not work yet for a policy whose rules are in version 2.") }

    static var notOnlyHere: String {
        tr("Rules in version 2 count together, so single ones cannot be only on this device. Take them out of that box, or keep the whole policy only here.")
    }

    /// Beside a list that a policy in version 1 cannot use.
    public static var listNeedsHiss: String { tr("In version 2 of the rules: only for policies in version 2.") }

    /// Under an editor.
    public static var help: String {
        tr("example.com is a site and its subdomains, and !example.com leaves one out. AS13335 is a network and 203.0.113.0/24 an address range. After -> stands what happens: ads.example.com -> drop blocks it. Conditions join with and, or and not: app(\"curl\") and example.com. A line that begins with # is a note. Everything is kept just as you write it.")
    }

    /// What a policy does with what it blocks.
    public static var blockedHelp: String {
        tr("For drop and for a policy that blocks. Left unanswered, a connection opens and stays silent, so the app does not learn that it is blocked and waits. A rule can say it for itself: ads.example.com -> drop(reply: pretend), or refuse. drop(dns: true) refuses the lookup of the name too.")
    }

    public static var redirectHelp: String {
        tr("To connect to another server in place of a site’s own, write old.example.com -> redirect(new.example.com). The new server is asked for the old name and needs a certificate for it. Some apps use an address without looking up a name: **.example.com -> route(reverse_dns: true) matches the address’s own name too. Many addresses have no such name or only a general one, so do not rely on it alone.")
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

    private struct Converted {
        var result: RuleConversion
        var from: RulesVersion.Rules
        var new: RulesVersion.Rules
    }

    @State private var converted: Converted?
    @State private var working: Task<Void, Never>?
    @State private var problem: String?
    @State private var confirming = false
    @State private var returning: RulesVersion.Rules?

    /// - Parameters:
    ///   - allTraffic: Route All Traffic is on.
    ///   - lists: the policy uses rule lists.
    public init(helper: any HelperAPI, stop: String?, rules: Binding<RulesVersion.Rules>, version: Binding<RulesVersion>, allTraffic: Bool = false, lists: Bool = false) {
        self.helper = helper
        self.stop = stop
        _rules = rules
        _version = version
        self.allTraffic = allTraffic
        self.lists = lists
    }

    private var isHiss: Bool { Hiss.isHiss(text: rules.text) }

    public var body: some View {
        let hiss = isHiss
        Picker(selection: Binding(get: { hiss }, set: { choose($0) })) {
            Text("Version 1").tag(false)
            Text("Version 2 (Hiss)").tag(true)
        } label: {
            Text("Rule Language")
            if !hiss, let stop { Text(verbatim: stop) }
        }
        .disabled(working != nil || !hiss && stop != nil)
        .onChange(of: rules) { if let c = converted, c.from != rules { converted = nil } }
        .onDisappear { working?.cancel() }
        .confirmationDialog(tr("Go back to the rules in version 1?"), isPresented: Binding(get: { returning != nil }, set: { if !$0 { returning = nil } }),
                            titleVisibility: .visible, presenting: returning) { old in
            Button("Go Back", role: .destructive) { take(old) }
        } message: { _ in
            Text("What you changed since you chose version 2 is lost.")
        }
        HStack {
            Link("What Version 2 Can Do", destination: Hiss.guide)
            Spacer()
            if working != nil { ProgressView().controlSize(.small) }
            if hiss {
                Button("Format") { format() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(working != nil)
            }
        }
        .buttonStyle(.borderless)
        if hiss, version.before?.intercepts == true, !rules.intercepts { note(Self.notIntercepting, "exclamationmark.triangle.fill", .orange) }
        if let problem {
            Label { Text(verbatim: problem) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                .font(.callout)
        }
        if let converted { preview(converted) }
    }

    @ViewBuilder private func preview(_ c: Converted) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your rules in version 2").font(.headline)
            ScrollView {
                Text(verbatim: c.result.text)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220)
            if c.result.lost > 0 {
                note(Self.losing(c.result.lost), "exclamationmark.triangle.fill", .orange)
            }
            if rules.intercepts {
                note(Self.notIntercepting, "exclamationmark.triangle.fill", .orange)
            }
            ForEach(Array(c.result.notes.prefix(50).enumerated()), id: \.offset) { _, n in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: n.rule).font(.caption.monospaced())
                    note(said(n.text), n.lost ? "exclamationmark.triangle.fill" : "info.circle", n.lost ? .orange : .secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if c.result.notes.count > 50 { Text(tr("and \(c.result.notes.count - 50) more")).font(.caption) }
            HStack {
                Button("Use Version 2") { if c.result.lost > 0 { confirming = true } else { take(c.new) } }
                    .buttonStyle(.borderedProminent)
                Button("Keep Version 1") { converted = nil }
                    .buttonStyle(.bordered)
            }
            Text("Nothing is saved before you save.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .confirmationDialog(tr("Use version 2 without these rules?"), isPresented: $confirming, titleVisibility: .visible) {
            Button("Use Version 2", role: .destructive) { take(c.new) }
        } message: {
            Text(verbatim: Self.losing(c.result.lost))
        }
    }

    private static func losing(_ n: Int) -> String {
        n == 1 ? tr("1 rule has no form in version 2. It is only a comment there and does nothing.")
            : tr("\(n) rules have no form in version 2. They are only comments there and do nothing.")
    }

    private static var notIntercepting: String {
        tr("“Intercept Sites That Need It” is switched off, as HTTPS interception does not work yet with version 2.")
    }

    private func note(_ text: String, _ symbol: String, _ color: Color) -> some View {
        Label { Text(verbatim: text) } icon: { Image(systemName: symbol).foregroundStyle(color) }
            .font(.caption)
    }

    private func choose(_ hiss: Bool) {
        problem = nil
        converted = nil
        guard hiss != isHiss else { return }
        switch hiss ? version.toHiss(rules) : version.toFirst(rules) {
        case .take(let new): take(new)
        case .ask(let old): returning = old
        case .never: problem = tr("Rules in version 2 cannot be converted back. To write them in version 1, delete the rules here first.")
        case .convert: convert()
        }
    }

    private func take(_ new: RulesVersion.Rules) {
        var next = version
        next.took(new, from: rules)
        converted = nil
        rules = new
        version = next
    }

    private func convert() {
        let from = rules, apps = PolicyRules.parse(from.apps, mode: .apps)
        if let wrong = (PolicyRules.problems(apps) + PolicyRules.problems(PolicyRules.parse(from.text, mode: .sites))).first {
            problem = tr("Put the rules right first: \(wrong)")
            return
        }
        var p = Policy(id: 0, name: "")
        _ = PolicyRules.apply(apps, to: &p)
        let q = RulesToConvert(apps: p.apps, text: from.text, allTraffic: allTraffic, lists: lists)
        run(from) {
            let got = try await helper.convertRules(q)
            p.apps = got.apps
            converted = Converted(result: got, from: from, new: .init(text: got.text, apps: PolicyRules.appsText(of: p)))
        }
    }

    private func format() {
        problem = nil
        let from = rules
        run(from) {
            let text = try await helper.formatRules(from.text)
            guard rules == from, text != from.text else { return }
            rules.text = text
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
