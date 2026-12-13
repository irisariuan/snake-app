import SnakeMobile
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(VPNController.self) private var vpn
    @State private var resolvers = ""
    @State private var removing = false
    @State private var showGlobal = false

    var body: some View {
        @Bindable var vpn = vpn
        Form {
            Section {
                Picker("This \(deviceName) Works", selection: mode) {
                    Text("Alone (Isolated)").tag(Mode.isolated)
                    Text("With My Router (Connected)").tag(Mode.connected)
                }
                .disabled(model.status == nil)
                if model.config.mode == Mode.connected {
                    NavigationLink {
                        RouterView()
                    } label: {
                        LabeledContent("Routers", value: model.status?.home.map(RouterView.state) ?? "Unknown")
                    }
                }
            } header: {
                Text("Mode")
            } footer: {
                Text("Alone: this \(deviceName) uses its own tunnels everywhere. With my router: at home the router carries the traffic and this \(deviceName) tells it which policy each connection follows; away from home it uses its own tunnels.")
            }

            Section {
                Toggle("Keep Snake On", isOn: $vpn.keepOn)
                    .onChange(of: vpn.keepOn) { Task { await vpn.settingsChanged() } }
            } header: {
                Text("Staying On")
            } footer: {
                Text("While Snake is on, iOS starts it again by itself after a restart, a change of network or a failure. Switching Snake off on the Overview tab still switches it off.")
            }

            Section {
                NavigationLink("Global Settings") { GlobalSettingsView() }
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
        .task {
            // SNAKE_OPEN=global opens the global settings (for pictures).
            guard ProcessInfo.processInfo.environment["SNAKE_OPEN"] == "global" else { return }
            try? await Task.sleep(for: .seconds(1.5))
            showGlobal = true
        }
        .onAppear { resolvers = vpn.fallbackResolvers.joined(separator: ", ") }
        .confirmationDialog("Remove the VPN configuration?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { Task { await vpn.remove() } }
        }
    }

    private var coreText: String {
        if model.demo { return "Sample Data" }
        return TunnelCore.available ? (model.status?.version ?? TunnelCore.version) : "Not Built In"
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
            model.alert = "Resolvers are addresses such as 1.1.1.1, separated by commas."
            return
        }
        vpn.fallbackResolvers = list.isEmpty ? FallbackResolvers.standard : list
        resolvers = vpn.fallbackResolvers.joined(separator: ", ")
        Task { await vpn.settingsChanged() }
    }
}

/// The settings above every policy: the tunnels, kill switch and leak
/// protection policies inherit, and encrypted DNS for the whole device.
struct GlobalSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var editing = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Tunnels", value: tunnelsText)
                LabeledContent("Kill Switch", value: model.config.global?.killSwitch == true ? "On" : "Off")
                LabeledContent("Leak Protection", value: (model.config.global?.leak ?? Leak()).isEmpty ? "Standard" : "Changed")
                Button("Change…") { editing = true }
            } header: {
                Text("For Policies")
            } footer: {
                Text("A policy's own setting wins over its folder's, and a folder's over these.")
            }

            Section {
                Picker("DNS over TLS", selection: encrypted(\.dotMode)) { modes }
                Picker("Known DNS over HTTPS", selection: encrypted(\.dohMode)) { modes }
                Toggle(isOn: Binding(get: { model.config.canaryOn }, set: { on in
                    var c = model.config
                    c.canaryOn = on
                    model.apply(c)
                })) {
                    Text("Tell Apps to Use Plain DNS")
                    Text("Answers the names that make Firefox turn its DNS over HTTPS off and Apple devices turn iCloud Private Relay off.")
                }
            } header: {
                Text("Encrypted DNS")
            } footer: {
                Text("As on the router. Blocked, apps fall back to plain DNS, which Snake answers itself and can match to your policies.")
            }
            .disabled(model.status == nil)

        }
        .navigationTitle("Global Settings")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editing) { SettingsEditor(folder: nil) }
    }

    private var tunnelsText: String {
        let t = model.config.global?.tunnels ?? []
        return t.isEmpty ? "None" : t.map(model.tunnelName).joined(separator: ", then ")
    }

    @ViewBuilder private var modes: some View {
        Text("As Each Policy Says").tag(EncryptedDNS.Mode.policy)
        Text("Blocked for All Apps").tag(EncryptedDNS.Mode.always)
        Text("Allowed for All Apps").tag(EncryptedDNS.Mode.never)
    }

    private func encrypted(_ path: WritableKeyPath<ClientConfig, EncryptedDNS.Mode>) -> Binding<EncryptedDNS.Mode> {
        Binding(get: { model.config[keyPath: path] }, set: { new in
            var c = model.config
            c[keyPath: path] = new
            model.apply(c)
        })
    }
}

