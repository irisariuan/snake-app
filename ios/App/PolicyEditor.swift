import SnakeMobile
import SwiftUI

/// The policy editor: one tab per question.
struct PolicyEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, Hashable, CaseIterable {
        case rules, away, routers, leak, mitm

        var title: LocalizedStringKey {
            switch self {
            case .rules: "Rules"
            case .away: "Away"
            case .routers: "Routers"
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
    @State private var leak: Leak
    @State private var dnsDraft = DNSDraft()
    @State private var tab: Tab
    /// The router shown on the Routers tab ("": all the others).
    @State private var router = ""
    @State private var leaving = false
    @State private var deleting = false
    /// Lines the helper would refuse, of the boxes.
    @State private var wrongRule: WrongRule?
    @State private var wrongApp: WrongRule?
    @State private var wrongSite: WrongRule?
    /// What the editor opened with. After a refused save that is not saved
    /// either.
    private let first: Policy
    private let refused: Bool
    @State private var firstProfiles: Set<Int> = []
    @State private var saving = false
    @State private var complaint: String?
    /// Tunnels added here to a policy that shares its whole list.
    @State private var asking: [Tunnel] = []
    /// The profiles this policy is in (ids); read from the configuration on appear.
    @State private var inProfiles: Set<Int> = []
    @State private var profilesRead = false
    /// What the options were when the editor opened.
    private let oldLeak: Leak
    /// How many rules each rule list has.
    @State private var ruleCounts: [String: Int] = [:]
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?
    /// The same when the editor opened: `base` moves on with a warning.
    @State private var opened: ClientConfig?
    private let isNew: Bool

    /// The profiles as chosen before a refused save.
    private let typedProfiles: Set<Int>?

    /// A new policy goes before this one (RuleUse).
    private let before: Int?

    /// refused: it opens with a change that is not saved.
    init(policy: Policy, isNew: Bool, before: Int? = nil, tab: Tab = .rules, inProfiles: Set<Int>? = nil, refused: Bool = false) {
        self.isNew = isNew
        self.before = before
        first = policy
        self.refused = refused
        _sites = State(initialValue: policy.sitesText)
        typedProfiles = inProfiles
        _tab = State(initialValue: tab)
        _policy = State(initialValue: policy)
        let text = PolicyRules.text(of: policy)
        let apps = PolicyRules.splitApps(text).apps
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

    /// An older helper would drop the country, and the policy would come out
    /// anywhere.
    private var knowsCountry: Bool { model.status?.knows("country") ?? true }
    private var knowsSelection: Bool { model.status?.knows("selection") ?? true }
    /// An older helper leaves private networks out of Route All Traffic, and
    /// goes by the saved rules all the same.
    private var knowsPrivate: Bool { model.status?.knows("all_private") ?? true }
    private var knowsDropMode: Bool { model.status?.knows("drop_mode") ?? true }

    private var lines: [PolicyRules.Line] { PolicyRules.parse(allRules) }
    private var allRules: String { hidesRules ? PolicyRules.replacingApps(in: rules, with: apps) : rules }

    /// A router's policy (SnakeKit Follow.swift): where it goes is chosen
    /// there, and its rules and options are changed there too.
    private var tabs: [Tab] { policy.from == nil ? Tab.allCases : [.rules, .leak, .mitm] }
    /// Something of a router's policy was changed and not saved.
    private var edited: Bool {
        guard let was = opened?.policies.first(where: { $0.id == policy.id }) else { return false }
        return policy != was || rules != PolicyRules.text(of: was) || leak != oldLeak || dnsDraft.shown(leak).missing != nil || sites != was.sitesText
            || inProfiles != opened?.profiles(using: policy.id)
    }
    /// Something was changed and not saved: closing asks first.
    private var changed: Bool {
        refused || policy != first || rules != PolicyRules.text(of: first) || (hidesRules && apps != PolicyRules.splitApps(rules).apps) || sites != first.sitesText || leak != oldLeak
            || dnsDraft.shown(leak).missing != nil || (profilesRead && inProfiles != firstProfiles)
    }

    private func leave() {
        if changed { leaving = true } else { dismiss() }
    }

    /// Of the box that shows the app lines alone.
    private var wrongShownApp: String? { hidesRules ? wrongApp?.complaint(about: apps) : nil }

    /// A line that the helper would refuse stops the save here, where it can
    /// be put right. A router's unchanged rules are not this editor's matter.
    private func complaintAboutRules(_ kept: Bool) -> (text: String, tab: Tab)? {
        if !kept, let text = wrongShownApp ?? wrongRule?.complaint(about: allRules) { return (text, .rules) }
        return wrongSite?.complaint(about: sites).map { ($0, .mitm) }
    }

    private var locked: Bool { policy.from != nil && model.status?.mayEdit(policy) != true }

    /// The policy as the level above leaves it: what unset fields come to.
    private var above: Policy {
        var p = policy
        p.tunnels = []
        p.missing = nil
        p.killSwitch = nil
        p.leak = nil
        return model.config.effective(p)
    }

    var body: some View {
        NavigationStack {
            Form {
                switch tab {
                case .rules: rulesTab
                case .away: awayTab
                case .routers: routersTab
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
            .onAppear {
                ruleCounts = model.config.ruleCounts
                guard !profilesRead else { return }
                profilesRead = true
                base = model.editorBase()
                opened = base
                let c = model.config
                if let typedProfiles {
                    inProfiles = typedProfiles
                } else if isNew {
                    // A new policy joins the profile running now, so it works
                    // where it is made (or the default profile).
                    if let id = model.status?.profile?.id ?? c.defaultProfile { inProfiles = [id] }
                } else {
                    inProfiles = c.profiles(using: policy.id)
                }
                firstProfiles = inProfiles
            }
            // Below the title bar, which is too narrow for five parts: their
            // names were cut off there.
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Part", selection: $tab) {
                        ForEach(tabs, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    // Why it was not saved: here, as the end of the form is out of sight.
                    if let complaint {
                        Label(complaint.sentence, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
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
        .environment(\.levelAbove, model.config.levelAbove(policyIn: policy.folder))
        .asksToDiscard(changed, asking: $leaving) { dismiss() }
        .holdsNotices()
        .asksToSave($asking, sync: model.sync) { save(saving: $0) }
    }

    // MARK: Rules: what the policy catches

    @ViewBuilder private var rulesTab: some View {
        if let from = policy.from { FollowedNote(host: model, policy: policy, from: from, edited: edited) { dismiss() } }
        Section {
            TextField("Name", text: $policy.name)
                .disabled(locked)
            if model.config.profiles.isEmpty {
                Toggle("On", isOn: $policy.enabled)
            }
            if model.config.followedRouter(of: policy.folder) == nil {
                Picker("Folder", selection: Binding(get: { policy.folder ?? "" }, set: { policy.folder = $0.isEmpty ? nil : $0 })) {
                    Text("None").tag("")
                    ForEach(model.config.openFolders, id: \.self) { Text($0).tag($0) }
                }
            }
        }
        if !model.config.profiles.isEmpty {
            Section {
                ForEach(model.config.profiles) { prof in
                    Toggle(prof.name, isOn: Binding(
                        get: { inProfiles.contains(prof.id) },
                        set: { if $0 { inProfiles.insert(prof.id) } else { inProfiles.remove(prof.id) } }))
                }
                Toggle("When No Profile Runs", isOn: $policy.enabled)
            } header: {
                Text("On In")
            } footer: {
                Text("Each profile keeps its own on and off for every policy: switching profile switches the policies too. The switch in the policy list changes the profile running now.")
            }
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
            } else if hidesRules, let note = PolicyRules.hiddenNote(lines, lists: policy.lists.count) {
                Text(note)
            } else if policy.allTraffic == true, policy.allTrafficRules == true {
                Text("Its rules only block sites or leave them out.")
            }
        }
        .disabled(policy.from != nil)
        if hidesRules {
            if policy.from == nil, model.computer != nil || hadApps { appsSection }
        } else {
            ruleSections.disabled(locked)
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
                Text("For drop: rules and for a policy that blocks. Left unanswered, a connection opens and stays silent, so the app does not learn that it is blocked and waits. A rule can say it for itself: drop[type=pretend]:ads.example.com or drop[type=reject]:ads.example.com.")
                Text("A blocked site’s name is still looked up. To refuse the lookup too, write drop[blockDNS=true]:ads.example.com.")
                Text("To connect to another server in place of a site’s own, write redirect:old.example.com;to:new.example.com. An address works on either side. The app keeps the old name. While Snake intercepts the old site (MITM tab), it asks the new server for the new name and gives the app its own certificate. Otherwise the new server is asked for the old name and needs a certificate for it.")
                Text(tr("Some apps use an address without looking up a name. A route: rule can match the address’s own name too: route[matchReverseDNS=true]:**.example.com. Many addresses have no such name or only a general one, so do not rely on it alone."))
            }
        }
    }

    /// The rules and the rule lists: what Route All Traffic hides.
    @ViewBuilder private var ruleSections: some View {
        let parsed = lines
        Section {
            RuleEditor(text: $rules, mode: .any, label: tr("Rules"), placeholder: "example.com", wrong: $wrongRule)
            Text(PolicyRules.summary(parsed))
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("Rules")
        } footer: {
            Text(tr("One rule per line; words are suggested above the keyboard as you type, and a dotted underline marks a line that needs fixing. example.com a site and its subdomains (.example.com only the subdomains, as on the router), asn:13335 a network, cidr:203.0.113.0/24 or a bare address a range, # a note (not kept when you save). ") + appsHelp)
        }
        if !listNames.isEmpty {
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
                    }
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
            RuleEditor(text: $apps, mode: .any, label: tr("Apps"), placeholder: "app:/Applications/Safari.app", wrong: $wrongApp)
        } header: {
            Text("Apps")
        } footer: {
            Text(model.computer == nil ? appsHelp : tr("app: and the path of a program on \(model.here) is an app whose traffic is routed, !app: an app left out. No apps: the traffic of every app is routed."))
        }
    }

    private var appsHelp: String {
        model.computer == nil
            ? tr("A line that is struck through is not supported on this \(deviceName). It stays in the policy: app rules work on the computers that share it.")
            : tr("app: and the path of a program on \(model.here) an app, !app: an app left out. app[tag=web;route=false]: and a path only gives that app a name: then just the lines app[tag=web]:example.com are routed for it.")
    }

    /// Hides the rules but the app lines, or shows them all again.
    private func hideRules(_ hide: Bool) {
        guard hide != hidesRules else { return }
        if hide {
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

    // MARK: Away: on no saved router's network

    @ViewBuilder private var awayTab: some View {
        Section {
            PlacePicker(title: tr("Matching Traffic Goes"),
                        place: Binding(get: { Place(action: policy.awayAction, via: policy.via) },
                                       set: { policy.awayAction = $0.kind ?? .tunnel; policy.via = $0.via }),
                        router: nil, unset: nil)
            if policy.awayAction == .via {
                Picker("When That Router Cannot Be Reached", selection: Binding(get: { policy.viaFallback ?? "tunnels" },
                                                                                 set: { policy.viaFallback = $0 == "tunnels" ? nil : $0 })) {
                    Text("Use My Tunnels Below").tag("tunnels")
                    Text("Block").tag("block")
                }
            }
        } header: {
            Text("Away from My Routers")
        } footer: {
            Text("On any network that is not one of your saved routers'. Via a router: the traffic goes through the tunnel of \(model.here) to that router, and the router's own, current policies decide where it goes; nothing of them is copied here.")
        }
        Section {
            TunnelListEditor(tunnels: $policy.tunnels, missing: $policy.missing, inherited: above.tunnels,
                             inheritedMissing: above.missing, ordered: policy.ordered)
            TriPicker(title: tr("Kill Switch"), value: $policy.killSwitch, inherited: above.killSwitch ?? false)
        } header: {
            Text("My Tunnels")
        } footer: {
            Text(!policy.ordered
                ? tr("Kill switch on: when no tunnel works, this traffic is blocked, IPv6 and name lookups included; off: it goes out directly. Also used at routers where this policy says My Tunnels. Empty: the tunnels of the folder, or of the Default page.")
                : tr("Tried from the top: the next one is used when the one above does not work. Kill switch on: when no tunnel works, this traffic is blocked, IPv6 and name lookups included; off: it goes out directly. Also used at routers where this policy says My Tunnels. Empty: the tunnels of the folder, or of the Default page."))
        }
        if !isNew, let sync = model.sync, let uid = policy.uid {
            let used = model.config.policies.first { $0.uid == uid }?.tunnels ?? []
            PolicyTunnelsSection(sync: sync, policy: uid, tunnels: model.config.tunnels.filter { used.contains($0.id) })
        }
        Section {
            TunnelChoice(policy: $policy, status: model.status)
                .disabled(!knowsSelection)
        } footer: {
            Text(TunnelChoice.note(policy, status: model.status))
        }
        Section {
            Picker("Must Come Out In", selection: Binding(get: { policy.country ?? "" },
                                                          set: { policy.country = $0.isEmpty ? nil : $0 })) {
                Text("Any Country").tag("")
                ForEach(Country.all(keeping: policy.country), id: \.code) { Text($0.name).tag($0.code) }
            }
            .pickerStyle(.navigationLink)
            .disabled(!knowsCountry)
        } footer: {
            Text(!knowsCountry ? tr("The Snake that runs the policies is older and would not keep this. Update it first.") : tr("A tunnel known to come out in another country is not used by this policy, and when none is left the kill switch decides. Snake asks ipinfo.io through each tunnel where it comes out; until the first answer the tunnel is used."))
        }
    }

    // MARK: Routers: one tab, the router chosen on top

    /// The saved routers that have their own answer in this policy.
    private var ownRouters: [RouterLink] {
        model.config.routers.filter { policy.atRouters?[$0.key] != nil }
    }

    private var othersUnset: String {
        policy.awayAction == .tunnel && model.config.mode == Mode.connected ? tr("Default (Router Decides)") : tr("Default (Same as Away)")
    }

    @ViewBuilder private var routersTab: some View {
        let chosen = model.config.routers.first { $0.key == router }
        Section {
            Picker("Router", selection: $router) {
                Text(model.config.routers.isEmpty ? tr("All My Routers") : tr("All Other Routers")).tag("")
                ForEach(model.config.routers) { r in
                    Text(policy.atRouters?[r.key] == nil ? PlaceText.title(r) : PlaceText.title(r) + tr(" (Own Setting)")).tag(r.key)
                }
            }
        } footer: {
            if model.config.routers.isEmpty {
                Text("No saved routers yet. Save one under \(model.computer == nil ? tr("Settings, ") : "")Routers while \(model.here) is on its network.")
            } else {
                Text("Choose a router to give it its own answer. Routers without one follow All Other Routers.")
            }
        }
        if let chosen {
            Section {
                PlacePicker(title: tr("Matching Traffic Goes"), place: atBinding(chosen.key), router: chosen,
                            unset: tr("Same as All Other Routers"))
            } header: {
                Text("On \(PlaceText.title(chosen))'s Network")
            } footer: {
                Text("Router Decides: the traffic goes out as it is and the router's own rules route it. One of the Router's Policies: a policy this router offers to the app.")
            }
        } else {
            Section {
                PlacePicker(title: tr("Matching Traffic Goes"),
                            place: Binding(get: { policy.otherRouters ?? Place() },
                                           set: { policy.otherRouters = $0.kind == nil ? nil : $0 }),
                            router: RouterLink(key: "", name: tr("any router")),
                            unset: othersUnset)
            } header: {
                Text(model.config.routers.isEmpty ? tr("At My Routers") : tr("At My Other Routers"))
            } footer: {
                Text("On the network of a saved router that has no answer of its own here. Router Decides: the traffic goes out as it is and that router's own rules route it. One of the Router's Policies: the policy with that name on whichever router it is.")
            }
            let own = ownRouters
            if !own.isEmpty {
                Section("Routers with Their Own Setting") {
                    ForEach(own) { r in
                        Button { router = r.key } label: {
                            LabeledContent(PlaceText.title(r), value: PlaceText.describe(policy.atRouters?[r.key] ?? Place(), in: model.config))
                        }
                        .tint(.primary)
                    }
                }
            }
        }
    }

    /// A router's own answer; "not set" takes it away again.
    private func atBinding(_ key: String) -> Binding<Place> {
        Binding(get: { policy.atRouters?[key] ?? Place() },
                set: { new in
                    var map = policy.atRouters ?? [:]
                    if new.kind == nil { map.removeValue(forKey: key) } else { map[key] = new }
                    policy.atRouters = map.isEmpty ? nil : map
                })
    }

    // MARK: MITM: what is opened of the connections it takes

    private var mitmTab: some View {
        let named = policy.allTraffic == true || !policy.lists.isEmpty || !(rules + apps).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return PolicySitesTab(host: model, policy: $policy, sites: $sites, takesNothing: !named, elsewhere: model.computer != nil, draft: { typed }) {
            RuleEditor(text: $sites, mode: .intercept, label: tr("Sites to Intercept"), placeholder: "example.com", wrong: $wrongSite)
            if sites.range(of: #"(?m)^\s*\w+\s*\[([^\]]*;)?\s*app\s*="#, options: [.regularExpression, .caseInsensitive]) != nil {
                Text(verbatim: "app=: " + tr("iOS does not tell Snake which app a connection is from."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        } apps: { _ in EmptyView() }
    }

    // MARK: Leak protection, as on the router

    @ViewBuilder private var leakTab: some View {
        if policy.from != nil { FollowedOptions(host: model, policy: $policy).disabled(locked) }
        Section {
            LeakEditor(leak: $leak, inherited: policy.from == nil ? above.leak ?? Leak() : nil, draft: $dnsDraft)
                .disabled(locked)
        } header: {
            Text("Leak Protection")
        } footer: {
            Text("These apply while this policy's traffic goes through a tunnel, like the router's leak protection.")
        }
    }

    /// The policy with the rules as they are typed. While one of them has a
    /// problem, with those that it had.
    private var typed: Policy {
        var p = policy
        if p.from == nil || rules != PolicyRules.text(of: policy) { _ = PolicyRules.apply(lines, to: &p) }
        p.setSites(sites)
        return p
    }

    /// - Parameter saving: the answer about tunnels added here: those to save
    ///   in iCloud. nil: not asked yet.
    private func save(saving: Set<String>? = nil) {
        complaint = nil
        var p = policy
        p.name = p.name.trimmingCharacters(in: .whitespaces)
        let parsed = lines
        // Unchanged, a router's rules stay as they are written there.
        guard p.from != nil && rules == PolicyRules.text(of: policy) || PolicyRules.apply(parsed, to: &p) else {
            complaint = PolicyRules.problems(parsed).first
            hideRules(false)
            tab = .rules
            return
        }
        if let wrong = complaintAboutRules(p.from != nil && rules == PolicyRules.text(of: policy)) {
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
        if policy.from == nil || leak != oldLeak { p.leak = leak.isEmpty ? nil : leak }
        p.setSites(sites)
        let was = opened?.policies.first { $0.id == p.id }
        // Of a router's policy, only a change of the router's part can
        // replace a newer one. No longer allowed, the router refuses it, and
        // what was typed can be edited again.
        if p.from != nil, policy.name == was?.name { p.name = policy.name }
        let changesRouter = was.map { !p.sameOnRouter(as: $0) } == true
        if !isNew, p.from == nil || changesRouter, let changed = model.changedElsewhere(&base, { c in
            if p.from != nil { return c.routersPart(of: p.id) }
            var part = ClientConfig()
            part.policies = c.policies.filter { $0.id == p.id }
            part.profiles = c.profiles(using: p.id).sorted().map { Profile(id: $0, name: "") }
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
        if saving == nil, let new = model.sync?.toAsk(p, since: was, in: model.config), !new.isEmpty {
            asking = new
            return
        }
        var c = model.config
        // The number may have been taken meanwhile, by another app.
        if isNew { p.id = c.nextPolicyID }
        if let f = p.folder, !c.folders.contains(where: { $0.name == f }) {
            c.folders.append(Folder(name: f))
        }
        if let i = c.policies.firstIndex(where: { $0.id == p.id }) {
            c.policies[i] = p
        } else {
            c.add(p, before: before)
        }
        c.setProfiles(inProfiles, for: p.id)
        c.groupFolders()
        // Shown at once; a refusal is undone with an alert that offers
        // to edit it again.
        model.apply(c, what: tr("Saving “\(p.name)”"), draft: .policy(p, isNew: isNew, inProfiles: inProfiles, before: before), base: base, onSaved: { [sync = model.sync] in
            if let saving, let sync { Task { await sync.saveInICloud(saving) } }
        })
        dismiss()
    }

    private func remove() {
        var c = model.config
        c.policies.removeAll { $0.id == policy.id }
        model.apply(c, what: tr("Deleting “\(policy.name)”"))
        dismiss()
    }

    /// The switches, the folder and the MITM tab are saved here, the rest on
    /// the router.
    private func saveFollowed(_ p: Policy, was: Policy, changesRouter: Bool) {
        var c = model.config
        c.saveOwn(p, opened: was, profiles: inProfiles, were: opened?.profiles(using: p.id) ?? inProfiles)
        if !c.same(as: model.config) { model.apply(c, what: tr("Saving “\(p.name)”"), draft: .policy(p, isNew: false, inProfiles: inProfiles), base: base) }
        if changesRouter { model.editFollowed(p, base: base, opened: opened) }
        dismiss()
    }
}

/// The global settings or one folder's: what the policies under them inherit.
struct SettingsEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The folder's name, or nil for the global settings.
    let folder: String?
    /// What was typed before a refused save ("Edit Again"); nil reads the configuration.
    var draft: Folder? = nil
    @State private var name = ""
    @State private var off = false
    /// The folder this one is in ("": the top level).
    @State private var parent = ""
    @State private var tunnels: [String] = []
    @State private var missing: [Missing]?
    @State private var killSwitch: Bool?
    @State private var leak = Leak()
    @State private var dnsDraft = DNSDraft()
    @State private var complaint: String?
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?

    var body: some View {
        NavigationStack {
            Form {
                if folder != nil {
                    Section {
                        TextField("Name", text: $name)
                        Toggle("Policies in This Folder Are On", isOn: Binding(get: { !off }, set: { off = !$0 }))
                        Picker("Inside", selection: $parent) {
                            Text("No Folder").tag("")
                            ForEach(possibleParents, id: \.self) { Text($0).tag($0) }
                        }
                    } footer: {
                        Text("A folder inside another takes what it does not set from that folder. Switching a folder off switches off all in it.")
                    }
                }
                Section {
                    TunnelListEditor(tunnels: $tunnels, missing: $missing, inherited: folder == nil ? [] : fromAbove.tunnels,
                                     inheritedMissing: folder == nil ? nil : fromAbove.missing)
                    TriPicker(title: tr("Kill Switch"), value: $killSwitch,
                              inherited: folder == nil ? nil : (fromAbove.killSwitch ?? false))
                } header: {
                    Text("Tunnels")
                } footer: {
                    Text("Used by policies that choose no tunnels of their own.")
                }
                Section {
                    LeakEditor(leak: $leak, inherited: folder == nil ? nil : (fromAbove.leak ?? Leak()), draft: $dnsDraft)
                } header: {
                    Text("Leak Protection")
                }
                Section {
                    Text("A policy's own setting wins over its folder's, an inner folder's over the folder it is in, and a folder's over the Default page.")
                        .foregroundStyle(.secondary)
                }
                if folder != nil {
                    Section {
                        Button("Delete Folder", role: .destructive) { deleteFolder() }
                    } footer: {
                        Text("What is in it stays, one level up.")
                    }
                }
                if let complaint {
                    Section("Could Not Save") {
                        Label(complaint.sentence, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .environment(\.levelAbove, model.config.levelAbove(folderIn: parent))
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(folder.map { tr("Folder \($0)") } ?? tr("Default"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(folder != nil && name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .onAppear(perform: load)
        .holdsNotices()
    }

    /// What this folder inherits, as picked under Inside: from that
    /// folder (and so on out), then the defaults.
    private var fromAbove: Policy {
        var p = Policy(id: -1, name: "")
        p.folder = parent.isEmpty ? nil : parent
        return model.config.effective(p)
    }

    /// Folders this one can go in: not itself, nor one inside it.
    private var possibleParents: [String] {
        model.config.folders.filter { $0.from == nil }.map(\.name).filter { f in
            guard let folder else { return true }
            return !model.config.folder(f, isIn: folder)
        }
    }

    private func load() {
        guard base == nil else { return }
        base = model.editorBase()
        let s: PolicySettings
        if let draft {
            name = draft.name
            off = draft.off ?? false
            parent = draft.parent ?? ""
            s = draft.settings
        } else if let folder, let f = model.config.folders.first(where: { $0.name == folder }) {
            name = f.name
            off = f.off ?? false
            parent = f.parent ?? ""
            s = f.settings
        } else {
            name = folder ?? ""
            s = model.config.global ?? PolicySettings()
        }
        tunnels = s.tunnels ?? []
        missing = s.missing
        killSwitch = s.killSwitch
        leak = s.leak ?? Leak()
    }

    private func save() {
        if let missing = dnsDraft.shown(leak).missing {
            complaint = missing
            return
        }
        var s = PolicySettings()
        s.tunnels = tunnels.isEmpty ? nil : tunnels
        s.missing = missing
        s.killSwitch = killSwitch
        s.leak = leak.isEmpty ? nil : leak
        if let changed = model.changedElsewhere(&base, { c in
            var part = ClientConfig()
            if folder == nil { part.global = c.global } else { part.folders = c.folders.filter { $0.name == folder } }
            return part
        }) {
            complaint = changed
            return
        }
        var c = model.config
        if let folder {
            let newName = name.trimmingCharacters(in: .whitespaces)
            if newName != folder, c.folders.contains(where: { $0.name == newName }) {
                complaint = tr("There is a folder \"\(newName)\" already.")
                return
            }
            var f = c.folders.first(where: { $0.name == folder }) ?? Folder(name: folder)
            let oldParent = f.parent ?? ""
            f.name = newName
            f.off = off ? true : nil
            f.settings = s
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
        } else {
            c.global = s.isEmpty ? nil : s
        }
        if let folder {
            var typed = Folder(name: name)
            typed.off = off ? true : nil
            typed.parent = parent.isEmpty ? nil : parent
            typed.settings = s
            model.apply(c, what: tr("Saving the folder “\(folder)”"), draft: .folder(folder, typed), base: base)
        } else {
            model.apply(c, what: tr("Saving the Default page"))
        }
        dismiss()
    }

    /// Takes the folder away; its policies stay, outside any folder.
    private func deleteFolder() {
        guard let folder else { return }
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
        let places = p.domains.count + p.asns.count + p.cidrs.count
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
