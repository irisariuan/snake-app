import SnakeMobile
import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(VPNController.self) private var vpn
    @State private var resolvers = ""
    @State private var removing = false
    @State private var showGlobal = false
    @State private var showComputers = false
    @State private var showDiagnostics = false
    @State private var interception = InterceptionState()
    @State private var shownForTest = false

    var body: some View {
        ScrollViewReader { form($0) }
    }

    private func form(_ scroll: ScrollViewProxy) -> some View {
        @Bindable var vpn = vpn
        return Form {
            Section {
                Picker("This \(deviceName) Works", selection: mode) {
                    Text("Alone").tag(Mode.isolated)
                    Text("With My Router").tag(Mode.connected)
                }
                .roomForLargeText()
                .disabled(model.status == nil)
                // Alone too, a policy may go through a saved router and a
                // profile may be linked to one.
                if model.config.watchesRouters || !model.config.routers.isEmpty {
                    NavigationLink {
                        RouterView()
                    } label: {
                        LabeledContent("Routers", value: model.config.watchesRouters ? model.status?.home.map(RouterView.state) ?? tr("Unknown") : "")
                    }
                }
            } header: {
                Text("Snake Client")
            } footer: {
                Text("Alone: this \(deviceName) uses its own tunnels everywhere. With my router: at home the router carries the traffic and this \(deviceName) tells it which policy each connection follows; away from home it uses its own tunnels.")
            }

            if let sync = model.sync { PolicySyncSections(sync: sync, config: model.config) { model.apply($0) } }

            InterceptionSettings(state: interception)

            Section {
                NavigationLink("Computers") { ComputersView() }
            } footer: {
                Text("Manage Snake on a Mac, a Windows PC or a Linux computer on the same network, as you manage a router.")
            }

            Section {
                NavigationLink("Diagnostics") { DiagnosticsView() }
            } footer: {
                Text("Look up a name in DNS, and read what Snake did lately.")
            }

            Section {
                Toggle("Keep Snake On", isOn: $vpn.keepOn)
                    .onChange(of: vpn.keepOn) { Task { await vpn.settingsChanged() } }
            } header: {
                Text("Staying On")
            } footer: {
                Text("While Snake is on, iOS starts it again by itself after a restart, a change of network or a failure. Switching Snake off on the Overview tab still switches it off.")
            }

            ProblemAlertsSection(alerts: model.alerts)

            Section {
                NavigationLink("Default") { GlobalSettingsView() }
                    .disabled(model.status == nil)
            } footer: {
                Text("What every policy follows unless it or its folder says otherwise, and encrypted DNS for the whole \(deviceName).")
            }

            Section {
                TextField("Resolvers", text: $resolvers, prompt: Text(FallbackResolvers.standard.joined(separator: ", ")))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { saveResolvers() }
            } header: {
                Text("Spare Resolvers")
            } footer: {
                Text("Name lookups that leave directly go to the resolvers of the network this \(deviceName) is on. These are only used when iOS does not say which ones those are, for example right after a change of network.")
            }

            Section {
                LabeledContent("App", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                LabeledContent("Routing Core", value: coreText)
                if !SnakeShared.hasGroupContainer {
                    Label("This build has no app group, so the tunnel cannot read the configuration. It needs signing with the paid developer account.", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("About")
            }

            Section {
                Button(model.restarting ? tr("Restarting\u{2026}") : tr("Restart Snake")) { model.restart() }
                    .disabled(model.restarting)
            } footer: {
                Text("iOS does not let an app close and reopen itself. This stops Snake's routing and starts it again, then reads everything afresh. For that moment apps connect directly.")
            }

            if vpn.installed {
                Section {
                    Button("Remove the VPN Configuration", role: .destructive) { removing = true }
                } footer: {
                    Text("Takes Snake out of Settings > VPN. Policies and tunnels stay in the app.")
                }
            }
        }
        .navigationTitle("Settings")
        .navigationDestination(isPresented: $showGlobal) { GlobalSettingsView() }
        .navigationDestination(isPresented: $showComputers) { ComputersView() }
        .navigationDestination(isPresented: $showDiagnostics) { DiagnosticsView() }
        .followsInterception(interception, model.helper, here: !model.demo, when: model.status?.knows("mitm") == true)
        .task {
            // SNAKE_OPEN=global opens the global settings, diagnostics and
            // computers… those pages, interception shows its section (for pictures).
            guard !shownForTest, let open = ProcessInfo.processInfo.environment["SNAKE_OPEN"],
                  open == "global" || open == "diagnostics" || open.hasPrefix("interception") || open.hasPrefix("computers") else { return }
            shownForTest = true
            try? await Task.sleep(for: .seconds(1.5))
            switch open {
            case "global": showGlobal = true
            case "diagnostics": showDiagnostics = true
            case _ where open.hasPrefix("interception"): scroll.scrollTo(InterceptionSettings.id, anchor: .top)
            default: showComputers = true
            }
        }
        .onAppear { resolvers = vpn.fallbackResolvers.joined(separator: ", ") }
        .confirmationDialog("Remove the VPN configuration?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task {
                    if let why = await vpn.remove() {
                        model.say(tr("Could Not Remove the VPN Configuration"),
                                  (vpn.installed ? tr("It is back in Settings > VPN. ") : "") + why)
                    }
                }
            }
        }
    }

    private var coreText: String {
        if model.demo { return tr("Sample Data") }
        return TunnelCore.available ? (model.status?.version ?? TunnelCore.version) : tr("Not Built In")
    }

    private var mode: Binding<String> {
        Binding(
            get: { model.config.mode == Mode.connected ? Mode.connected : Mode.isolated },
            set: { new in
                var c = model.config
                c.mode = new
                model.apply(c)
            })
    }

    private func saveResolvers() {
        guard let list = FallbackResolvers.parse(resolvers) else {
            model.alert = tr("Resolvers are addresses such as 1.1.1.1, separated by commas.")
            return
        }
        vpn.fallbackResolvers = list.isEmpty ? FallbackResolvers.standard : list
        resolvers = vpn.fallbackResolvers.joined(separator: ", ")
        Task { await vpn.settingsChanged() }
    }
}

