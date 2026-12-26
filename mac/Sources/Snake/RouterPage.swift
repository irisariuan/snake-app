import SnakeKit
import SwiftUI

/// The saved routers. On the network of one, exits that go through it hand
/// it their connections and tell it which of its policies each follows. The
/// router never gives its tunnel keys to the Mac.
struct RouterPage: View {
    @Environment(AppModel.self) private var model
    @State private var editing: RouterLink?
    @State private var forgetting: RouterLink?
    @State private var search = ""
    @State private var shownForTest = false

    var body: some View {
        Group {
            if let s = model.status {
                Form {
                    if s.mode == Mode.connected, s.home == nil {
                        Section {
                            Text("This helper is too old to work with a router. \(model.computer == nil ? tr("Reinstall it on the Helper page.") : tr("Update Snake there."))")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        if model.config.watchesRouters, let home = s.home { router(home) }
                        else if !model.config.watchesRouters, ExitsNote.shows(model) {
                            // Without exits, looking for a router would
                            // change where the policies go at home.
                            Section { ExitsNote(host: model) }
                        } else if !model.config.watchesRouters {
                            Section {
                                Button("Look for a Router") {
                                    var c = model.config
                                    c.mode = Mode.connected
                                    model.apply(c, what: tr("Looking for a router"), onSaved: { [model] in model.checkHome() })
                                }
                            } footer: {
                                Text("On the network of a router with Snake, save it here. Policies can then go through it, also from elsewhere.")
                            }
                        }
                        if model.config.watchesRouters { saved }
                        if !model.config.routers.isEmpty { FollowSection(host: model) }
                    }
                }
                .formStyle(.grouped)
            } else {
                HelperMissing()
            }
        }
        .navigationTitle(model.title(.router))
        .searchable(text: $search, prompt: "Name, Group or Tag")
        .sheet(item: $editing) { r in
            RouterEditor(router: r)
        }
        .onChange(of: model.reopen, initial: true) {
            // "Edit Again" after a refused save.
            if case .router(let r)? = model.reopen?.draft {
                editing = r
                model.reopen = nil
            }
        }
        .confirmationDialog(
            "Forget the router “\(forgetting.map(Self.title) ?? "")”?",
            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
            presenting: forgetting
        ) { r in
            Button("Forget", role: .destructive) {
                var c = model.config
                c.forgetRouter(key: r.key)
                model.apply(c)
            }
        } message: { r in
            let c = model.config
            let via = c.exits.filter { $0.router == r.key }.map(\.name).joined(separator: ", ")
            let own = c.useExits == true ? "" : c.policies.filter { $0.awayAction == .via && $0.via == r.key }.map(\.name).joined(separator: ", ")
            Text(tr("Nothing goes through it any more, until you save it again.")
                + (via.isEmpty ? "" : tr(" These exits go through it: \(via). Each then uses its own tunnels. The policies of one without any go out directly, or are blocked if they may not leave without a tunnel."))
                + (own.isEmpty ? "" : tr(" These policies go via it: \(own). Each changes to its own tunnels. One without any then goes out directly, or is blocked if it may not leave without a tunnel."))
                + (model.config.policies(from: r.key).isEmpty ? "" : tr(" The policies followed from it stay, as your own.")))
        }
        .onChange(of: model.config.routers, initial: true) {
            // SNAKE_TEST_EDIT=router opens the first saved router's sheet (for pictures).
            if ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "router", editing == nil, !shownForTest,
               let first = model.config.routers.first {
                shownForTest = true
                editing = first
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Look Again", systemImage: "arrow.clockwise") { model.checkHome() }
                    .disabled(model.status == nil || !model.config.watchesRouters)
            }
        }
    }

    @ViewBuilder
    private func router(_ home: HomeStatus) -> some View {
        Section {
            LabeledContent("State", value: Self.state(home))
            if let address = home.router {
                LabeledContent("Router", value: address)
            }
            if home.state == HomeStatus.home {
                LabeledContent("Saved As", value: [home.name, home.group.map { tr("group \($0)") }]
                    .compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", "))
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
                Button("Save This Router…") {
                    editing = RouterLink(key: key, group: model.config.routerGroups.first ?? oldRouterGroup)
                }
            }
        } header: {
            Text("This Network")
        } footer: {
            Text(advice(home))
        }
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
                Text("Choose one of these in an exit that goes through this router. The policies with that exit then follow it.")
            }
        }
        if !home.missing.isEmpty {
            Section("Chosen Here but Not Offered") {
                ForEach(home.missing, id: \.self) { name in
                    Label(name, systemImage: "exclamationmark.triangle")
                }
                Text("Exits that name these go by their kill switch here: blocked when it is on, sent out without a tunnel when it is off.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The saved routers, one section per group, filtered by the search.
    @ViewBuilder
    private var saved: some View {
        let shown = model.config.routers.filter { $0.matches(search) }
        if model.config.routers.isEmpty {
            Section("My Routers") {
                Text("No router saved yet. On the network of a Snake router, compare its fingerprint and choose Save This Router.")
                    .foregroundStyle(.secondary)
            }
        } else if shown.isEmpty {
            Section("My Routers") {
                Text("No saved router matches “\(search)”.")
                    .foregroundStyle(.secondary)
            }
        }
        let groups = model.config.routerGroups + (shown.contains { ($0.group ?? "").isEmpty } ? [""] : [])
        ForEach(groups, id: \.self) { group in
            let members = shown.filter { ($0.group ?? "") == group }
            if !members.isEmpty {
                Section {
                    ForEach(members) { r in
                        savedRow(r)
                    }
                } header: {
                    Text(group.isEmpty ? tr("No Group") : group)
                }
            }
        }
    }

    private func savedRow(_ r: RouterLink) -> some View {
        let here = model.status?.home?.key == r.key && model.status?.home?.state == HomeStatus.home
        return LabeledContent {
            Text(RouterLink.fingerprint(of: r.key) ?? "").monospaced().foregroundStyle(.secondary)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Label(Self.title(r), systemImage: here ? "wifi.router.fill" : "wifi.router")
                if !r.tags.isEmpty {
                    Text(r.tags.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { editing = r }
        .contextMenu {
            Button("Edit…") { editing = r }
            Button("Forget…", role: .destructive) { forgetting = r }
        }
    }

    static func title(_ r: RouterLink) -> String { r.title }

    static func state(_ home: HomeStatus) -> String {
        switch home.state {
        case HomeStatus.home: return tr("With a Saved Router")
        case HomeStatus.found: return tr("A Snake Router Is Here, Not Saved")
        case HomeStatus.away: return tr("No Saved Router Here")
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

    private func advice(_ home: HomeStatus) -> String {
        switch home.state {
        case HomeStatus.home:
            if home.marking == nil {
                return tr("The router answers, but neither way of handing over connections works on this network.")
            }
            return tr("This router is saved. Exits that go through it use it directly here.")
        case HomeStatus.found:
            return tr("Compare the fingerprint with the one in the router's policy editor (under \"Offer to the Snake App on devices\"), then save this router. Nothing else is needed to pair.")
        default:
            let why = home.error.map { " (\(said($0)))" } ?? ""
            return tr("None of your saved routers is on this network\(why). Exits that go through one reach it through the tunnel to it.")
        }
    }
}

/// Name, group and tags of a saved router.
struct RouterEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var router: RouterLink
    @State private var tags: String
    @State private var saving = false
    @State private var complaint: String?
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?

    init(router: RouterLink) {
        _router = State(initialValue: router)
        _tags = State(initialValue: Tags.join(router.tags))
    }

    var body: some View {
        let isNew = model.config.savedRouter(key: router.key) == nil
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: Binding(get: { router.name ?? "" }, set: { router.name = $0 }),
                              prompt: Text("Flat, Office, Parents"))
                    LabeledContent("Key Fingerprint") {
                        Text(RouterLink.fingerprint(of: router.key) ?? "").monospaced()
                    }
                }
                Section {
                    TextField("Group", text: Binding(get: { router.group ?? "" }, set: { router.group = $0 }),
                              prompt: Text("Home"))
                    if !model.config.routerGroups.isEmpty {
                        Picker("Existing Groups", selection: Binding(get: { router.group ?? "" }, set: { router.group = $0 })) {
                            ForEach(model.config.routerGroups, id: \.self) { Text($0).tag($0) }
                            if !model.config.routerGroups.contains(router.group ?? "") {
                                Text(router.group?.isEmpty == false ? router.group! : tr("None")).tag(router.group ?? "")
                            }
                        }
                    }
                } header: {
                    Text("Group")
                } footer: {
                    Text("A router is in one group, for sorting the list. Groups do not change where traffic goes.")
                }
                Section {
                    Picker("Tunnel to This Router", selection: Binding(get: { router.tunnel ?? "" },
                                                                      set: { router.tunnel = $0.isEmpty ? nil : $0 })) {
                        Text("None").tag("")
                        ForEach(model.config.tunnels) { t in Text(t.label).tag(t.id) }
                    }
                } header: {
                    Text("Away from This Router")
                } footer: {
                    Text("A tunnel of \(model.here) that ends at this router, such as its Snakey server. Away from the router's network, exits that go through the router reach it this way.")
                }
                Section {
                    let mine = model.config.exits.filter { $0.router == router.key }
                    if mine.isEmpty {
                        Text("No exit goes through it yet. Choose this router in a policy, or add an exit for it.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(mine) { ExitRow($0, host: model) }
                } header: {
                    Text("Exits Through This Router")
                } footer: {
                    Text(offeredNote)
                }
                Section {
                    TextField("Tags", text: $tags, prompt: Text("living room, Wi-Fi 7"))
                } header: {
                    Text("Tags")
                } footer: {
                    Text("Labels, separated by commas, for finding routers with the search field. They do not change where traffic goes.")
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? tr("Save Router") : RouterPage.title(router))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? tr("Save Router") : tr("Save")) { save() }
                        .disabled(saving)
                }
            }
        }
        .frame(minWidth: 460, minHeight: 480)
        .onAppear { if base == nil { base = model.editorBase() } }
    }

    /// The router is the one this Mac is on now: its offered policies are known live.
    private var isHere: Bool {
        model.status?.home?.key == router.key
    }

    private var liveOffered: [String] {
        isHere ? (model.status?.home?.policies ?? []).map(\.name) : []
    }

    private var offeredNote: String {
        if isHere {
            return tr("This router offers \(liveOffered.isEmpty ? tr("no policies") : liveOffered.joined(separator: ", ")) to devices.")
        }
        guard let last = model.status?.offered(by: router) ?? router.offered else {
            return tr("This router's policies show here once \(model.here) has been on its network with Snake on, or has reached it through the tunnel to it.")
        }
        return tr("When last seen, this router offered \(last.isEmpty ? tr("no policies") : last.joined(separator: ", ")) to devices.")
    }

    private func save() {
        var r = router
        r.tags = Tags.split(tags)
        if isHere { r.offered = liveOffered }
        if let changed = model.changedElsewhere(&base, { c in
            var part = ClientConfig()
            part.routers = c.routers.filter { $0.key == r.key }
            return part
        }) {
            complaint = changed
            return
        }
        var c = model.config
        c.saveRouter(r)
        // Looks at the network again once the helper has the router.
        model.apply(c, what: tr("Saving the router"), draft: .router(r), base: base, onSaved: { [model] in model.checkHome() })
        dismiss()
    }
}
