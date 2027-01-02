import SnakeMobile
import SwiftUI

/// The policy editor: one tab per question.
struct PolicyEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, Hashable, CaseIterable {
        case rules, leak, mitm

        var title: LocalizedStringKey {
            switch self {
            case .rules: "Rules"
            case .leak: "Leaks"
            case .mitm: "MITM"
            }
        }
    }

    @State private var policy: Policy
    @State private var rules: String
    /// The MITM tab.
    @State private var sites: String
    /// Route All Traffic takes every site, so the rules are hidden. They stay
    /// in the policy and are not used meanwhile. Shown
    /// too after a save was refused: the reason may be in them.
    @State private var hidesRules: Bool
    /// The app lines of the rules, edited by themselves while the others are
    /// hidden, and whether there were any then.
    @State private var apps: String
    @State private var hadApps: Bool
    /// The version of the rule language, and the way back. In version 2 the box
    /// has no app lines: they are always edited by themselves.
    @State private var version: RulesVersion
    /// The box and the rules made of it, before version 2 was chosen.
    @State private var mixed: (box: String, rules: RulesVersion.Rules)?
    /// The lines of both that only this device has.
    @State private var here: RulesHereText
    @State private var firstHere: RulesHereText
    @State private var leak: Leak
    @State private var dnsDraft = DNSDraft()
    @State private var tab: Tab
    @State private var leaving = false
    @State private var deleting = false
    /// Lines the helper would refuse, of the boxes.
    @State private var wrongRule: WrongRule?
    @State private var wrongApp: WrongRule?
    @State private var wrongSite: WrongRule?
    @State private var wrongHere: WrongRule?
    @State private var wrongSiteHere: WrongRule?
    /// What the editor opened with. After a refused save that is not saved
    /// either.
    @State private var first: Policy
    private let refused: Bool
    @State private var firstWay: PolicyExits?
    @State private var saving = false
    @State private var complaint: String?
    /// Tunnels added here to a policy that shares its whole list.
    @State private var asking: [Tunnel] = []
    /// The profiles it is in and its exits there; read from the configuration on appear.
    @State private var way = PolicyExits(Policy(id: 0, name: ""), in: ClientConfig())
    @State private var profilesRead = false
    /// What the options were when the editor opened.
    private let oldLeak: Leak
    /// How many rules each rule list has.
    @State private var ruleCounts: [String: Int] = [:]
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?
    @State private var keep = KeepHere()
    /// What the policy uses and only this device has: asked about, and what is
    /// to go to the others too.
    @State private var uses: [SyncProblem] = []
    @State private var shares: [SyncProblem] = []
    /// The same when the editor opened: `base` moves on with a warning.
    @State private var opened: ClientConfig?
    /// The rules in version 2 that are shown as one text, in version 2.1.
    @State private var asOne: ShownAsOne?
    /// Rule lists chosen here that have MITM rules: asked about, and the answer.
    @State private var asksAbout: [String] = []
    @State private var saidYes: [String] = []
    private let isNew: Bool

    /// Where it goes, as typed before a refused save.
    private let typedWay: PolicyExits?

    /// A new policy goes before this one (RuleUse).
    private let before: Int?

    /// refused: it opens with a change that is not saved.
    init(policy: Policy, isNew: Bool, before: Int? = nil, tab: Tab = .rules, way: PolicyExits? = nil, version: RulesVersion? = nil, refused: Bool = false) {
        let policy = policy.sayingVersion
        self.isNew = isNew
        self.before = before
        _first = State(initialValue: policy)
        self.refused = refused
        let rest = policy.withoutHere, here = RulesHereText(policy, together: true)
        _sites = State(initialValue: rest.sitesText)
        _here = State(initialValue: here)
        _firstHere = State(initialValue: here)
        typedWay = way
        _version = State(initialValue: version ?? RulesVersion())
        _tab = State(initialValue: tab)
        _policy = State(initialValue: policy)
        let text = PolicyRules.text(of: rest)
        let apps = Self.apps(of: rest)
        _rules = State(initialValue: text)
        _hidesRules = State(initialValue: policy.allTraffic == true && policy.allTrafficRules != true && !refused)
        _apps = State(initialValue: apps)
        _hadApps = State(initialValue: !apps.isEmpty)
        var leak = policy.leak ?? Leak()
        // Followed: every option is set, also "the tunnel's own" server.
        if policy.from != nil, leak.dnsServer == "announced" { leak.dnsServer = nil }
        oldLeak = leak
        _leak = State(initialValue: leak)
    }

    /// An older helper leaves private networks out of Route All Traffic, and
    /// goes by the saved rules all the same.
    private var knowsPrivate: Bool { model.status?.knows("all_private") ?? true }
    private var knowsDropMode: Bool { model.status?.knows("drop_mode") ?? true }

    private var isHiss: Bool { Hiss.isHiss(text: rules) }
    /// Its rules are one text, in version 2.1: there is no MITM tab.
    private var isOne: Bool { policy.from == nil && Hiss.isNewer(text: rules) && Hiss.hasNone(sites) }
    /// Both texts as they are saved.
    private var kept: (rules: String, sites: String) { asOne?.saved(rules, sites) ?? (rules, isOne ? "" : sites) }
    /// Version 2.1 can be chosen here. MITM rules that wait, or of another computer, stay where
    /// they are.
    private var offersOne: Bool { model.offersOneText && policy.mitmHeld != true && (model.computer == nil || Hiss.hasNone(sites)) }
    /// What Route All Traffic hides: in version 2.1 the MITM rules in the box still count.
    private var hidden: Bool { hidesRules && !isOne }
    private var lines: [PolicyRules.Line] { isHiss ? PolicyRules.appLines(apps) + PolicyRules.parse(kept.rules) : PolicyRules.parse(allRules) }
    private var allRules: String { hidesRules && !isHiss ? PolicyRules.replacingApps(in: rules, with: apps) : rules }
    /// The app lines have a box of their own.
    private var appsApart: Bool { hidesRules || isHiss }

    private static func apps(of p: Policy) -> String {
        Hiss.isHiss(p.domains) ? PolicyRules.appsText(of: p) : PolicyRules.splitApps(PolicyRules.text(of: p)).apps
    }

    /// The rules are not those of `p`.
    private func differs(from p: Policy) -> Bool {
        kept.rules != PolicyRules.text(of: p) || appsApart && apps != (isHiss ? Self.apps(of: p) : PolicyRules.splitApps(rules).apps)
    }

    /// The box as it is typed in. Its first line can change the version too.
    private var typedRules: Binding<String> {
        Binding(get: { rules }, set: { new in
            switch (isHiss, Hiss.isHiss(text: new)) {
            // The app lines stand in the text, where they are marked.
            case (false, true) where !hidesRules: (rules, apps) = (new, "")
            case (true, false) where !hidesRules && !apps.isEmpty: rules = PolicyRules.replacingApps(in: new, with: apps)
            default: rules = new
            }
        })
    }

    /// The rules for RulesVersionRow, which has the app lines apart.
    private var versioned: Binding<RulesVersion.Rules> {
        Binding(get: {
            let parts = isHiss ? (apps: apps, rest: rules) : PolicyRules.splitApps(rules)
            return .init(text: parts.rest, apps: parts.apps, sites: sites)
        }, set: { new in
            if Hiss.isHiss(text: new.text) {
                if !isHiss { mixed = (rules, self.versioned.wrappedValue) }
                if !isHiss { hadApps = !new.apps.isEmpty }
                (rules, apps) = (new.text, new.apps)
            } else {
                rules = mixed?.rules == new ? mixed?.box ?? "" : PolicyRules.replacingApps(in: new.text, with: new.apps)
            }
            sites = new.sites
        })
    }

    /// A router's policy (SnakeKit Follow.swift): where it goes is chosen
    /// there, and its rules and options are changed there too.
    private var tabs: [Tab] { policy.from == nil ? (isOne ? [.rules] : [.rules, .mitm]) : Tab.allCases }
    /// Something of a router's policy was changed and not saved.
    private var edited: Bool {
        guard let was = opened?.policies.first(where: { $0.id == policy.id }) else { return false }
        return policy != was || differs(from: was) || leak != oldLeak || dnsDraft.shown(leak).missing != nil || sites != was.sitesText
            || way.profiles != opened?.profiles(using: policy.id)
    }
    /// Something was changed and not saved: closing asks first.
    private var changed: Bool {
        let was = first.withoutHere
        return refused || policy != first || differs(from: was) || here != firstHere || kept.sites != was.sitesText || leak != oldLeak
            || keep.takes || dnsDraft.shown(leak).missing != nil || (firstWay != nil && way != firstWay)
    }

    /// The editor goes on with the profiles and exits that came since: they
    /// are no change made in it.
    private func meet() {
        let c = model.config
        way.meet(c, &policy)
        firstWay?.meet(c, &first)
        opened?.profiles += c.profiles.filter { new in opened?.profiles.contains { $0.id == new.id } == false }
    }

    private func leave() {
        if changed { leaving = true } else { dismiss() }
    }

    /// Of the box that shows the app lines alone.
    private var wrongShownApp: String? { appsApart ? wrongApp?.complaint(about: apps) : nil }

    /// A line that the helper would refuse stops the save here, where it can
    /// be put right. A router's unchanged rules are not this editor's matter.
    private func complaintAboutRules(_ kept: Bool) -> (text: String, tab: Tab)? {
        if !kept, let text = wrongShownApp ?? wrongRule?.complaint(about: allRules) ?? wrongHere?.complaint(about: here.rules) { return (text, .rules) }
        return (wrongSite?.complaint(about: sites) ?? wrongSiteHere?.complaint(about: here.sites)).map { ($0, .mitm) }
    }

    private var locked: Bool { policy.from != nil && model.status?.mayEdit(policy) != true }

    var body: some View {
        NavigationStack {
            Form {
                switch tab {
                case .rules: rulesTab
                case .leak: leakTab
                case .mitm: mitmTab
                }
                if !isNew, policy.from == nil, tab == .rules {
                    Section {
                        Button("Delete Policy", role: .destructive) { deleting = true }
                            .confirmationDialog("Delete the policy “\(first.name)”?", isPresented: $deleting, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { remove() }
                            } message: {
                                Text("Its connections then follow the next policy that matches, or go out directly.")
                            }
                    }
                }
            }
            .onChange(of: [model.config.hasExits ? 1 : 0] + model.config.profiles.map(\.id)) {
                if profilesRead { meet() }
            }
            .onAppear {
                ruleCounts = model.config.ruleCounts
                guard !profilesRead else { return }
                profilesRead = true
                base = model.editorBase()
                opened = base
                let c = model.config
                // A new policy joins the profile running now, so it works
                // where it is made (or the default profile).
                way = typedWay ?? PolicyExits(policy, in: c, profiles: isNew ? Set([model.status?.profile?.id ?? c.defaultProfile].compactMap { $0 }) : nil)
                firstWay = way
            }
            // Below the title bar, which is too narrow for the parts: their
            // names were cut off there.
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    if tabs.count > 1 {
                        Picker("Part", selection: $tab) {
                            ForEach(tabs, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    // Why it was not saved: here, as the end of the form is out of sight.
                    if let complaint {
                        Label(complaint.sentence, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, tabs.count > 1 || complaint != nil ? 8 : 0)
                .background(.bar)
            }
            .navigationTitle(isNew ? tr("New Policy") : tr("Policy"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { leave() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { save() }
                        .disabled(saving || policy.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .asksToKeepHere($keep, mark: $policy.onlyHere, host: model) { save() }
        .asksAboutListRules($asksAbout) { use in
            if use { saidYes = asksAbout } else { (policy.mitmHeld, policy.mitmAgreed) = (true, nil) }
            asksAbout = []
            save()
        }
        .task {
            let was = (rules, sites)
            guard let one = await model.asOne(policy, rules: rules, sites: sites, here: !here.isUnused, elsewhere: model.computer != nil), was == (rules, sites) else { return }
            (asOne, rules, sites) = (one, one.shown.text, "")
        }
        .onChange(of: isOne, initial: true) {
            guard isOne else { return }
            // Also once its first line is being typed anew.
            hidesRules = false
            if tab == .mitm { tab = .rules }
        }
        .asksToDiscard(changed, asking: $leaving) { dismiss() }
        .holdsNotices()
        .asksToSave($asking, sync: model.sync) { save(saving: $0) }
        .asksWhatItUses($uses, name: policy.name) { share in
            if share { shares = uses } else { (policy.onlyHere, keep.choice) = (true, .keep) }
            save()
        }
    }

    // MARK: Rules: what the policy catches

    @ViewBuilder private var rulesTab: some View {
        if let from = policy.from { FollowedNote(host: model, policy: policy, from: from, edited: edited) { dismiss() } }
        if isOne { OneTextWaiting(host: model, policy: $policy, elsewhere: model.computer != nil) { typed } }
        Section {
            TextField("Name", text: $policy.name)
                .disabled(locked)
            if model.config.followedRouter(of: policy.folder) == nil {
                Picker("Folder", selection: Binding(get: { policy.folder ?? "" }, set: { policy.folder = $0.isEmpty ? nil : $0 })) {
                    Text("None").tag("")
                    ForEach(model.config.openFolders, id: \.self) { Text($0).tag($0) }
                }
            }
        }
        if policy.from == nil {
            KeepHereSection(host: model, item: isNew ? nil : policy.synced, name: first.name, folder: policy.folder, mark: $policy.onlyHere, keep: $keep)
        }
        GoesTo(host: model, policy: $policy, way: $way)
        if !isNew, policy.from == nil, let sync = model.sync, !sync.sharesByExit, let uid = policy.uid, let saved = model.config.policies.first(where: { $0.uid == uid }) {
            let used = model.config.effective(saved, in: nil).tunnels
            SharedTunnelsSection(sync: sync, policy: uid, tunnels: model.config.tunnels.filter { used.contains($0.id) })
        }
        Section {
            Toggle(isOn: Binding(get: { policy.allTraffic ?? false }, set: {
                policy.allTraffic = $0 ? true : nil
                policy.allTrafficRules = nil
                hideRules($0)
            })) {
                Text("Route All Traffic")
                Text("Every destination, private networks behind the tunnel included. Only the network that \(model.here) is on now stays direct. A private address the tunnel does not lead to cannot be reached. First in the list, this works like an ordinary VPN; last, it catches what no other policy took.")
            }
        } footer: {
            if !knowsPrivate, policy.allTraffic == true {
                Text("The Snake that runs the policies is older: with this on, private networks still stay outside the tunnel and saved rules still count. Update it to change that.")
            } else if hidden, let note = PolicyRules.hiddenNote(lines + here.ruleLines, lists: policy.lists.count) {
                Text(note)
            } else if policy.allTraffic == true, policy.allTrafficRules == true {
                Text("Its rules only block sites or leave them out.")
            }
        }
        .disabled(policy.from != nil)
        if hidden {
            if policy.from == nil, model.computer != nil || hadApps || !here.isUnused { appsSection }
        } else {
            ruleSections.disabled(locked)
            if isHiss, policy.from == nil, model.computer != nil || hadApps || !apps.isEmpty { appsSection }
            if isOne {
                OneTextSections(host: model, policy: $policy, text: rules, elsewhere: model.computer != nil, draft: { typed }) { _ in EmptyView() }
            }
        }
        Section {
            Picker(selection: $policy.pretends) {
                Text("Refused at Once").tag(false)
                Text("Left Unanswered").tag(true)
            } label: {
                Text("Blocked Connections Are")
                if !knowsDropMode {
                    Text("The Snake that runs the policies is older and would not keep this. Update it first.")
                }
            }
            .disabled(!knowsDropMode || locked)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if isHiss {
                    Text(verbatim: Hiss.blockedHelp)
                    Text(verbatim: Hiss.redirectHelp)
                } else {
                    Text("For drop: rules and for a policy that blocks. Left unanswered, a connection opens and stays silent, so the app does not learn that it is blocked and waits. A rule can say it for itself: drop[type=pretend]:ads.example.com or drop[type=reject]:ads.example.com.")
                    Text("A blocked site’s name is still looked up. To refuse the lookup too, write drop[blockDNS=true]:ads.example.com.")
                    Text("To connect to another server in place of a site’s own, write redirect:old.example.com;to:new.example.com. An address works on either side. The app keeps the old name. While Snake intercepts the old site (MITM tab), it asks the new server for the new name and gives the app its own certificate. Otherwise the new server is asked for the old name and needs a certificate for it.")
                    Text(tr("Some apps use an address without looking up a name. A route: rule can match the address’s own name too: route[matchReverseDNS=true]:**.example.com. Many addresses have no such name or only a general one, so do not rely on it alone."))
                }
            }
        }
    }

    /// The rules and the rule lists: what Route All Traffic hides.
    @ViewBuilder private var ruleSections: some View {
        let hiss = isHiss
        // What the box shows, not what is saved for it: the two can be in different versions.
        let parsed = hiss ? PolicyRules.appLines(apps) + PolicyRules.parse(rules) : lines
        Section {
            if policy.from == nil {
                RulesVersionRow(helper: model.helper, stop: model.hissStop(policy, sites: sites, here: here, elsewhere: model.computer != nil), rules: versioned, version: $version,
                                allTraffic: policy.allTraffic == true, lists: !policy.lists.isEmpty, offersOne: offersOne)
            }
            if isOne, let asOne, rules == asOne.shown.text { ShownAsOneNote(asOne.shown) }
            RuleEditor(text: typedRules, mode: .any, others: here.rules, label: tr("Rules"), placeholder: "example.com", wrong: $wrongRule)
            Text(PolicyRules.summary(parsed))
                .font(.caption)
                .foregroundStyle(.secondary)
            // In version 2 the rules count together: none of them is only here.
            if !hiss || !here.isUnused { hereBox }
        } header: {
            Text("Rules")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if isOne {
                    OneTextNote(host: model, text: rules, allTraffic: policy.allTraffic == true && policy.allTrafficRules != true, elsewhere: model.computer != nil)
                }
                if hiss {
                    Text(verbatim: Hiss.help)
                    if isOne { Text(verbatim: Hiss.oneHelp) }
                    if model.computer == nil { Text("iOS does not tell Snake which app a connection is from, so app(…) never matches on this \(deviceName).") }
                } else {
                    Text(tr("One rule per line; words are suggested above the keyboard as you type, and a dotted underline marks a line that needs fixing. example.com a site and its subdomains (.example.com only the subdomains, as on the router), asn:13335 a network, cidr:203.0.113.0/24 or a bare address a range, # a note (not kept when you save). ") + appsHelp)
                }
            }
        }
        if !listNames.isEmpty {
            let unread = hiss ? [] : model.config.hissLists
            Section {
                ForEach(listNames, id: \.self) { name in
                    Toggle(isOn: Binding(
                        get: { policy.lists.contains(name) },
                        set: { on in
                            policy.lists.removeAll { $0 == name }
                            if on { policy.lists.append(name) }
                        })) {
                        Text(name)
                        if let n = ruleCounts[name] {
                            Text(n == 1 ? tr("1 rule") : tr("\(n) rules"))
                        }
                        if unread.contains(name) { Text(verbatim: Hiss.listNeedsHiss) }
                    }
                    .disabled(unread.contains(name) && !policy.lists.contains(name))
                }
            } header: {
                Text("Rule Lists")
            } footer: {
                Text("The rules of a list count as if they stood in this policy. Change the lists themselves under Rule Lists.")
            }
        }
    }

    /// The app lines alone: with Route All Traffic they say whose traffic.
    @ViewBuilder private var appsSection: some View {
        Section {
            RuleEditor(text: $apps, mode: isHiss ? .apps : .any, label: tr("Apps"), placeholder: "app:/Applications/Safari.app", wrong: $wrongApp)
            if hidden, !here.isUnused { hereBox }
        } header: {
            Text("Apps")
        } footer: {
            Text(model.computer == nil ? appsHelp : tr("app: and the path of a program on \(model.here) is an app whose traffic is routed, !app: an app left out. No apps: the traffic of every app is routed."))
        }
    }

    /// Rules that only this device has.
    @ViewBuilder private var hereBox: some View {
        if model.showsRulesHere(policy, here) {
            RulesHereBox(host: model, here.rules) {
                RuleEditor(text: $here.rules, mode: .any, others: allRules, label: model.rulesHereTitle, placeholder: "example.com", wrong: $wrongHere)
            }
        }
    }

    private var appsHelp: String {
        model.computer == nil
            ? tr("A line that is struck through is not supported on this \(deviceName). It stays in the policy: app rules work on the computers that share it.")
            : tr("app: and the path of a program on \(model.here) an app, !app: an app left out. app[tag=web;route=false]: and a path only gives that app a name: then just the lines app[tag=web]:example.com are routed for it.")
    }

    /// Hides the rules but the app lines, or shows them all again.
    private func hideRules(_ hide: Bool) {
        let hide = hide && !isOne
        guard hide != hidesRules else { return }
        if isHiss {
            hadApps = hadApps || !apps.isEmpty
        } else if hide {
            apps = PolicyRules.splitApps(rules).apps
            hadApps = !apps.isEmpty
        } else {
            rules = PolicyRules.replacingApps(in: rules, with: apps)
        }
        hidesRules = hide
    }

    /// The rule lists to choose from; one that is gone still shows, to be
    /// switched off.
    private var listNames: [String] {
        // A followed policy uses its router's.
        let names = model.config.ruleLists.filter { policy.from == nil || $0.from?.router == policy.from?.router }.map(\.name)
        return names + policy.lists.filter { !names.contains($0) }
    }

    // MARK: MITM: what is opened of the connections it takes

    private var mitmTab: some View {
        let named = policy.allTraffic == true || !policy.lists.isEmpty || !((Hiss.isOnlyHead(rules) ? "" : rules) + apps + here.rules).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return PolicySitesTab(host: model, policy: $policy, sites: $sites, here: here.sites, takesNothing: !named, isHiss: isHiss || Hiss.isHiss(text: sites), elsewhere: model.computer != nil, draft: { typed }) {
            RuleEditor(text: $sites, mode: .intercept, label: tr("Sites to Intercept"), placeholder: "example.com", wrong: $wrongSite)
            if model.showsRulesHere(policy, here), !isHiss || !here.sites.isEmpty {
                RulesHereBox(host: model, here.sites) {
                    RuleEditor(text: $here.sites, mode: .intercept, label: model.rulesHereTitle, placeholder: "example.com", wrong: $wrongSiteHere)
                }
            }
            if (sites + "\n" + here.sites).range(of: #"(?m)^\s*\w+\s*\[([^\]]*;)?\s*app\s*="#, options: [.regularExpression, .caseInsensitive]) != nil {
                Text(verbatim: "app=: " + tr("iOS does not tell Snake which app a connection is from."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        } apps: { _ in EmptyView() }
    }

    // MARK: The options of a policy that follows a router

    @ViewBuilder private var leakTab: some View {
        FollowedOptions(host: model, policy: $policy).disabled(locked)
        LeakSections(host: model, leak: $leak, draft: $dnsDraft, chooses: false, owner: .policy(policy.id)).disabled(locked)
    }

    /// The policy with the rules as they are typed. While one of them has a
    /// problem, with those that it had.
    private var typed: Policy {
        var p = policy.withoutHere
        if p.from == nil || differs(from: policy) { _ = PolicyRules.apply(lines, to: &p) }
        p.setSites(kept.sites, here: here.sites)
        return here.added(to: p, was: policy)
    }

    /// - Parameter saving: the answer about tunnels added here: those to save
    ///   in iCloud. nil: not asked yet.
    private func save(saving: Set<String>? = nil) {
        complaint = nil
        guard keep.isAnswered(model, isNew ? nil : policy.synced, name: first.name, mark: policy.onlyHere, folder: policy.folder) else { return }
        if keep.takes {
            model.settle(.take, of: policy.synced)
            return dismiss()
        }
        var p = policy.withoutHere
        p.name = p.name.trimmingCharacters(in: .whitespaces)
        let parsed = lines
        // Unchanged, a router's rules stay as they are written there.
        guard p.from != nil && !differs(from: policy) || PolicyRules.apply(parsed, to: &p) else {
            complaint = PolicyRules.problems(parsed).first
            hideRules(false)
            tab = .rules
            return
        }
        if let wrong = complaintAboutRules(p.from != nil && !differs(from: policy)) {
            complaint = wrong.text
            // Its line is in a box that does not show now.
            if wrong.tab == .rules, wrongShownApp == nil { hideRules(false) }
            tab = wrong.tab
            return
        }
        if let missing = dnsDraft.shown(leak).missing {
            complaint = missing
            tab = .leak
            return
        }
        if policy.from != nil, leak != oldLeak { p.leak = leak.isEmpty ? nil : leak }
        if policy.from == nil, model.config.useExits == true, (p.exit ?? "").isEmpty {
            complaint = tr("Choose where it goes.")
            tab = .rules
            return
        }
        p.setSites(kept.sites, here: here.sites)
        if let why = model.complaint(about: here, in: p, was: policy) {
            complaint = why
            hideRules(false)
            tab = .rules
            return
        }
        p = here.added(to: p, was: policy)
        model.config.keepHold(&p, since: opened)
        if p.from == nil, let why = model.config.hissComplaint(about: p) {
            hideRules(false)
            (complaint, tab) = (why, Hiss.isHiss(p.domains) && !isOne ? .mitm : .rules)
            return
        }
        let was = opened?.policies.first { $0.id == p.id }
        let asks = model.config.newMITM(of: p, since: was).filter { !saidYes.contains($0) }
        guard asks.isEmpty || model.computer != nil else {
            asksAbout = asks
            return
        }
        // Of a router's policy, only a change of the router's part can
        // replace a newer one. No longer allowed, the router refuses it, and
        // what was typed can be edited again.
        if p.from != nil, policy.name == was?.name { p.name = policy.name }
        let changesRouter = was.map { !p.sameOnRouter(as: $0) } == true
        if !isNew, p.from == nil || changesRouter, let changed = model.changedElsewhere(&base, { c in
            if p.from != nil { return c.routersPart(of: p.id) }
            var part = ClientConfig()
            part.policies = c.policies.filter { $0.id == p.id }.map(\.bySettings)
            part.profiles = c.profiles.map {
                var prof = Profile(id: $0.id, name: "")
                if $0.policies.contains(p.id) { prof.policies = [p.id] }
                prof.exits = $0.exits?[String(p.id)].map { [String(p.id): $0] }
                return prof
            }
            return part
        }) {
            complaint = changed
            return
        }
        if p.from != nil {
            if let was { saveFollowed(p, was: was, changesRouter: changesRouter) }
            return
        }
        // One of this name came while the editor was open: also when this
        // one was saved before and only the answer was lost.
        if isNew, let was = base, model.config.policies.contains(where: { q in
            q.name == p.name && !was.policies.contains { $0.id == q.id }
        }) {
            base = model.config
            complaint = tr("“\(p.name)” is on the list already. Save again to add another one, or cancel to keep that one.")
            return
        }
        var c = model.config
        // The number may have been taken meanwhile, by another app.
        if isNew { p.id = c.nextPolicyID }
        if let f = p.folder, !c.folders.contains(where: { $0.name == f }) {
            c.folders.append(Folder(name: f))
        }
        if keep.choice == .both { p.makeTwin() }
        c.save(p, way, before: before)
        c.groupFolders()
        let new = model.usesOnlyHere(p, in: c)
        guard new.allSatisfy(shares.contains) else {
            uses = new
            return
        }
        c.share(new)
        if saving == nil, let new = model.sync?.toAsk(c, since: opened ?? model.config, policy: p.id), !new.isEmpty {
            asking = new
            return
        }
        // Shown at once; a refusal is undone with an alert that offers
        // to edit it again.
        model.apply(c, what: tr("Saving “\(p.name)”"), draft: .policy(p, isNew: isNew, way: way, before: before, version: version), base: base, onSaved: { [sync = model.sync] in
            if let saving, let sync { Task { await sync.saveInICloud(saving) } }
        })
        model.settle(keep.choice, of: isNew ? nil : policy.synced)
        dismiss()
    }

    private func remove() {
        var c = model.config
        c.removePolicy(id: policy.id)
        model.apply(c, what: tr("Deleting “\(policy.name)”"))
        dismiss()
    }

    /// The switches, the folder and the MITM tab are saved here, the rest on
    /// the router.
    private func saveFollowed(_ p: Policy, was: Policy, changesRouter: Bool) {
        var c = model.config
        c.saveOwn(p, opened: was, profiles: way.profiles, were: opened?.profiles(using: p.id) ?? way.profiles)
        if !c.same(as: model.config) { model.apply(c, what: tr("Saving “\(p.name)”"), draft: .policy(p, isNew: false, way: way), base: base) }
        if changesRouter { model.editFollowed(p, base: base, opened: opened) }
        dismiss()
    }
}

/// A folder: its name, its place, and whether its policies are on.
struct SettingsEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let folder: String
    /// What was typed before a refused save ("Edit Again"); nil reads the configuration.
    var draft: Folder? = nil
    @State private var name = ""
    @State private var off = false
    @State private var onlyHere: Bool?
    @State private var keep = KeepHere()
    /// The folder this one is in ("": the top level).
    @State private var parent = ""
    @State private var complaint: String?
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    Toggle("Policies in This Folder Are On", isOn: Binding(get: { !off }, set: { off = !$0 }))
                    Picker("Inside", selection: $parent) {
                        Text("No Folder").tag("")
                        ForEach(possibleParents, id: \.self) { Text($0).tag($0) }
                    }
                } footer: {
                    Text("Switching a folder off switches off all in it.")
                }
                KeepHereSection(host: model, item: .folder(folder), name: folder, folder: parent.isEmpty ? nil : parent, mark: $onlyHere, keep: $keep)
                Section {
                    Button("Delete Folder", role: .destructive) { deleteFolder() }
                } footer: {
                    Text("What is in it stays, one level up.")
                }
                if let complaint {
                    Section("Could Not Save") {
                        Label(complaint.sentence, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(tr("Folder \(folder)"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .asksToKeepHere($keep, mark: $onlyHere, host: model) { save() }
        .onAppear(perform: load)
        .holdsNotices()
    }

    /// Folders this one can go in: not itself, nor one inside it.
    private var possibleParents: [String] {
        model.config.folders.filter { $0.from == nil }.map(\.name).filter { f in
            !model.config.folder(f, isIn: folder)
        }
    }

    private func load() {
        guard base == nil else { return }
        base = model.editorBase()
        guard let f = draft ?? model.config.folders.first(where: { $0.name == folder }) else { return name = folder }
        name = f.name
        off = f.off ?? false
        onlyHere = f.onlyHere
        parent = f.parent ?? ""
    }

    private func save() {
        guard keep.isAnswered(model, .folder(folder), name: folder, mark: onlyHere, folder: parent.isEmpty ? nil : parent) else { return }
        if keep.takes {
            model.settle(.take, of: .folder(folder))
            return dismiss()
        }
        if let changed = model.changedElsewhere(&base, { c in
            var part = ClientConfig()
            part.folders = c.folders.filter { $0.name == folder }
            return part
        }) {
            complaint = changed
            return
        }
        var c = model.config
        let newName = name.trimmingCharacters(in: .whitespaces)
        if newName != folder, c.folders.contains(where: { $0.name == newName }) {
            complaint = tr("There is a folder \"\(newName)\" already.")
            return
        }
        var f = c.folders.first(where: { $0.name == folder }) ?? Folder(name: folder)
        let oldParent = f.parent ?? ""
        f.name = newName
        f.off = off ? true : nil
        f.onlyHere = onlyHere
        if let i = c.folders.firstIndex(where: { $0.name == folder }) {
            c.folders[i] = f
        } else {
            c.folders.append(f)
        }
        for i in c.policies.indices where c.policies[i].folder == folder {
            c.policies[i].folder = newName
        }
        // Folders inside it follow a new name.
        for i in c.folders.indices where c.folders[i].parent == folder {
            c.folders[i].parent = newName
        }
        // Moved into another folder: last in it (SnakeKit keeps the
        // list order and refuses a folder inside itself).
        if parent != oldParent {
            c.move(.folder(newName), toEndOf: parent.isEmpty ? nil : parent)
        }
        f.parent = parent.isEmpty ? nil : parent
        // With all that is in it.
        if let choice = keep.choice { model.mark(.folder(newName), choice, in: &c) }
        model.apply(c, what: tr("Saving the folder “\(folder)”"), draft: .folder(folder, f), base: base)
        model.settle(keep.choice, of: .folder(folder), now: .folder(newName))
        dismiss()
    }

    /// Takes the folder away; its policies stay, outside any folder.
    private func deleteFolder() {
        var c = model.config
        // What was in it moves up to the folder it was in.
        let up = c.folders.first { $0.name == folder }?.parent
        c.folders.removeAll { $0.name == folder }
        for i in c.policies.indices where c.policies[i].folder == folder {
            c.policies[i].folder = up
        }
        for i in c.folders.indices where c.folders[i].parent == folder {
            c.folders[i].parent = up
        }
        c.groupFolders()
        model.apply(c, what: tr("Deleting the folder “\(folder)”"))
        dismiss()
    }
}

/// Copies policies of the saved router of this network: rules and
/// options only, tunnels matched by name.
struct CopySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var copies: RouterCopies?
    @State private var picked = Set<String>()
    @State private var problem: String?
    @State private var working = false
    /// The icons the router's page shows, when it asks for them.
    @State private var entry: PairEntry?
    /// Off once the sheet is closed: a refusal then becomes an alert.
    @State private var shown = SheetShown()

    var body: some View {
        NavigationStack {
            Group {
                if copies == nil, let entry {
                    IconEntryView(prompt: tr("Tap the \(entry.count) icons the router shows, in the same order. The same icon can come more than once. To see them, open Policies on the router's Snake page and press “Let a device copy”."),
                                  entry: Binding(get: { self.entry ?? entry }, set: { self.entry = $0 }),
                                  action: tr("Continue"), sent: working ? tr("Asking the router…") : nil, problem: problem) {
                        Task { await ask(icons: self.entry?.numbers) }
                    }
                } else {
                    form
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle("Copy from a Router")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { shown.isShown = false; dismiss() } }
                if copies != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Copy") { copy() }
                            .disabled(picked.isEmpty || working)
                    }
                }
            }
        }
        .task { await ask() }
        .holdsNotices()
        .onDisappear { shown.isShown = false }
    }

    private var form: some View {
        Form {
            if let copies {
                Section {
                    if copies.policies.isEmpty {
                        Text("This router has no policies to copy.").foregroundStyle(.secondary)
                    }
                    ForEach(copies.policies) { p in
                        Toggle(isOn: Binding(get: { picked.contains(p.name) },
                                             set: { if $0 { picked.insert(p.name) } else { picked.remove(p.name) } })) {
                            Text(p.name)
                            Text(summary(p))
                        }
                    }
                } header: {
                    Text("Policies of \(copies.router ?? tr("the Router"))")
                } footer: {
                    Text("Copies go into a folder named after the router, after your other policies. Their tunnels are the tunnels of \(model.here) with the same names; a copy without one goes via the router when the router has a tunnel of \(model.here), else it is saved off for you to finish. On the router's own network a copy leaves the traffic to the router. Tunnel keys and the router's device lists are never copied.")
                }
            } else if problem == nil {
                ProgressView("Asking the router…")
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                if copies == nil {
                    Button("Try Again") { Task { await ask() } }
                        .disabled(working)
                }
            }
        }
    }

    /// Asks the router for its policies, or with the icons entered.
    private func ask(icons: [Int]? = nil) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            let c = if let icons { try await model.helper.copies(icons: icons) } else { try await model.helper.copies() }
            problem = c.problem.map(said)
            if let count = c.enter, count > 0 {
                entry = PairEntry(count: count)
            } else {
                entry = nil
                copies = c
                picked = Set(c.policies.map(\.name))
            }
        } catch {
            // Entered icons stay: they may be sent again when the answer
            // got lost.
            problem = model.reason(error)
        }
    }

    private func summary(_ p: CopyPolicy) -> String {
        var parts: [String] = []
        let places = Hiss.places(p.domains) + p.asns.count + p.cidrs.count
        parts.append(places == 1 ? tr("1 rule") : tr("\(places) rules"))
        if !p.tunnels.isEmpty { parts.append(tr("through ") + p.tunnels.joined(separator: tr(", then "))) }
        if !p.enabled { parts.append(tr("off")) }
        return parts.joined(separator: ", ")
    }

    private func copy() {
        working = true
        Task {
            do {
                let pols = try await model.helper.copyPolicies(names: Array(picked), id: copies?.id)
                // Canceled before anything was changed.
                guard shown.isShown else { return }
                var c = model.config
                c.addCopies(pols)
                if let complaint = await model.save(c) {
                    problem = complaint
                    if !shown.isShown { model.say(tr("Could Not Save"), tr("Copying the policies: \(complaint)")) }
                } else {
                    dismiss()
                }
            } catch {
                problem = model.reason(error)
            }
            working = false
        }
    }
}