/// The settings above every policy, edited in place like the Settings
/// app: a change is saved a moment after the last edit (so typing a DNS
/// server does not send every letter), or at once when the page is
/// left. Tunnels, kill switch and leak
/// protection are what folders and policies inherit; encrypted DNS
/// covers the whole device.
struct GlobalSettingsView: View {
    @Environment(AppModel.self) private var model
    /// The page's copy while a change waits to be saved; nil otherwise.
    /// Only the page's own settings are read from it (withDefaults).
    @State private var draft: ClientConfig?
    /// The newest copy handed to a save that has not answered yet.
    @State private var sending: ClientConfig?
    /// What is typed about the DNS server: saved once it is a whole setting.
    @State private var dnsDraft = DNSDraft()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Form {
            Section {
                TunnelListEditor(tunnels: setting(\.tunnels, empty: []), missing: global(\.missing), inherited: [])
                TriPicker(title: tr("Kill Switch"), value: global(\.killSwitch), inherited: nil)
            } header: {
                Text("Tunnels")
            } footer: {
                Text("For policies that choose no tunnels of their own. With the kill switch on, their traffic is blocked while none of these tunnels works.")
            }
            Section {
                LeakEditor(leak: setting(\.leak, empty: Leak()), inherited: nil, draft: $dnsDraft)
            } header: {
                Text("Leak Protection")
            } footer: {
                Text("For policies and folders that set none of their own. A policy's own setting wins over its folder's, and a folder's over these.")
            }
            Section {
                Picker("Other Lookups Go", selection: Binding(
                    get: { current.otherDNS ?? "" },
                    set: { var c = current; c.otherDNS = $0.isEmpty ? nil : $0; draft = c })) {
                    Text("Directly").tag("")
                    ForEach(current.tunnels, id: \.id) { t in
                        Text("Through \(t.label)").tag(t.id)
                    }
                }
            } header: {
                Text("DNS Lookups")
            } footer: {
                Text("A lookup of a name a policy covers goes through that policy's tunnel. \(model.computer == nil ? tr("iOS does not say which app asked for a name, so lookups are matched by name only. ") : "")Lookups no policy takes go where you choose here, except where a saved router carries the traffic. If that tunnel cannot answer, they go directly.")
            }
            Section {
                dnsPicker(tr("DNS over TLS"), \.dotMode)
                dnsPicker(tr("Known DNS over HTTPS"), \.dohMode)
                Toggle(isOn: config(\.canaryOn)) {
                    Text("Ask Firefox and iCloud Private Relay to Use Plain DNS")
                    CanaryNote(current)
                }
                DNSListsButton(host: model) { AnyView($0.holdsNotices()) }
                let known = model.status?.knows("sniff_sni") ?? true
                Toggle(isOn: config(\.readsServerNames)) {
                    Text("Recognise Sites by Server Name")
                    Text(known ? tr("For apps that use their own encrypted DNS: Snake reads the site's name where a secure connection begins (port 443). Sites that hide their name (ECH) are not recognised.")
                         : tr("The Snake that runs the policies is older and would not keep this. Update it first."))
                }
                .disabled(!known)
            } header: {
                Text("Encrypted DNS")
            } footer: {
                Text("Blocked, apps fall back to plain DNS, which Snake answers itself through the tunnel a name's policy picks. Set by Each Policy uses the leak protection of the policy that matches. A choice made in a policy or folder wins over these.")
            }
        }
        .disabled(!model.ready)
        .overlay { if model.computer != nil, !model.ready { CoreMissing().frame(maxWidth: .infinity, maxHeight: .infinity).background(.background) } }
        .navigationTitle(model.title(tr("Default")))
        .reads(.settings, of: model)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: draft) {
            // Saves 0.8 s after the last change; a refusal shows in the
            // app's alert and the page goes back to the saved settings.
            guard let d = draft else { return }
            try? await Task.sleep(for: .milliseconds(800))
            // Cancelled by a newer change, which saves in its turn, or
            // because the page went away, which saves in onDisappear.
            // Or handed over already, when the app left the foreground.
            guard !Task.isCancelled, d != sending else { return }
            await send(d)
        }
        .onChange(of: phase) {
            // Leaving the foreground within the 0.8 s: saved now. "When
            // an app enters the background phase, expect the app to
            // terminate soon after" (Apple, ScenePhase), and the edit
            // was lost with it. Not waiting for the background phase
            // leaves the save the most time.
            guard phase != .active, let d = draft, d != sending else { return }
            // The save may wait behind a slower one: ask for the time.
            let time = BackgroundTime(for: "Save Default settings")
            Task {
                await send(d)
                time.end()
            }
        }
        .onDisappear {
            // Left before the 0.8 s were over: saved now, where the
            // change was dropped without a word before.
            guard let d = draft else { return }
            draft = nil
            // Handed to a save already: that save's task tells a refusal.
            guard d != sending else { return }
            let model = self.model
            Task {
                let complaint = await Self.save(d, model)
                if let text = DefaultPage.after(sent: d, complaint: complaint, draft: nil, sending: nil).alert {
                    Self.tell(text, model)
                }
            }
        }
    }

    /// Hands the page's copy to a save and takes the answer.
    @MainActor
    private func send(_ d: ClientConfig) async {
        sending = d
        let complaint = await Self.save(d, model)
        // A refusal takes a newer edit with it (DefaultPage.after).
        let end = DefaultPage.after(sent: d, complaint: complaint, draft: draft, sending: sending)
        if sending == d { sending = nil }
        if draft != end.draft { draft = end.draft }
        if let text = end.alert { Self.tell(text, model) }
    }

    /// Saves the page's settings on top of the configuration as it is
    /// now, so a change made elsewhere meanwhile is kept. Returns the
    /// core's complaint, nil when saved (or nothing to save).
    @MainActor
    private static func save(_ page: ClientConfig, _ model: AppModel) async -> String? {
        let new = model.config.withDefaults(of: page)
        guard new != model.config else { return nil }
        return await model.save(new)
    }

    @MainActor
    private static func tell(_ complaint: String, _ model: AppModel) {
        model.say(tr("Could Not Save"), complaint.hasPrefix(SaveLine.unsure)
            ? tr("Your change to the Default page may not have been saved. ") + complaint.dropFirst(SaveLine.unsure.count)
            : tr("Your change to the Default page was undone. ") + complaint.sentence)
    }

    private var current: ClientConfig { draft.map { model.config.withDefaults(of: $0) } ?? model.config }

    private func config<V>(_ path: WritableKeyPath<ClientConfig, V>) -> Binding<V> {
        Binding(get: { current[keyPath: path] },
                set: { var c = current; c[keyPath: path] = $0; draft = c })
    }

    private func global<V>(_ path: WritableKeyPath<PolicySettings, V>) -> Binding<V> {
        Binding(get: { (current.global ?? PolicySettings())[keyPath: path] },
                set: {
                    var c = current
                    var g = c.global ?? PolicySettings()
                    g[keyPath: path] = $0
                    c.global = g.isEmpty ? nil : g
                    draft = c
                })
    }

    /// An optional setting shown as a plain value: empty means unset.
    private func setting<V: Equatable>(_ path: WritableKeyPath<PolicySettings, V?>, empty: V) -> Binding<V> {
        let inner = global(path)
        return Binding(get: { inner.wrappedValue ?? empty },
                       set: { inner.wrappedValue = $0 == empty ? nil : $0 })
    }

    private func dnsPicker(_ title: String, _ path: WritableKeyPath<ClientConfig, EncryptedDNS.Mode>) -> some View {
        Picker(title, selection: config(path)) {
            Text("Set by Each Policy").tag(EncryptedDNS.Mode.policy)
            Text("Block for All Apps").tag(EncryptedDNS.Mode.always)
            Text("Allow for All Apps").tag(EncryptedDNS.Mode.never)
        }
    }
}

