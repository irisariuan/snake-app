#if canImport(SwiftUI)
import SwiftUI

// The Rules tab of a policy in version 2.1, which has no MITM tab: the parts of it that
// are the same on the Mac and the iPhone. The box with the text is the app's.

/// Above the rules: MITM rules that wait for the person's yes.
public struct OneTextWaiting: View {
    private let host: any FollowHost
    @Binding private var policy: Policy
    private let elsewhere: Bool
    /// The policy as it would be saved now.
    private let draft: () -> Policy
    @State private var led: [String] = []
    @State private var leading: [String] = []

    public init(host: any FollowHost, policy: Binding<Policy>, elsewhere: Bool, draft: @escaping () -> Policy) {
        self.host = host
        _policy = policy
        self.elsewhere = elsewhere
        self.draft = draft
    }

    public var body: some View {
        if policy.mitmHeld == true {
            let p = draft()
            if p.hasMITM || host.config.placesMITM(p) {
                WaitingRules(host: host, policy: $policy, isHiss: true, led: led, leading: leading, elsewhere: elsewhere, look: look)
            }
        }
    }

    private func look() {
        let p = draft()
        (led, leading) = (host.config.shownRedirects(of: p), host.config.redirects(of: p))
    }
}

/// Below the rules and the rule lists: what the policy opens by itself, its content rules
/// from before, and the test.
public struct OneTextSections<Apps: View>: View {
    private let host: any FollowHost
    @Binding private var policy: Policy
    private let text: String
    private let elsewhere: Bool
    private let draft: () -> Policy
    private let apps: (Binding<String>) -> Apps

    public init(host: any FollowHost, policy: Binding<Policy>, text: String, elsewhere: Bool, draft: @escaping () -> Policy, @ViewBuilder apps: @escaping (Binding<String>) -> Apps) {
        self.host = host
        _policy = policy
        self.text = text
        self.elsewhere = elsewhere
        self.draft = draft
        self.apps = apps
    }

    public var body: some View {
        NeededSitesSection(host: host, policy: $policy, sites: text, elsewhere: elsewhere, isOne: true, draft: draft) { EmptyView() }
        if !policy.mitmLists.isEmpty { // only to switch them off
            MITMListPicks(policy: $policy, lists: host.config.mitmLists, known: true)
                .disabled(elsewhere)
        }
        if !policy.content.isEmpty {
            ContentRulesSection(policy: $policy, known: host.status?.knows("policy_content") ?? true, apps: apps)
                .disabled(elsewhere)
        }
        if !elsewhere, Hiss.placesMITM(text: text) || !policy.content.isEmpty {
            TryRulesButton(host: host, text: text, policy: draft())
        }
    }
}

/// Under the box: what keeps the MITM rules in it from being used.
public struct OneTextNote: View {
    private let host: any FollowHost
    private let text: String
    private let allTraffic: Bool
    private let elsewhere: Bool

    /// - Parameter allTraffic: Route All Traffic is on, and its rules do not count.
    public init(host: any FollowHost, text: String, allTraffic: Bool, elsewhere: Bool) {
        self.host = host
        self.text = text
        self.allTraffic = allTraffic
        self.elsewhere = elsewhere
    }

    public var body: some View {
        if allTraffic, Hiss.withoutMITM(text.components(separatedBy: "\n"))?.contains(where: Hiss.isRule) != false { Text("While Route All Traffic is on, only the rules in @place mitm { } count. Those with drop outside of it do not, so the sites they block open again.") }
        if Hiss.placesMITM(text: text) {
            if elsewhere {
                Text("The rules in @place mitm { } can be changed only on \(host.here) itself.")
            } else if !host.config.intercepts.isOn {
                Text("HTTPS interception is off, so the rules in @place mitm { } are not used yet. Switch it on in Settings.")
                #if os(macOS)
                SettingsLink { Text("Open Settings…") }
                #endif
            }
        }
    }
}

/// Above the box of a policy in version 2 that is shown as one text.
public struct ShownAsOneNote: View {
    private let upgrade: RuleUpgrade

    public init(_ upgrade: RuleUpgrade) { self.upgrade = upgrade }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("These rules are in version 2. Here they are one text, as in version 2.1, with the MITM rules in @place mitm { }. They are saved so once you change them.", systemImage: "info.circle")
            ForEach(Array(upgrade.notes.prefix(20).enumerated()), id: \.offset) { _, n in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: String(n.rule.prefix(200))).monospaced()
                    Text(verbatim: said(n.text))
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// Asks once whether a policy uses the MITM rules of rule lists that were just chosen.
public struct AsksAboutListRules: ViewModifier {
    @Binding var lists: [String]
    let answer: (_ use: Bool) -> Void

    public func body(content: Content) -> some View {
        content.confirmationDialog(tr("Use the MITM rules of \(lists.joined(separator: ", ")) too?"), isPresented: Binding(get: { !lists.isEmpty }, set: { if !$0 { lists = [] } }), titleVisibility: .visible) {
            Button("Use Them") { answer(true) }
            Button("Not Now") { answer(false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("With them Snake opens HTTPS sites of this policy and can read and change what is sent to them. Until you say yes, no new MITM rule of this policy is used, also none of its own. You can do that later in the policy’s editor.")
        }
    }
}

extension FollowHost {
    /// A policy's rules in version 2 as one text, for its editor. nil: it shows them as
    /// they are, also while some wait for a yes.
    /// - Parameter here: it has rules that only this device has.
    public func asOne(_ p: Policy, rules: String, sites: String, here: Bool, elsewhere: Bool) async -> ShownAsOne? {
        guard p.from == nil, p.mitmHeld != true, !here, offersOneText, Hiss.isHiss(text: rules), !Hiss.isNewer(text: rules), !Hiss.isNewer(text: sites) else { return nil }
        let empty = Hiss.hasNone(sites)
        // MITM rules of another computer are changed only there.
        guard !elsewhere || empty, let got = try? await helper.upgradeRules(rules, tab: empty ? "" : sites) else { return nil }
        return ShownAsOne(rules: rules, sites: sites, got)
    }
}

extension View {
    public func asksAboutListRules(_ lists: Binding<[String]>, answer: @escaping (_ use: Bool) -> Void) -> some View {
        modifier(AsksAboutListRules(lists: lists, answer: answer))
    }
}
#endif
