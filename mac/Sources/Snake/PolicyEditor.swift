import AppKit
import SnakeKit
import SwiftUI
import UniformTypeIdentifiers

/// Words for a place's action, for lists and summaries.
enum PlaceText {
    /// For use inside a sentence: names keep their capitals.
    static func lowerFirst(_ s: String) -> String {
        guard let f = s.first else { return s }
        return f.lowercased() + s.dropFirst()
    }

    static func describe(_ pl: Place, in c: ClientConfig) -> String {
        switch pl.kind {
        case .tunnel: return tr("My tunnels")
        case .via:
            let name = c.savedRouter(key: pl.via ?? "").map(RouterPage.title) ?? tr("a router")
            return tr("Via \(name)")
        case .direct: return tr("Directly")
        case .block: return tr("Blocked")
        case .routerPolicy: return tr("Router's \"\(pl.routerPolicy ?? "")\"")
        case .routerDecides, nil: return tr("Router decides")
        }
    }
}

/// Unset, on or off: a setting a policy or folder may leave to the level above.
enum Tri: Hashable {
    case inherit, on, off

    init(_ b: Bool?) { self = b.map { $0 ? .on : .off } ?? .inherit }

    var value: Bool? {
        switch self {
        case .inherit: return nil
        case .on: return true
        case .off: return false
        }
    }
}

/// A picker for a setting that can be inherited, saying what it inherits.
struct TriPicker: View {
    @Environment(\.levelAbove) private var above
    let title: String
    var detail: String? = nil
    @Binding var value: Bool?
    /// What an unset value comes to (nil: there is nothing above).
    let inherited: Bool?

    var body: some View {
        Picker(selection: Binding(get: { Tri(value) }, set: { value = $0.value })) {
            if let inherited {
                Text(asAbove(above, inherited ? tr("On") : tr("Off"))).tag(Tri.inherit)
            } else {
                Text("Default (Off)").tag(Tri.inherit)
            }
            Text("On").tag(Tri.on)
            Text("Off").tag(Tri.off)
        } label: {
            Text(title)
            if let detail { Text(detail) }
        }
    }
}

/// An ordered list of tunnels: tried from the top.
struct TunnelListEditor: View {
    @Environment(\.levelAbove) private var above
    @Environment(AppModel.self) private var model
    @Binding var tunnels: [String]
    /// What it names and the device lacks.
    @Binding var missing: [Missing]?
    /// Shown while the list is empty and something above gives tunnels.
    var inherited: [String] = []
    var inheritedMissing: [Missing]? = nil
    /// False: they are used by speed, so the top one is not the first choice.
    var ordered = true