/// One saved router: its name, group and this device's tunnel to it.
struct RouterDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let key: String
    /// What was typed before a refused save ("Edit Again").
    var draft: RouterLink? = nil
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?
    @State private var complaint: String?
    @State private var name = ""
    @State private var group = ""
    @State private var tunnel = ""
    @State private var tags = ""
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                TextField("Group", text: $group, prompt: Text(oldRouterGroup))
                LabeledContent("Key Fingerprint") {
                    Text(RouterLink.fingerprint(of: key) ?? "").monospaced()
                }
            }
            Section {
                Picker("Tunnel to This Router", selection: $tunnel) {
                    Text("None").tag("")
                    ForEach(model.config.tunnels) { t in Text(t.label).tag(t.id) }
                }
            } footer: {
                Text("One of the tunnels of \(model.here) that ends at this router (its VPN server). Policies that say Via this router send their traffic through it when \(model.here) is away, and the router's own policies route it from there.")
            }
            Section {
                TextField("Tags", text: $tags, prompt: Text("living room, Wi-Fi 7"))
            } header: {
                Text("Tags")
            } footer: {
                Text("Labels, separated by commas, to find routers with the search field. They do not change where traffic goes.")
            }
            if let names = model.status?.offered(by: RouterLink(key: key)) {
                Section("Offered by the Router") {
                    if names.isEmpty {
                        Text("The router offers no policy yet. On the router's Snake page, edit a policy and turn on \"Offer to the Snake App on devices\".")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(names, id: \.self) { Label($0, systemImage: "arrow.triangle.branch") }
                }
            }
            if let complaint {
                Section("Could Not Save") {
                    Label(complaint.sentence, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            }
            Section {
                Button("Save") { save() }
                Button("Forget This Router", role: .destructive) {
                    var c = model.config
                    c.moveOldRouter()
                    c.forgetRouter(key: key)
                    model.apply(c)
                    dismiss()
                }
            }
        }
        .navigationTitle("Router")
        .navigationBarTitleDisplayMode(.inline)
        .reads(.settings, of: model)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            base = model.editorBase()
            var c = model.config
            c.moveOldRouter()
            guard let r = draft ?? c.savedRouter(key: key) else { return }
            name = r.name ?? ""
            group = r.group ?? ""
            tunnel = r.tunnel ?? ""
            tags = Tags.join(r.tags)
        }
    }

    private func save() {
        if let changed = model.changedElsewhere(&base, { c in
            var part = ClientConfig(), c = c
            c.moveOldRouter()
            part.routers = c.routers.filter { $0.key == key }
            return part
        }) {
            complaint = changed
            return
        }
        var c = model.config
        c.moveOldRouter()
        var r = c.savedRouter(key: key) ?? draft ?? RouterLink(key: key)
        r.name = name
        r.group = group
        r.tunnel = tunnel.isEmpty ? nil : tunnel
        r.tags = Tags.split(tags)
        c.saveRouter(r)
        model.apply(c, what: tr("Saving the router"), draft: .router(r), base: base)
        dismiss()
    }
}

