import SnakeKit
import SwiftUI

/// Profiles: named sets of the shared policies. One runs at a time: the
/// one linked to the router of this network, else the default, unless
/// one is picked by hand. A policy can be in several profiles.
struct ProfilesPage: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Profile?
    /// A new profile's refused draft ("Edit Again").
    @State private var typedNew: Profile?
    @State private var adding = false
    @State private var asked: KeepHereQuestion?
    @State private var shownForTest = false

    var body: some View {
        Group {
            if let s = model.status {
                let c = model.config
                Form {
                    Section {
                        LabeledContent("Running Now") {
                            if let p = s.profile {
                                VStack(alignment: .trailing) {
                                    Text(p.name)
                                    Text(p.reason).font(.caption).foregroundStyle(.secondary)
                                }
                            } else {
                                Text(c.profiles.isEmpty ? tr("Every Policy") : tr("Every Policy (no profile applies)"))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        // A pop-up button: a flat list of mutually exclusive
                        // choices (HIG, Pop-up buttons).
                        Picker("Choose Profile", selection: config(\.profilePick)) {
                            Text("Automatically").tag(Int?.none)
                            if !c.profiles.isEmpty { Divider() }
                            ForEach(c.profiles) { p in
                                Text(p.name).tag(Int?.some(p.id))
                            }
                        }
                        .disabled(c.profiles.isEmpty)
                        Picker("Default Profile", selection: config(\.defaultProfile)) {
                            Text("None (Every Policy)").tag(Int?.none)
                            if !c.profiles.isEmpty { Divider() }
                            ForEach(c.profiles) { p in
                                Text(p.name).tag(Int?.some(p.id))
                            }
                        }
                        .disabled(c.profiles.isEmpty)
                    } footer: {
                        Text("Automatically: on the network of a router linked to a profile, that profile runs; everywhere else the default profile runs. A profile picked by hand runs everywhere until you choose Automatically again.")
                    }
                    if !c.profiles.isEmpty, !c.policies.isEmpty {
                        Section {
                            ProfileTable(host: model, running: s.profile?.id)
                        } header: {
                            Text("What Each Policy Does")
                        } footer: {
                            Text("Off, or the exit it goes through. A change applies at once.")
                        }
                    }
                    Section {
                        if c.profiles.isEmpty {
                            Text("No profiles yet: every policy that is on runs. Add a profile to switch policies off or send them elsewhere at some places, for example at home.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(c.profiles) { p in
                            ProfileRow(profile: p, running: s.profile?.id == p.id, isDefault: c.defaultProfile == p.id)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { editing = p }
                                .contextMenu {
                                    Button("Edit…") { editing = p }
                                    KeepHereButton(host: model, item: p.synced, name: p.name, asked: $asked)
                                }
                        }
                    } header: {
                        Text("Profiles")
                    } footer: {
                        if !c.profiles.isEmpty {
                            Text("Double-click a profile to rename it, to choose its routers, or to delete it.")
                        }
                    }
                }
                .formStyle(.grouped)
            } else {
                HelperMissing()
            }
        }
        .navigationTitle(model.title(.profiles))
        .toolbar {
            ToolbarItem {
                Button("New Profile", systemImage: "plus") { adding = true }
                    .help("New Profile")
            }
        }
        .asksToKeepHere($asked, host: model)
        .sheet(item: $editing) { p in ProfileEditor(profile: p, isNew: false) }
        .sheet(isPresented: $adding) {
            ProfileEditor(profile: typedNew ?? Profile(id: 0, name: ""), isNew: true)
        }
        .onChange(of: model.reopen, initial: true) {
            // "Edit Again" after a refused save.
            guard case .profile(let p, let isNew)? = model.reopen?.draft else { return }
            if isNew {
                typedNew = p
                adding = true
            } else {
                editing = p
            }
            model.reopen = nil
        }
        .onChange(of: adding) { if !adding { typedNew = nil } }
        .onChange(of: model.config.profiles.count, initial: true) {
            // SNAKE_TEST_EDIT=profile opens the first profile (for pictures),
            // once the configuration has been read.
            if ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "profile", !shownForTest,
               let p = model.config.profiles.first {
                shownForTest = true
                editing = p
            }
        }
    }

    private func config<V>(_ key: WritableKeyPath<ClientConfig, V>) -> Binding<V> {
        Binding(get: { model.config[keyPath: key] },
                set: { var c = model.config; c[keyPath: key] = $0; model.apply(c) })
    }
}

private struct ProfileRow: View {
    @Environment(AppModel.self) private var model
    let profile: Profile
    let running: Bool
    let isDefault: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(profile.name)
                    if isDefault {
                        Text("Default").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if running {
                Label("Running", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .labelStyle(.titleAndIcon)
            }
        }
    }

    private var detail: String {
        let n = profile.policies.count
        let policies = n == 1 ? tr("1 policy") : tr("\(n) policies")
        let routers = profile.routers.compactMap { key in
            model.config.routers.first { $0.key == key }.map(RouterPage.title)
        }
        let from = profile.from.map { tr("From “\(model.config.routerName($0))”") + " · " } ?? ""
        let tag = model.keepsHere(profile.synced).map { " · " + $0 } ?? ""
        return from + (routers.isEmpty ? policies : policies + tr(", runs on ") + routers.joined(separator: ", ")) + tag
    }
}

/// One profile: its name, the routers that switch to it, its policies.
struct ProfileEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var profile: Profile
    @State private var isDefault = false
    @State private var loaded = false
    @State private var complaint: String?
    @State private var deleting = false
    @State private var keep = KeepHere()
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?
    /// As it was when it opened before the exits were made; nil: they were
    /// already.
    @State private var unmade: Profile?
    private let isNew: Bool

    init(profile: Profile, isNew: Bool) {
        _profile = State(initialValue: profile)
        self.isNew = isNew
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $profile.name)
                    Toggle("Default Profile", isOn: $isDefault)
                } footer: {
                    Text("The default profile runs away from the routers linked to a profile.")
                }
                if profile.from == nil { KeepHereSection(host: model, item: isNew ? nil : profile.synced, name: profile.name, mark: $profile.onlyHere, keep: $keep) }
                Section {
                    if model.config.routers.isEmpty {
                        Text(model.computer == nil ? tr("No saved routers. Save one on the Devices page to switch profiles by network.") : tr("No saved routers. Save one on the Routers page to switch profiles by network."))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.config.routers) { r in
                        Toggle(isOn: routerBinding(r.key)) {
                            Text(RouterPage.title(r))
                            if let other = otherProfile(linkedTo: r.key) {
                                Text("Now linked to \(other.name)")
                            }
                        }
                    }
                } header: {
                    Text("Runs on These Routers' Networks")
                } footer: {
                    Text("A router is linked to one profile. Linking it here unlinks it from another profile.")
                }
                Section {
                    if model.config.policies.isEmpty {
                        Text("No policies yet.").foregroundStyle(.secondary)
                    }
                    ProfilePolicies(host: model, profile: $profile)
                } header: {
                    Text("Policies")
                } footer: {
                    Text("The policies keep the order of the Policies page: the first that matches a connection decides.")
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? tr("New Profile") : profile.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if !isNew {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("Delete Profile…", role: .destructive) { deleting = true }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(profile.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .confirmationDialog("Delete the profile “\(profile.name)”?", isPresented: $deleting) {
                Button("Delete", role: .destructive) { delete() }
            } message: {
                if let from = profile.from {
                    Text("The router “\(model.config.routerName(from))” is then not followed any more, and its policies go with the profile.")
                } else {
                    Text("Its policies stay on the Policies page.")
                }
            }
        }
        .frame(minWidth: 460, minHeight: 520)
        .asksToKeepHere($keep, mark: $profile.onlyHere, host: model) { save() }
        .onChange(of: model.config.hasExits) { takeMade() }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            unmade = model.config.hasExits ? nil : profile
            base = model.editorBase()
            isDefault = profile.id != 0 && model.config.defaultProfile == profile.id
        }
    }

    private func otherProfile(linkedTo key: String) -> Profile? {
        model.config.profile(linkedTo: key).flatMap { $0.id == profile.id ? nil : $0 }
    }

    private func routerBinding(_ key: String) -> Binding<Bool> {
        Binding(get: { profile.routers.contains(key) },
                set: { on in
                    profile.routers.removeAll { $0 == key }
                    if on { profile.routers.append(key) }
                })
    }

    /// The settings go by exits since it opened: it goes on with those.
    private func takeMade() {
        guard let was = unmade, model.config.hasExits else { return }
        unmade = nil
        if !isNew { profile = model.config.withMade(profile, since: was) }
    }

    private func save() {
        guard keep.isAnswered(model, isNew ? nil : profile.synced, name: profile.name, mark: profile.onlyHere) else { return }
        if keep.takes {
            model.settle(.take, of: profile.synced)
            return dismiss()
        }
        takeMade()
        if !isNew, let changed = model.changedElsewhere(&base, { c in
            var part = ClientConfig()
            part.profiles = c.profiles.filter { $0.id == profile.id }
            // A deleted policy may still be on its list.
            for i in part.profiles.indices { part.profiles[i].policies.removeAll { id in !c.policies.contains { $0.id == id } } }
            part.defaultProfile = c.defaultProfile == profile.id ? profile.id : nil
            return part
        }) {
            complaint = changed
            return
        }
        var c = model.config
        var p = profile
        p.name = p.name.trimmingCharacters(in: .whitespaces)
        if keep.choice == .both { p.makeTwin() }
        if isNew {
            p.id = c.addProfile(name: p.name).id
        }
        let routers = p.routers
        if let i = c.profiles.firstIndex(where: { $0.id == p.id }) {
            c.profiles[i] = p
        } else {
            c.profiles.append(p)
        }
        for key in routers { c.link(router: key, to: p.id) }
        if isDefault {
            c.defaultProfile = p.id
        } else if c.defaultProfile == p.id {
            c.defaultProfile = nil
        }
        model.apply(c, what: tr("Saving the profile “\(p.name)”"), draft: .profile(profile, isNew: isNew), base: base)
        model.settle(keep.choice, of: isNew ? nil : profile.synced)
        dismiss()
    }

    private func delete() {
        if let from = profile.from {
            model.deleteFollowed(from.router)
            dismiss()
            return
        }
        var c = model.config
        c.removeProfile(id: profile.id)
        model.apply(c, what: tr("Deleting the profile “\(profile.name)”"))
        dismiss()
    }
}