    var body: some View {
        if model.config.tunnels.isEmpty {
            Text("Import a tunnel on the Tunnels page first.")
                .foregroundStyle(.secondary)
        }
        if tunnels.isEmpty && !names.isEmpty && !(missing ?? []).contains(where: { $0.kind == Missing.tunnel }) {
            LabeledContent(above, value: names.joined(separator: tr(", then ")))
                .foregroundStyle(.secondary)
        }
        MissingRows($missing, here: model.here, chosen: !tunnels.isEmpty)
        ForEach(Array(tunnels.enumerated()), id: \.element) { index, id in
            HStack {
                Text(verbatim: "\(index + 1).")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 22, alignment: .trailing)
                Text(model.tunnelName(id))
                if index == 0, ordered {
                    Text("First Choice")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Move Up", systemImage: "chevron.up") { move(index, by: -1) }
                    .disabled(index == 0)
                Button("Move Down", systemImage: "chevron.down") { move(index, by: 1) }
                    .disabled(index == tunnels.count - 1)
                Button("Remove", systemImage: "minus.circle", role: .destructive) {
                    tunnels.remove(at: index)
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        let unused = model.config.tunnels.filter { !tunnels.contains($0.id) }
        if !unused.isEmpty {
            Menu("Add Tunnel") {
                ForEach(unused) { t in
                    Button(t.label) { tunnels.append(t.id) }
                }
            }
            .fixedSize()
        }
    }

    /// The inherited tunnels.
    private var names: [String] {
        inherited.map(model.tunnelName) + (inheritedMissing ?? []).filter { $0.kind == Missing.tunnel }.map { tr("\($0.name ?? "") (not on \(model.here))") }
    }

    private func move(_ index: Int, by step: Int) {
        let to = index + step
        guard tunnels.indices.contains(to) else { return }
        tunnels.swapAt(index, to)
    }
}

/// Leak protection switches, each of which may be inherited.
struct LeakEditor: View {
    @Environment(\.levelAbove) private var level
    @Binding var leak: Leak
    /// What the level above gives (nil: nothing is above).
    let inherited: Leak?
    /// What is typed about the DNS server. Kept by the page, which does not
    /// save while it is half a setting.
    @Binding var draft: DNSDraft
    @Environment(AppModel.self) private var model

    private var dns: DNSChoice { draft.shown(leak) }

    private func part<T>(_ field: WritableKeyPath<DNSChoice, T>) -> Binding<T> {
        Binding(get: { dns[keyPath: field] }, set: {
            var c = dns
            c[keyPath: field] = $0
            draft.type(c, into: &leak)
        })
    }

    /// How a server of one's own is asked.
    @ViewBuilder private var encryption: some View {
        let known = model.status?.knows("dns_protocol") ?? true
        Picker(selection: part(\.over)) {
            Text("Unencrypted").tag(DNSChoice.Over.plain)
            Text("Over TLS").tag(DNSChoice.Over.tls)
            Text("Over HTTPS").tag(DNSChoice.Over.https)
        } label: {
            Text("Ask It")
            Text(known ? tr("Through the tunnel either way. Encrypted, the tunnel's server cannot read or change the lookups.")
                 : tr("The Snake that runs the policies is older and would not keep this. Update it first."))
        }
        .disabled(!known)
        if dns.over != .plain {
            TextField("Certificate Name", text: part(\.name), prompt: Text(verbatim: dns.usualName ?? "dns.example.org"))
            if dns.over == .https {
                TextField("Path", text: part(\.path), prompt: Text(verbatim: "/dns-query"))
            }
            if let missing = dns.missing {
                Label(missing, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.caption)
            }
        }
    }

    var body: some View {
        TextField("DNS Server", text: part(\.server),
                  prompt: Text(inherited.flatMap { $0.dnsServer == nil ? nil : asAbove(level, DNSChoice($0).text) } ?? tr("The tunnel's own")))
        if dns.hasServer { encryption }
        TriPicker(title: tr("Block DNS over TLS"), detail: tr("Port 853, also DNS over QUIC."), value: dot,
                  inherited: above?.dot)
            .disabled(!takes(model.config.dotMode))
        TriPicker(title: tr("Block Known DNS over HTTPS"), detail: tr("Google, Cloudflare, Quad9 and other public resolvers, as on the router."),
                  value: doh, inherited: above?.doh)
            .disabled(!takes(model.config.dohMode))
        if let above {
            TriPicker(title: tr("Ask Firefox and iCloud Private Relay to Use Plain DNS"), detail: knowsOwn ? tr("For the names this policy takes, or its apps look up, with or without a tunnel.")
                          : tr("The Snake that runs the policies is older and would not keep this. Update it first."),
                      value: $leak.dohCanary, inherited: above.canary)
                .disabled(!knowsOwn)
        }
        TriPicker(title: tr("Block QUIC"), detail: tr("UDP 443. Browsers fall back to ordinary HTTPS."), value: $leak.blockQUIC,
                  inherited: inherited.map { $0.blockQUIC ?? false })
        let knowsCalls = model.status?.knows("webrtc") ?? true
        TriPicker(title: tr("Calls Follow the Policy"),
                  detail: knowsCalls ? tr("WebRTC. Calls and video chats begun on the policy's sites go its way too, not around it.")
                      : tr("The Snake that runs the policies is older and would not keep this. Update it first."),
                  value: $leak.webRTC, inherited: inherited.map { $0.webRTC ?? false })
            .disabled(!knowsCalls)
        Picker("IPv6", selection: Binding(get: { leak.ipv6 ?? "" }, set: { leak.ipv6 = $0.isEmpty ? nil : $0 })) {
            Text(inherited.map { asAbove(level, $0.ipv6 == "block" ? tr("Block") : tr("Through the Tunnel")) } ?? tr("Default (Through the Tunnel)")).tag("")
            Text("Through the Tunnel").tag("tunnel")
            Text("Block").tag("block")
        }
    }

    private var knowsOwn: Bool { model.status?.knows("own_dns") ?? true }

    /// Whether a value picked here counts: an older Snake lets a
    /// device-wide "for all apps" win over it.
    private func takes(_ mode: EncryptedDNS.Mode) -> Bool { inherited == nil || knowsOwn || mode == .policy }

    /// What the encrypted DNS rows inherit (nil: nothing is above).
    private var above: (dot: Bool, doh: Bool, canary: Bool)? { inherited.map(model.config.inheritedDNS) }

    /// A value that a device-wide "for all apps" wins over shows as
    /// inherited, which is what it does. One picked here wins.
    private var dot: Binding<Bool?> {
        guard inherited != nil else { return $leak.blockDoT }
        return Binding(get: { model.config.chosen(leak).blockDoT }, set: { leak.choose(dot: $0) })
    }

    private var doh: Binding<Bool?> {
        guard inherited != nil else { return $leak.blockDoH }
        return Binding(get: { model.config.chosen(leak).blockDoH }, set: { leak.choose(doh: $0) })
    }
}

/// Picks what a policy does at one place.
struct PlacePicker: View {
    @Environment(AppModel.self) private var model
    let title: String
    @Binding var place: Place
    /// The router whose network this is (nil: away).
    let router: RouterLink?
    /// The label of "not set" (nil: it must be set).
    let unset: String?

    var body: some View {
        Picker(title, selection: Binding(get: { tag(place) }, set: { place = make($0) })) {
            if let unset { Text(unset).tag("") }
            Text("My Tunnels").tag("tunnel")
            ForEach(model.config.routers) { r in
                if r.key != router?.key {
                    Text("Via \(RouterPage.title(r))").tag("via:" + r.key)
                }
            }
            if place.kind == .via, model.config.savedRouter(key: place.via ?? "") == nil {
                Text("Via a Router Not Saved Here").tag(tag(place))
            }
            Text("Directly").tag("direct")
            Text("Blocked").tag("block")
            if router != nil {
                Text("Router Decides").tag("router_decides")
                Text("One of the Router's Policies").tag("router_policy")
            }
        }
        if place.kind == .routerPolicy, let router {
            Picker("Router's Policy", selection: Binding(get: { place.routerPolicy ?? "" },
                                                         set: { place.choose(routerPolicy: $0.isEmpty ? nil : $0) })) {
                Text("Choose…").tag("")
                ForEach(offered(router, keeping: place.routerPolicy), id: \.self) { Text($0).tag($0) }
            }
            if let why = nothingOffered(router) {
                Label(why, systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            tunnelPicker(model.status?.home?.offered(place, at: router.key))
        }
        if place.kind == .via, let router = model.config.savedRouter(key: place.via ?? ""), router.tunnel == nil {
            Label("This router has no tunnel of \(model.here) yet: set one in its sheet on the Routers page.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .font(.caption)
        }
    }

    /// The tunnel of the router's policy, when the router lets devices pick.
    /// here: that policy now, nil away from the router.
    @ViewBuilder private func tunnelPicker(_ here: RouterPolicy?) -> some View {
        let choices = here?.choices ?? []
        if !choices.isEmpty || place.routerTunnel != nil {
            let picked = here?.choice(place.routerTunnel)
            Picker("Tunnel", selection: Binding(get: { place.routerTunnel ?? "" },
                                                set: { place.routerTunnel = $0.isEmpty ? nil : $0 })) {
                Text(verbatim: here?.activeLabel.map { tr("Automatic (now \($0))") } ?? tr("Automatic")).tag("")
                ForEach(choices) { Text(verbatim: $0.label).tag($0.tunnel) }
                if let t = place.routerTunnel, picked == nil { Text(verbatim: Tunnel.routerLabel(id: t)).tag(t) }
            }
            if place.routerTunnel != nil, here != nil, picked?.usable != true {
                Label(picked == nil ? tr("The router does not offer this tunnel any more. Its policy chooses the tunnel.")
                    : tr("This tunnel cannot be used now. The router's policy chooses another one until it works again."),
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.caption)
            }
        }
    }

    private func tag(_ p: Place) -> String {
        switch p.kind {
        case .via: return "via:" + (p.via ?? "")
        case nil: return ""
        case let k?: return k.rawValue
        }
    }

    private func make(_ tag: String) -> Place {
        if tag.isEmpty { return Place() }
        if tag.hasPrefix("via:") { return Place(action: .via, via: String(tag.dropFirst(4))) }
        let kind = PlaceAction(rawValue: tag) ?? .tunnel
        guard kind == .routerPolicy else { return Place(action: kind) }
        return Place(action: kind, routerPolicy: place.routerPolicy, routerTunnel: place.routerTunnel)
    }

    /// What a saved router offers; nil: not known yet.
    private func known(_ r: RouterLink) -> [String]? {
        guard let status = model.status else { return r.offered }
        return status.offered(by: r)
    }

    /// Why there is no policy to choose (nil: there is one).
    private func nothingOffered(_ r: RouterLink) -> String? {
        guard offered(r, keeping: nil).isEmpty, !model.config.routers.isEmpty else { return nil }
        let seen = r.key.isEmpty ? model.config.routers.allSatisfy { known($0) != nil } : known(r) != nil
        return seen
            ? tr("The router offers no policy yet. On the router's Snake page, edit a policy and turn on \"Offer to the Snake App on devices\".")
            : tr("This router's policies show here once \(model.here) has been on its network with Snake on, or has reached it through the tunnel to it.")
    }

    /// The router's policies: live when this Mac is on its network, else as last seen.
    private func offered(_ r: RouterLink, keeping chosen: String?) -> [String] {
        // An empty key: any saved router.
        var names = r.key.isEmpty
            ? model.status?.offered(byAnyOf: model.config.routers) ?? []
            : known(r) ?? []
        if let chosen, !chosen.isEmpty, !names.contains(chosen) { names.append(chosen) }
        return names
    }
}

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
    @State private var leak: Leak
    @State private var dnsDraft = DNSDraft()
    @State private var tab: Tab = .rules
    /// The router the Routers tab shows: a saved router's key, or "" for
    /// every other router.
    @State private var routerShown: String
    /// Shows the site rules with Route All Traffic on: a save was refused,
    /// and the reason may be in them.
    @State private var showsRules: Bool
    @State private var choosingApp = false
    @State private var choosingProcess = false
    @State private var choosingFolder = false
    @State private var leaving = false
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
    /// A new policy goes before this one (RuleUse).
    private let before: Int?

    /// refused: it opens with a change that is not saved.
    init(policy: Policy, isNew: Bool, before: Int? = nil, tab: Tab = .rules, refused: Bool = false) {
        self.before = before
        _showsRules = State(initialValue: refused)
        self.isNew = isNew
        first = policy
        self.refused = refused
        _sites = State(initialValue: policy.sitesText)
        _policy = State(initialValue: policy)
        _apps = State(initialValue: PolicyRules.appsText(of: policy))
        _rules = State(initialValue: PolicyRules.sitesText(of: policy))
        var leak = policy.leak ?? Leak()
        // Followed: every option is set, also "the tunnel's own" server.
        if policy.from != nil, leak.dnsServer == "announced" { leak.dnsServer = nil }
        oldLeak = leak
        _leak = State(initialValue: leak)
        _tab = State(initialValue: tab)
        _routerShown = State(initialValue: policy.atRouters?.keys.sorted().first ?? "")
    }

    /// An older helper would drop the country, and the policy would come out
    /// anywhere.
    private var knowsCountry: Bool { model.status?.knows("country") ?? true }
    private var knowsSelection: Bool { model.status?.knows("selection") ?? true }
    private var knowsDropMode: Bool { model.status?.knows("drop_mode") ?? true }

    private var lines: [PolicyRules.Line] { PolicyRules.parse(rules, mode: .sites) }
    /// An older helper leaves private networks out of Route All Traffic, and
    /// goes by the saved rules all the same.
    private var knowsPrivate: Bool { model.status?.knows("all_private") ?? true }
    /// Route All Traffic takes every site, so the site rules are hidden. They
    /// stay in the policy and are not used meanwhile.
    private var hidesRules: Bool { policy.allTraffic == true && policy.allTrafficRules != true && !showsRules }
    private var appLines: [PolicyRules.Line] { PolicyRules.parse(apps, mode: .apps) }

    /// A router's policy (SnakeKit Follow.swift): where it goes is chosen
    /// there, and its rules and options are changed there too.
    private var tabs: [Tab] { policy.from == nil ? Tab.allCases : [.rules, .leak, .mitm] }
    /// Something of a router's policy was changed and not saved.
    private var edited: Bool {
        guard let was = opened?.policies.first(where: { $0.id == policy.id }) else { return false }
        return policy != was || rules != PolicyRules.sitesText(of: was) || leak != oldLeak || dnsDraft.shown(leak).missing != nil || sites != was.sitesText
            || inProfiles != opened?.profiles(using: policy.id)
    }
    /// Something was changed and not saved: closing asks first.
    private var changed: Bool {
        refused || policy != first || rules != PolicyRules.sitesText(of: first) || apps != PolicyRules.appsText(of: first) || sites != first.sitesText || leak != oldLeak
            || dnsDraft.shown(leak).missing != nil || (profilesRead && inProfiles != firstProfiles)
    }

    private func leave() {
        if changed { leaving = true } else { dismiss() }
    }

    /// A line that the helper would refuse stops the save here, where it can
    /// be put right. A router's unchanged rules are not this editor's matter.
    private func complaintAboutRules(_ kept: Bool) -> (text: String, tab: Tab)? {
        if !kept, let text = wrongApp?.complaint(about: apps) ?? wrongRule?.complaint(about: rules) { return (text, .rules) }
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
            VStack(spacing: 0) {
                Form {
                    // The tabs are the form's first row. In a sheet the
                    // title bar is not a toolbar: a principal toolbar item
                    // was not drawn there on the macOS 26 runner, and a
                    // picker above the form left a band of another colour.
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
                    switch tab {
                    case .rules: rulesTab
                    case .away: awayTab
                    case .routers: routersTab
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
        .environment(\.levelAbove, model.config.levelAbove(policyIn: policy.folder))
        .asksToDiscard(changed, asking: $leaving) { dismiss() }
        .asksToSave($asking, sync: model.sync) { save(saving: $0) }
        .onAppear {
            ruleCounts = model.config.ruleCounts
            guard !profilesRead else { return }
            profilesRead = true
            base = model.editorBase()
            opened = base
            let c = model.config
            if isNew {
                // A new policy joins the profile running now, so it works
                // where it is made (or the default profile).
                if let id = model.status?.profile?.id ?? c.defaultProfile { inProfiles = [id] }
            } else {
                inProfiles = c.profiles(using: policy.id)
            }
            firstProfiles = inProfiles
        }
        .fileImporter(isPresented: $choosingApp, allowedContentTypes: [.applicationBundle, .unixExecutable]) { result in
            if case .success(let url) = result {
                apps = PolicyRules.adding(apps: [url.path(percentEncoded: false).trimmingSuffix("/")], to: apps)
            }
        }
        .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications"))
        .sheet(isPresented: $choosingProcess) {
            ProcessPicker { rule in
                apps = PolicyRules.adding(apps: [rule], to: apps)
            }
        }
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
                showsRules = false
            })) {
                Text("Route All Traffic")
                Text("Every destination of the policy's apps (of every app when none are listed), private networks behind the tunnel included. Only the network that \(model.here) is on now stays direct. A private address the tunnel does not lead to cannot be reached. First in the list, this works like an ordinary VPN; last, it catches what no other policy took.")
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
        if policy.from == nil { appSections }
        if !hidesRules { siteSections }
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

    /// The sites and the rule lists: what Route All Traffic hides.
    @ViewBuilder private var siteSections: some View {
        let parsed = lines
        Section {
            RuleEditor(text: $rules, mode: .sites, apps: apps, label: tr("Rules"), placeholder: "example.com", locked: locked, wrong: $wrongRule)
            Text(PolicyRules.summary(parsed))
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("Sites and Addresses")
        } footer: {
            Text(tr("One rule per line; words, sites and paths are suggested as you type (F5 shows them again), and a dotted underline marks a line that needs fixing. example.com a site and its subdomains (.example.com only the subdomains, as on the router), asn:13335 a network, cidr:203.0.113.0/24 or a bare address a range, # a note (not kept when you save). With apps above, only these sites in those apps; with no rules here, everything those apps do. app[tag=safari]:example.com is a site for the apps with that tag only, app:(name:curl):example.com for one app that needs no line above."))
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
                // They look on this Mac.
                if model.computer == nil {
                    Button("Add App…") { choosingApp = true }
                    Button("Add Running Process…") { choosingProcess = true }
                    Button("Add Folder…") { choosingFolder = true }
                        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
                            if case .success(let url) = result {
                                let folder = url.path(percentEncoded: false).trimmingSuffix("/")
                                apps = PolicyRules.adding(apps: ["folder:" + folder], to: apps)
                            }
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
            .disabled(!knowsCountry)
        } footer: {
            Text(!knowsCountry ? tr("The Snake that runs the policies is older and would not keep this. Update it first.") : tr("A tunnel known to come out in another country is not used by this policy, and when none is left the kill switch decides. Snake asks ipinfo.io through each tunnel where it comes out; until the first answer the tunnel is used."))
        }
    }

    // MARK: Routers: what the policy does on a saved router's network,
    // one router at a time (chosen at the top), or for every other one

    @ViewBuilder private var routersTab: some View {
        Section {
            Picker("Router", selection: $routerShown) {
                Text("Other Routers").tag("")
                if !model.config.routers.isEmpty { Divider() }
                ForEach(model.config.routers) { r in
                    Text(policy.atRouters?[r.key] != nil ? tr("\(RouterPage.title(r)) (set up)") : RouterPage.title(r)).tag(r.key)
                }
            }
        } footer: {
            if model.config.routers.isEmpty {
                Text("No saved routers. Save one on the Routers page while \(model.here) is on its network.")
            }
        }
        if let r = model.config.routers.first(where: { $0.key == routerShown }) {
            if policy.atRouters?[r.key] != nil {
                Section {
                    PlacePicker(title: tr("Matching Traffic Goes"), place: atBinding(r.key), router: r, unset: nil)
                    Button("Use the Other Routers Setting Here", role: .destructive) {
                        var map = policy.atRouters ?? [:]
                        map.removeValue(forKey: r.key)
                        policy.atRouters = map.isEmpty ? nil : map
                    }
                } header: {
                    Text("On \(RouterPage.title(r))'s Network")
                }
            } else {
                Section {
                    Text("This router follows the Other Routers setting.")
                        .foregroundStyle(.secondary)
                    Button("Set Up for This Router") {
                        var map = policy.atRouters ?? [:]
                        map[r.key] = model.config.place(of: policy, at: r.key)
                        policy.atRouters = map
                    }
                } header: {
                    Text("On \(RouterPage.title(r))'s Network")
                }
            }
        } else {
            Section {
                PlacePicker(title: tr("Matching Traffic Goes"),
                            place: Binding(get: { policy.otherRouters ?? Place() },
                                           set: { policy.otherRouters = $0.kind == nil ? nil : $0 }),
                            router: RouterLink(key: "", name: tr("any router")),
                            unset: policy.awayAction == .tunnel && model.config.mode == Mode.connected ? tr("Default (Router Decides)") : tr("Default (Same as Away)"))
            } header: {
                Text("On Other Saved Routers' Networks")
            } footer: {
                Text("Every saved router not set up on its own above. Router Decides: the traffic goes out as it is and that router's own rules route it. One of the Router's Policies: the policy with that name on whichever router it is.")
            }
        }
    }

    private func atBinding(_ key: String) -> Binding<Place> {
        Binding(get: { policy.atRouters?[key] ?? Place(action: .routerDecides) },
                set: { var map = policy.atRouters ?? [:]; map[key] = $0; policy.atRouters = map })
    }

    // MARK: MITM: what is opened of the connections it takes

    private var mitmTab: some View {
        let named = policy.allTraffic == true || !policy.lists.isEmpty || !(rules + apps).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return PolicySitesTab(host: model, policy: $policy, sites: $sites, takesNothing: !named, elsewhere: model.computer != nil, draft: { typed }) {
            RuleEditor(text: $sites, mode: .intercept, label: tr("Sites to Intercept"), placeholder: "example.com", wrong: $wrongSite)
        } apps: { apps in
            Section {
                RuleEditor(text: apps, mode: .apps, label: tr("Apps"), placeholder: "app:/Applications/Safari.app")
            } header: {
                Text("Apps")
            } footer: {
                Text("One app per line, as in a policy. Empty: every app.")
            }
        }
    }

    // MARK: Leak protection, as on the router

    @ViewBuilder private var leakTab: some View {
        if policy.from != nil { FollowedOptions(host: model, policy: $policy).disabled(locked) }
        Section {
            LeakEditor(leak: $leak, inherited: policy.from == nil ? above.leak ?? Leak() : nil, draft: $dnsDraft)
                .disabled(locked)
        } footer: {
            Text("These cover this policy's apps (every app when the policy names none) while its traffic goes through a tunnel, like the router's leak protection covers a policy's devices.")
        }
    }

    /// The policy with the rules as they are typed. While one of them has a
    /// problem, with those that it had.
    private var typed: Policy {
        var p = policy
        if p.from == nil || rules != PolicyRules.sitesText(of: policy) { _ = PolicyRules.apply(appLines + lines, to: &p) }
        p.setSites(sites)
        return p
    }

    /// - Parameter saving: the answer about tunnels added here: those to save
    ///   in iCloud. nil: not asked yet.
    private func save(saving: Set<String>? = nil) {
        complaint = nil
        var p = policy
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
        // Shown at once; a refusal is undone with an alert (AppModel.apply).
        model.apply(c, what: tr("Saving “\(p.name)”"), draft: .policy(p, isNew: isNew, before: before), base: base, onSaved: { [sync = model.sync] in
            if let saving, let sync { Task { await sync.saveInICloud(saving) } }
        })
        dismiss()
    }

    /// The switches, the folder and the MITM tab are saved here, the rest on
    /// the router.
    private func saveFollowed(_ p: Policy, was: Policy, changesRouter: Bool) {
        var c = model.config
        c.saveOwn(p, opened: was, profiles: inProfiles, were: opened?.profiles(using: p.id) ?? inProfiles)
        if !c.same(as: model.config) { model.apply(c, what: tr("Saving “\(p.name)”"), draft: .policy(p, isNew: false), base: base) }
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
                    Text("A policy's own setting wins over its folder's, and a folder's over the Default page.")
                        .foregroundStyle(.secondary)
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .environment(\.levelAbove, model.config.levelAbove(folderIn: fromAbove.folder))
            .formStyle(.grouped)
            .navigationTitle(folder.map { tr("Folder \($0)") } ?? tr("Default"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if folder != nil {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("Delete Folder", role: .destructive) { deleteFolder() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(folder != nil && name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .frame(minWidth: 520, minHeight: 560)
        .onAppear(perform: load)
    }

    /// What this folder inherits: from the folder it is in (and so on
    /// out), then the global settings.
    private var fromAbove: Policy {
        var p = Policy(id: -1, name: "")
        p.folder = model.config.folders.first { $0.name == folder }?.parent
        return model.config.effective(p)
    }

    private func load() {
        if base == nil { base = model.editorBase() }
        let s: PolicySettings
        if let draft {
            name = draft.name
            off = draft.off ?? false
            s = draft.settings
        } else if let folder, let f = model.config.folders.first(where: { $0.name == folder }) {
            name = f.name
            off = f.off ?? false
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
        } else {
            c.global = s.isEmpty ? nil : s
        }
        var typed = Folder(name: name)
        typed.off = off ? true : nil
        typed.settings = s
        model.apply(c, what: folder.map { tr("Saving the folder “\($0)”") } ?? tr("Saving the Default page"),
                    draft: .settings(folder: folder, typed), base: base)
        dismiss()
    }

    /// Takes the folder away; what was in it moves up a level.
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