/// Connected mode: on the home network the router carries the traffic
/// and this device only tells it which of its policies a connection
/// follows. The router never gives its tunnel keys to the device.
struct RouterView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    /// While something is typed, only the saved routers it finds show.
    private var searching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        Form {
            if model.computer != nil, model.ready, !searching {
                Section {
                    Picker("\(model.computer?.name ?? "") Works", selection: Binding(
                        get: { model.config.mode == Mode.connected ? Mode.connected : Mode.isolated },
                        set: { new in
                            var c = model.config
                            c.mode = new
                            model.apply(c, what: tr("Changing how Snake works"))
                        })) {
                        Text("Alone").tag(Mode.isolated)
                        Text("With My Router").tag(Mode.connected)
                    }
                    .roomForLargeText()
                } footer: {
                    Text("Alone: \(model.here) uses its own tunnels everywhere. With my router: at home the router carries the traffic and \(model.here) tells it which policy each connection follows; elsewhere it uses its own tunnels.")
                }
            }
            if model.ready, !model.config.watchesRouters {
                myRouters
                follow
            } else if model.ready, let home = model.status?.home {
                if !model.routing, !searching {
                    Section {
                        Label("Snake is off. Switch it on to look for the router on this network.", systemImage: "info.circle")
                            .foregroundStyle(.secondary)
                    }
                }
                if !searching { network(home) }
                myRouters
                if !searching { offered(home) }
                follow
            } else {
                Section { CoreMissing() }
            }
        }
        .navigationTitle(model.title(tr("Routers")))
        .searchable(text: $search, prompt: "Name, group or tag")
        .reads(.settings, of: model)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Look Again", systemImage: "arrow.clockwise") { model.checkHome() }
                    .disabled(!model.ready || !model.config.watchesRouters)
            }
        }
    }

    /// The saved routers, the one of an older configuration included.
    private var saved: [RouterLink] {
        var c = model.config
        c.moveOldRouter()
        return c.routers
    }

    @ViewBuilder
    private func network(_ home: HomeStatus) -> some View {
        Section {
            LabeledContent("State", value: Self.state(home))
            if let address = home.router {
                LabeledContent("Router", value: address)
            }
            if let fingerprint = home.fingerprint {
                LabeledContent("Key Fingerprint") { Text(fingerprint).monospaced() }
            }
            if let version = home.version {
                LabeledContent("Snake Version", value: version)
            }
            if home.state == HomeStatus.home {
                LabeledContent("Connections Are Handed Over", value: Self.marking(home.marking))
            }
            if home.state == HomeStatus.found, let key = home.key {
                Button("Save This Router as One of Mine") {
                    var c = model.config
                    c.moveOldRouter()
                    c.saveRouter(RouterLink(key: key, group: c.routerGroups.first ?? oldRouterGroup))
                    // Looks at the network again once the core has the router.
                    model.apply(c, what: tr("Saving the router"), onSaved: { [model] in model.checkHome() })
                }
            }
        } header: {
            Text("Router on This Network")
        } footer: {
            Text(Self.advice(home, saved: !saved.isEmpty, alone: model.config.mode != Mode.connected, here: model.here))
        }
    }

    @ViewBuilder
    private var myRouters: some View {
        let saved = self.saved, shown = saved.filter { $0.matches(search) }
        if searching, shown.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if !saved.isEmpty {
            Section {
                ForEach(shown) { r in
                    NavigationLink {
                        RouterDetail(key: r.key).environment(model)
                    } label: {
                        LabeledContent {
                            Text(r.group ?? "")
                        } label: {
                            VStack(alignment: .leading) {
                                Text(PlaceText.title(r))
                                Text(RouterLink.fingerprint(of: r.key) ?? "").font(.caption).monospaced()
                                    .foregroundStyle(.secondary)
                                if !r.tags.isEmpty {
                                    Text(r.tags.joined(separator: " · ")).font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .swipeActions {
                        Button("Forget", role: .destructive) {
                            var c = model.config
                            c.moveOldRouter()
                            c.forgetRouter(key: r.key)
                            model.apply(c)
                        }
                    }
                }
            } header: {
                Text("My Routers")
            } footer: {
                Text("A network with one of these routers is treated as home. Open a router to name it and to choose the tunnel of \(model.here) to it; swipe to forget it.")
            }
        }
    }

    /// Following a router (SnakeKit FollowViews.swift).
    @ViewBuilder private var follow: some View {
        if !searching, !model.config.routers.isEmpty {
            FollowSection(host: model) { AnyView($0.holdsNotices()) }
        }
    }

    @ViewBuilder
    private func offered(_ home: HomeStatus) -> some View {
        if home.state != HomeStatus.away, home.state != HomeStatus.off {
            Section {
                if home.policies.isEmpty {
                    Text("The router offers no policy yet. On the router's Snake page, edit a policy and turn on \"Offer to the Snake App on devices\".")
                        .foregroundStyle(.secondary)
                }
                ForEach(home.policies) { p in
                    LabeledContent {
                        Text(p.tunnels.isEmpty ? tr("No tunnel") : p.tunnels.joined(separator: tr(", then ")))
                    } label: {
                        Label(p.name, systemImage: p.restricted == true ? "lock" : "arrow.triangle.branch")
                    }
                }
            } header: {
                Text("Offered by the Router")
            } footer: {
                Text("Choose one of these in a policy on the \(model.page(tr("Policies"))). The traffic of that policy then follows it at home.")
            }
        }
        if !home.missing.isEmpty {
            Section("Chosen Here but Not Offered") {
                ForEach(home.missing, id: \.self) { name in
                    Label(name, systemImage: "exclamationmark.triangle")
                }
                Text("Policies that name these follow their kill switch at home: blocked when it is on, sent out without a tunnel when it is off.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    static func state(_ home: HomeStatus) -> String {
        switch home.state {
        case HomeStatus.home: return tr("At Home")
        case HomeStatus.found: return tr("A Snake Router Is Here")
        case HomeStatus.away: return tr("Away from Home")
        default: return tr("Off")
        }
    }

    static func marking(_ marking: String?) -> String {
        switch marking {
        case "tag": return tr("By a Tag on the Packets")
        case "register": return tr("By Telling the Router")
        default: return tr("Not Possible Here")
        }
    }

    static func advice(_ home: HomeStatus, saved: Bool, alone: Bool, here: String) -> String {
        switch home.state {
        case HomeStatus.home:
            if home.marking == nil {
                return tr("The router answers, but neither way of handing over connections works on this network.")
            }
            if alone {
                return tr("This router is saved, but \(here) works alone: a policy uses the router only where its Routers tab says so, or when it goes through a router.")
            }
            return tr("This router is saved: it carries the traffic here, unless a policy says otherwise in its Routers tab.")
        case HomeStatus.found:
            return saved
                ? tr("This router is not one of the saved ones, so \(here) works alone here. Compare the fingerprint with the one in the router's policy editor (under \"Offer to the Snake App on devices\") before you save it.")
                : tr("Compare the fingerprint with the one in the router's policy editor (under \"Offer to the Snake App on devices\"), then save this router. Nothing else is needed to pair.")
        default:
            if alone {
                return tr("\(here.sentence) works alone. It still looks for saved routers, because a policy can use their policies and a profile can be linked to one.")
            }
            let why = home.error.map { " (\(said($0)))" } ?? ""
            return tr("No saved router on this network\(why). \(here.sentence) uses its own tunnels.")
        }
    }
}


/// Time from iOS to finish a piece of work after the app left the
/// foreground. "Call this method when leaving a task unfinished might
/// be detrimental to your app's user experience. For example, call this
/// method before writing data to a file to prevent the system from
/// suspending your app while the operation is in progress" and "Each
/// call to this method must be balanced by a matching call to the
/// endBackgroundTask(_:) method" (Apple, beginBackgroundTask).
@MainActor
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(for name: String) {
        // The handler runs when the time is up: "The system calls the
        // handler synchronously on the main thread". Also when iOS
        // gives no time at all; the id is then `invalid` ("This method
        // returns invalid if running in the background isn't
        // possible"), and there is nothing to end.
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            self?.end()
        }
    }

    /// The work is over (or the time is): safe to call twice.
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// With the largest text sizes a picker's choices get a row each: beside
/// its name the chosen one was cut off.
private struct RoomForLargeText: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        if size.isAccessibilitySize { content.pickerStyle(.inline) } else { content }
    }
}

extension View {
    fileprivate func roomForLargeText() -> some View { modifier(RoomForLargeText()) }
}