/// One saved router: its name, group and this device's tunnel to it.
struct RouterDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let key: String
    @State private var name = ""
    @State private var group = ""
    @State private var tunnel = ""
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
                    ForEach(model.config.tunnels) { t in Text(t.name).tag(t.id) }
                }
            } footer: {
                Text("One of this \(deviceName)'s tunnels that ends at this router (its VPN server). Policies that say Via this router send their traffic through it when you are away, and the router's own policies route it from there.")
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
        .onAppear {
            guard !loaded else { return }
            loaded = true
            var c = model.config
            c.moveOldRouter()
            guard let r = c.savedRouter(key: key) else { return }
            name = r.name ?? ""
            group = r.group ?? ""
            tunnel = r.tunnel ?? ""
        }
    }

    private func save() {
        var c = model.config
        c.moveOldRouter()
        guard var r = c.savedRouter(key: key) else { return }
        r.name = name
        r.group = group
        r.tunnel = tunnel.isEmpty ? nil : tunnel
        c.saveRouter(r)
        model.apply(c)
        dismiss()
    }
}

/// Connected mode: on the home network the router carries the traffic
/// and this device only tells it which of its policies a connection
/// follows. The router never gives its tunnel keys to the device.
struct RouterView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            if let home = model.status?.home {
                if !model.routing {
                    Section {
                        Label("Snake is off. Switch it on to look for the router on this network.", systemImage: "info.circle")
                            .foregroundStyle(.secondary)
                    }
                }
                router(home)
            } else {
                Section { CoreMissing() }
            }
        }
        .navigationTitle("Routers")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Look Again", systemImage: "arrow.clockwise") { model.checkHome() }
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
    private func router(_ home: HomeStatus) -> some View {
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
                    model.apply(c)
                }
            }
        } header: {
            Text("Router on This Network")
        } footer: {
            Text(Self.advice(home, saved: !saved.isEmpty))
        }
        if !saved.isEmpty {
            Section {
                ForEach(saved) { r in
                    NavigationLink {
                        RouterDetail(key: r.key)
                    } label: {
                        LabeledContent {
                            Text(r.group ?? "")
                        } label: {
                            VStack(alignment: .leading) {
                                Text(PlaceText.title(r))
                                Text(RouterLink.fingerprint(of: r.key) ?? "").font(.caption).monospaced()
                                    .foregroundStyle(.secondary)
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
                Text("A network with one of these routers is treated as home. Open a router to name it and to choose this \(deviceName)'s tunnel to it; swipe to forget it.")
            }
        }
        if home.state != HomeStatus.away, home.state != HomeStatus.off {
            Section {
                if home.policies.isEmpty {
                    Text("The router offers no policy yet. On the router's Snake page, edit a policy and turn on \"Offer to the snake app on devices\".")
                        .foregroundStyle(.secondary)
                }
                ForEach(home.policies) { p in
                    LabeledContent {
                        Text(p.tunnels.isEmpty ? "No tunnel" : p.tunnels.joined(separator: ", then "))
                    } label: {
                        Label(p.name, systemImage: p.restricted == true ? "lock" : "arrow.triangle.branch")
                    }
                }
            } header: {
                Text("Offered by the Router")
            } footer: {
                Text("Choose one of these in a policy on the Policies tab. The traffic of that policy then follows it at home.")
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
        case HomeStatus.home: return "At Home"
        case HomeStatus.found: return "A Snake Router Is Here"
        case HomeStatus.away: return "Away from Home"
        default: return "Off"
        }
    }

    static func marking(_ marking: String?) -> String {
        switch marking {
        case "tag": return "By a Tag on the Packets"
        case "register": return "By Telling the Router"
        default: return "Not Possible Here"
        }
    }

    static func advice(_ home: HomeStatus, saved: Bool) -> String {
        switch home.state {
        case HomeStatus.home:
            if home.marking == nil {
                return "The router answers, but neither way of handing over connections works on this network."
            }
            return "This network is home. The device's own tunnels rest; the router carries the traffic."
        case HomeStatus.found:
            return saved
                ? "This router is not one of the saved ones, so this device works alone here. Compare the fingerprint with the one in the router's policy editor (under \"Offer to the snake app on devices\") before you save it."
                : "Compare the fingerprint with the one in the router's policy editor (under \"Offer to the snake app on devices\"), then save this router. Nothing else is needed to pair."
        default:
            let why = home.error.map { " (\($0))" } ?? ""
            return "No home router on this network\(why). This device uses its own tunnels."
        }
    }
}
