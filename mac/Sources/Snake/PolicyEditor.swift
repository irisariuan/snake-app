import AppKit
import SnakeKit
import SwiftUI
import UniformTypeIdentifiers

/// The policy editor: one tab per question.
struct PolicyEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, Hashable, CaseIterable {
        case rules, leak, mitm

        var title: LocalizedStringKey {
            switch self {
            case .rules: "Rules"
            case .leak: "Leak Protection"
            case .mitm: "MITM"
            }
        }
    }

    @State private var policy: Policy
    /// Sites, networks and addresses.
    @State private var rules: String
    /// The MITM tab.
    @State private var sites: String
    /// app: and !app: lines.
    @State private var apps: String
    /// The version of the rule language they are in, and the way back.
    @State private var version: RulesVersion
    /// The lines of the three that only this device has.
    @State private var here: RulesHereText
    @State private var firstHere: RulesHereText
    @State private var leak: Leak
    @State private var dnsDraft = DNSDraft()
    @State private var tab: Tab = .rules
    /// Shows the site rules with Route All Traffic on: a save was refused,
    /// and the reason may be in them.
    @State private var showsRules: Bool
    @State private var choosingApp = false
    @State private var choosingProcess = false
    @State private var choosingFolder = false
    /// What is chosen goes in the box of this device.
    @State private var addsHere = false
    @State private var leaving = false
    /// Lines the helper would refuse, of the boxes.
    @State private var wrongRule: WrongRule?
    @State private var wrongApp: WrongRule?
    @State private var wrongSite: WrongRule?
    @State private var wrongHere: WrongRule?
    @State private var wrongAppHere: WrongRule?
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
    /// A new policy goes before this one (RuleUse).
    private let before: Int?

    /// Where it goes, as typed before a refused save.
    private let typedWay: PolicyExits?

    /// refused: it opens with a change that is not saved.
    init(policy: Policy, isNew: Bool, before: Int? = nil, tab: Tab = .rules, way: PolicyExits? = nil, version: RulesVersion? = nil, refused: Bool = false) {
        let policy = policy.sayingVersion
        typedWay = way
        _version = State(initialValue: version ?? RulesVersion())
        self.before = before
        _showsRules = State(initialValue: refused)
        self.isNew = isNew
        _first = State(initialValue: policy)
        self.refused = refused
        let rest = policy.withoutHere, here = RulesHereText(policy, together: false)
        _sites = State(initialValue: rest.sitesText)
        _policy = State(initialValue: policy)
        _apps = State(initialValue: PolicyRules.appsText(of: rest))
        _rules = State(initialValue: PolicyRules.sitesText(of: rest))
        _here = State(initialValue: here)
        _firstHere = State(initialValue: here)
        var leak = policy.leak ?? Leak()
        // Followed: every option is set, also "the tunnel's own" server.
        if policy.from != nil, leak.dnsServer == "announced" { leak.dnsServer = nil }
        oldLeak = leak
        _leak = State(initialValue: leak)
        _tab = State(initialValue: tab)
    }

    private var knowsDropMode: Bool { model.status?.knows("drop_mode") ?? true }

    private var lines: [PolicyRules.Line] { PolicyRules.parse(kept.rules, mode: .sites) }
    /// An older helper leaves private networks out of Route All Traffic, and
    /// goes by the saved rules all the same.
    private var knowsPrivate: Bool { model.status?.knows("all_private") ?? true }
    /// Route All Traffic takes every site, so the site rules are hidden. They
    /// stay in the policy and are not used meanwhile.
    private var hidesRules: Bool { policy.allTraffic == true && policy.allTrafficRules != true && !showsRules && !isOne }
    private var isHiss: Bool { Hiss.isHiss(text: rules) }
    /// Its rules are one text, in version 2.1: there is no MITM tab.
    private var isOne: Bool { policy.from == nil && Hiss.isNewer(text: rules) && Hiss.hasNone(sites) }
    /// Both texts as they are saved.
    private var kept: (rules: String, sites: String) { asOne?.saved(rules, sites) ?? (rules, isOne ? "" : sites) }
    /// Version 2.1 can be chosen here. MITM rules that wait, or of another computer, stay where
    /// they are.
    private var offersOne: Bool { model.offersOneText && policy.mitmHeld != true && (model.computer == nil || Hiss.hasNone(sites)) }
    private var appLines: [PolicyRules.Line] { isHiss ? PolicyRules.appLines(apps) : PolicyRules.parse(apps, mode: .apps) }

    /// A router's policy (SnakeKit Follow.swift): where it goes is chosen
    /// there, and its rules and options are changed there too.
    private var tabs: [Tab] { policy.from == nil ? (isOne ? [.rules] : [.rules, .mitm]) : Tab.allCases }
    /// Something of a router's policy was changed and not saved.
    private var edited: Bool {
        guard let was = opened?.policies.first(where: { $0.id == policy.id }) else { return false }
        return policy != was || rules != PolicyRules.sitesText(of: was) || leak != oldLeak || dnsDraft.shown(leak).missing != nil || sites != was.sitesText
            || way.profiles != opened?.profiles(using: policy.id)
    }
    /// Something was changed and not saved: closing asks first.
    private var changed: Bool {
        let was = first.withoutHere
        return refused || policy != first || kept.rules != PolicyRules.sitesText(of: was) || apps != PolicyRules.appsText(of: was) || kept.sites != was.sitesText || here != firstHere || leak != oldLeak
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

    /// A line that the helper would refuse stops the save here, where it can
    /// be put right. A router's unchanged rules are not this editor's matter.
    private func complaintAboutRules(_ kept: Bool) -> (text: String, tab: Tab)? {
        if !kept, let text = wrongApp?.complaint(about: apps) ?? wrongRule?.complaint(about: rules)
            ?? wrongAppHere?.complaint(about: here.apps) ?? wrongHere?.complaint(about: here.rules) { return (text, .rules) }
        return (wrongSite?.complaint(about: sites) ?? wrongSiteHere?.complaint(about: here.sites)).map { ($0, .mitm) }
    }

    private var locked: Bool { policy.from != nil && model.status?.mayEdit(policy) != true }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Form {
                    // The tabs are the form's first row. In a sheet the
                    // title bar is not a toolbar: a principal toolbar item
                    // was not drawn there on the macOS 26 runner, and a
                    // picker above the form left a band of another colour.
                    if tabs.count > 1 {
                        Section {
                            Picker("Section", selection: $tab) {
                                ForEach(tabs, id: \.self) { t in
                                    Text(t.title).tag(t)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(maxWidth: .infinity)
                            .listRowBackground(Color.clear)
                        }
                    }
                    switch tab {
                    case .rules: rulesTab
                    case .leak: leakTab
                    case .mitm: mitmTab
                    }
                }
                .formStyle(.grouped)
                if let complaint {
                    Label(complaint, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .padding(8)
                }
            }
            .navigationTitle(isNew ? tr("New Policy") : tr("Edit Policy"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { leave() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(saving || policy.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .frame(minWidth: 660, idealWidth: 660, minHeight: 440, idealHeight: 640)
        .asksToKeepHere($keep, mark: $policy.onlyHere, host: model) { save() }
        .asksToDiscard(changed, asking: $leaving) { dismiss() }
        .asksToSave($asking, sync: model.sync) { save(saving: $0) }
        .asksWhatItUses($uses, name: policy.name) { share in
            if share { shares = uses } else { (policy.onlyHere, keep.choice) = (true, .keep) }
            save()
        }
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
            showsRules = true
            if tab == .mitm { tab = .rules }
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
        .fileImporter(isPresented: $choosingApp, allowedContentTypes: [.applicationBundle, .unixExecutable]) { result in
            if case .success(let url) = result {
                add(app: url.path(percentEncoded: false).trimmingSuffix("/"))
            }
        }
        .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications"))
        .sheet(isPresented: $choosingProcess) {
            ProcessPicker { rule in
                add(app: rule)
            }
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
                showsRules = isOne
            })) {
                Text("Route All Traffic")
                Text("Every destination of the policy's apps (of every app when none are listed), private networks behind the tunnel included. Only the network that \(model.here) is on now stays direct. A private address the tunnel does not lead to cannot be reached. First in the list, this works like an ordinary VPN; last, it catches what no other policy took.")
            }
        } footer: {
            if !knowsPrivate, policy.allTraffic == true {
                Text("The Snake that runs the policies is older: with this on, private networks still stay outside the tunnel and saved rules still count. Update it to change that.")
            } else if hidesRules, let note = PolicyRules.hiddenNote(lines + here.ruleLines, lists: policy.lists.count) {
                Text(note)
            } else if policy.allTraffic == true, policy.allTrafficRules == true {
                Text("Its rules only block sites or leave them out.")
            }
        }
        .disabled(policy.from != nil)
        if policy.from == nil { appSections }
        if !hidesRules { siteSections }
        if isOne {
            OneTextSections(host: model, policy: $policy, text: rules, elsewhere: model.computer != nil, draft: { typed }) { contentApps($0) }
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

    /// The sites and the rule lists: what Route All Traffic hides.
    @ViewBuilder private var siteSections: some View {
        let hiss = isHiss
        // What the box shows, not what is saved for it: the two can be in different versions.
        let parsed = PolicyRules.parse(rules, mode: .sites)
        Section {
            if policy.from == nil {
                RulesVersionRow(helper: model.helper, stop: model.hissStop(policy, sites: sites, here: here, elsewhere: model.computer != nil), rules: Binding(
                    get: { .init(text: rules, apps: apps, sites: sites) },
                    set: { (rules, apps, sites) = ($0.text, $0.apps, $0.sites) }), version: $version, allTraffic: policy.allTraffic == true, lists: !policy.lists.isEmpty, offersOne: offersOne)
            }
            if isOne, let asOne, rules == asOne.shown.text { ShownAsOneNote(asOne.shown) }
            RuleEditor(text: $rules, mode: .sites, apps: here.apps.isEmpty ? apps : apps + "\n" + here.apps, label: tr("Rules"), placeholder: "example.com", locked: locked, wrong: $wrongRule)
            Text(PolicyRules.summary(parsed))
                .font(.caption)
                .foregroundStyle(.secondary)
            // In version 2 the rules count together: none of them is only here.
            if model.showsRulesHere(policy, here), !hiss || !here.ruleLines.allSatisfy({ $0.kind == .blank }) {
                RulesHereBox(host: model, here.rules) {
                    RuleEditor(text: $here.rules, mode: .sites, apps: apps + "\n" + here.apps, label: model.rulesHereTitle, placeholder: "example.com", wrong: $wrongHere)
                }
            }
        } header: {
            Text("Sites and Addresses")
        } footer: {
            if isOne {
                VStack(alignment: .leading, spacing: 6) {
                    OneTextNote(host: model, text: rules, allTraffic: policy.allTraffic == true && policy.allTrafficRules != true, elsewhere: model.computer != nil)
                    Text(verbatim: Hiss.help)
                    Text(verbatim: Hiss.oneHelp)
                }
            } else {
                Text(hiss ? Hiss.help : tr("One rule per line; words, sites and paths are suggested as you type (F5 shows them again), and a dotted underline marks a line that needs fixing. example.com a site and its subdomains (.example.com only the subdomains, as on the router), asn:13335 a network, cidr:203.0.113.0/24 or a bare address a range, # a note (not kept when you save). With apps above, only these sites in those apps; with no rules here, everything those apps do. app[tag=safari]:example.com is a site for the apps with that tag only, app:(name:curl):example.com for one app that needs no line above."))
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
            .disabled(locked)
        }
    }

    /// The rule lists to choose from; one that is gone still shows, to be
    /// switched off.
    private var listNames: [String] {
        // A followed policy uses its router's.
        let names = model.config.ruleLists.filter { policy.from == nil || $0.from?.router == policy.from?.router }.map(\.name)
        return names + policy.lists.filter { !names.contains($0) }
    }

    // MARK: Apps: which programs the policy covers

    @ViewBuilder private var appSections: some View {
        let parsed = appLines
        Section {
            RuleEditor(text: $apps, mode: .apps, label: tr("Apps"), placeholder: "app:/Applications/Safari.app", wrong: $wrongApp)
            HStack {
                Text(PolicyRules.summary(parsed))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                addButtons(here: false)
                    .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
                        if case .success(let url) = result {
                            add(app: "folder:" + url.path(percentEncoded: false).trimmingSuffix("/"))
                        }
                    }
            }
            if model.showsRulesHere(policy, here) {
                RulesHereBox(host: model, here.apps) {
                    RuleEditor(text: $here.apps, mode: .apps, label: model.rulesHereTitle, placeholder: "app:/Applications/Safari.app", wrong: $wrongAppHere)
                    HStack {
                        Spacer()
                        addButtons(here: true)
                    }
                }
            }
        } header: {
            Text("Apps")
        } footer: {
            Text(tr("One app per line. app: an app this policy covers, !app: an app it leaves out, # a note (not kept when you save). After app: write a path (that file, or anything inside that app or folder), folder:/path (every program in that folder), exact:/path (that file only), where:/Users/*/Downloads/** (a pattern over the whole path: * within one folder, ** across folders; also where:~text and where:re:regex), name:Google Chrome* or name:~chrome or name:/regex/ (the program's name), or pid:4321. app[tag=safari;route=false]:/Applications/Safari.app only gives Safari a name: then just the lines app[tag=safari]:… under Sites and Addresses are routed for it. Without route=false the app is covered as usual; apps with the same tag are a group. No apps: the policy covers every app."))
        }
        let appRules = PolicyRules.appRules(in: apps)
        Section {
            Toggle(isOn: Binding(
                get: { AppRules.allHaveChildren(appRules) },
                set: { apps = PolicyRules.replacingAppRules(in: apps, with: AppRules.setChildren(appRules, $0)) })) {
                Text("Include Programs These Apps Start")
                Text("For example the commands run in a terminal, or the tools an editor runs. To cover only some steps down, write the number yourself: app:children[depth=1]: is what the app starts itself, depth=2 also what those programs start.")
            }
            .disabled(appRules.isEmpty)
        }
    }

    /// They look on this Mac.
    @ViewBuilder private func addButtons(here: Bool) -> some View {
        HStack {
            if model.computer == nil {
                Button("Add App…") { (addsHere, choosingApp) = (here, true) }
                Button("Add Running Process…") { (addsHere, choosingProcess) = (here, true) }
                Button("Add Folder…") { (addsHere, choosingFolder) = (here, true) }
            }
        }
    }

    private func add(app rule: String) {
        if addsHere { here.apps = PolicyRules.adding(apps: [rule], to: here.apps) } else { apps = PolicyRules.adding(apps: [rule], to: apps) }
    }

    // MARK: MITM: what is opened of the connections it takes

    private var mitmTab: some View {
        let named = policy.allTraffic == true || !policy.lists.isEmpty || !((Hiss.isOnlyHead(rules) ? "" : rules) + apps + here.rules + here.apps).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return PolicySitesTab(host: model, policy: $policy, sites: $sites, here: here.sites, takesNothing: !named, isHiss: isHiss || Hiss.isHiss(text: sites), elsewhere: model.computer != nil, draft: { typed }) {
            RuleEditor(text: $sites, mode: .intercept, label: tr("Sites to Intercept"), placeholder: "example.com", wrong: $wrongSite)
            if model.showsRulesHere(policy, here), !isHiss || !here.sites.isEmpty {
                RulesHereBox(host: model, here.sites) {
                    RuleEditor(text: $here.sites, mode: .intercept, label: model.rulesHereTitle, placeholder: "example.com", wrong: $wrongSiteHere)
                }
            }
        } apps: { contentApps($0) }
    }

    /// Of a content rule.
    private func contentApps(_ apps: Binding<String>) -> some View {
        Section {
            RuleEditor(text: apps, mode: .apps, label: tr("Apps"), placeholder: "app:/Applications/Safari.app")
        } header: {
            Text("Apps")
        } footer: {
            Text("One app per line, as in a policy. Empty: every app.")
        }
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
        if p.from == nil || rules != PolicyRules.sitesText(of: policy) { _ = PolicyRules.apply(appLines + lines, to: &p) }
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
        if let problem = PolicyRules.problems(appLines).first {
            complaint = tr("Apps, ") + problem
            tab = .rules
            return
        }
        if let problem = PolicyRules.problems(lines).first {
            complaint = tr("Rules, ") + problem
            showsRules = true
            tab = .rules
            return
        }
        if let wrong = complaintAboutRules(p.from != nil && rules == PolicyRules.sitesText(of: policy)) {
            complaint = wrong.text
            if wrong.tab == .rules { showsRules = true }
            tab = wrong.tab
            return
        }
        // Unchanged, a router's rules stay as they are written there.
        if p.from == nil || rules != PolicyRules.sitesText(of: policy) { _ = PolicyRules.apply(appLines + lines, to: &p) }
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
            (complaint, showsRules, tab) = (why, true, .rules)
            return
        }
        p = here.added(to: p, was: policy)
        model.config.keepHold(&p, since: opened)
        if p.from == nil, let why = model.config.hissComplaint(about: p) {
            (complaint, showsRules, tab) = (why, true, Hiss.isHiss(p.domains) && !isOne ? .mitm : .rules)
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
        // Shown at once; a refusal is undone with an alert (AppModel.apply).
        model.apply(c, what: tr("Saving “\(p.name)”"), draft: .policy(p, isNew: isNew, way: way, before: before, version: version), base: base, onSaved: { [sync = model.sync] in
            if let saving, let sync { Task { await sync.saveInICloud(saving) } }
        })
        model.settle(keep.choice, of: isNew ? nil : policy.synced)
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

/// A folder's name, and whether its policies are on.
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
    @State private var complaint: String?
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    Toggle("Policies in This Folder Are On", isOn: Binding(get: { !off }, set: { off = !$0 }))
                }
                KeepHereSection(host: model, item: .folder(folder), name: folder, folder: model.config.folders.first { $0.name == folder }?.parent, mark: $onlyHere, keep: $keep)
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(tr("Folder \(folder)"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .destructiveAction) {
                    Button("Delete Folder", role: .destructive) { deleteFolder() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .frame(minWidth: 460, minHeight: 220)
        .asksToKeepHere($keep, mark: $onlyHere, host: model) { save() }
        .onAppear(perform: load)
    }

    private func load() {
        if base == nil { base = model.editorBase() }
        guard let f = draft ?? model.config.folders.first(where: { $0.name == folder }) else { return name = folder }
        name = f.name
        off = f.off ?? false
        onlyHere = f.onlyHere
    }

    private func save() {
        guard keep.isAnswered(model, .folder(folder), name: folder, mark: onlyHere, folder: model.config.folders.first { $0.name == folder }?.parent) else { return }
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
        // With all that is in it.
        if let choice = keep.choice { model.mark(.folder(newName), choice, in: &c) }
        model.apply(c, what: tr("Saving the folder “\(folder)”"), draft: .settings(folder: folder, f), base: base)
        model.settle(keep.choice, of: .folder(folder), now: .folder(newName))
        dismiss()
    }

    /// Takes the folder away; what was in it moves up a level.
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
    /// Off once the sheet is closed: a refused save then becomes an alert.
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
            .navigationTitle("Copy Policies from a Router")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if copies != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Copy") { copy() }
                            .disabled(picked.isEmpty || working)
                    }
                }
            }
        }
        .frame(minWidth: copies == nil && entry != nil ? 680 : 520, minHeight: copies == nil && entry != nil ? 560 : 420)
        .onDisappear { shown.isShown = false }
        .task { await ask() }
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
        .formStyle(.grouped)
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
            problem = error.localizedDescription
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
                var c = model.config
                c.addCopies(pols)
                if let complaint = await model.save(c, sheet: tr("Copying the router's policies"), shown: shown) {
                    problem = complaint
                } else {
                    dismiss()
                }
            } catch {
                problem = error.localizedDescription
            }
            working = false
        }
    }
}
