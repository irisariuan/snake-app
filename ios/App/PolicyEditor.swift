import SnakeMobile
import SwiftUI

/// The policy editor: one tab per question.
struct PolicyEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, Hashable, CaseIterable {
        case rules = "Rules", away = "Away", routers = "Routers", others = "Others", leak = "Leaks"
    }

    @State private var policy: Policy
    @State private var rules: String
    @State private var leak: Leak
    @State private var tab: Tab = .rules
    @State private var saving = false
    @State private var complaint: String?
    private let isNew: Bool

    init(policy: Policy, isNew: Bool) {
        self.isNew = isNew
        _policy = State(initialValue: policy)
        _rules = State(initialValue: PolicyRules.text(of: policy))
        _leak = State(initialValue: policy.leak ?? Leak())
    }

    private var lines: [PolicyRules.Line] { PolicyRules.parse(rules) }

    /// The policy as the level above leaves it: what unset fields come to.
    private var above: Policy {
        var p = policy
        p.tunnels = []
        p.killSwitch = nil
        p.leak = nil
        return model.config.effective(p)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Part", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                switch tab {
                case .rules: rulesTab
                case .away: awayTab
                case .routers: routersTab
                case .others: othersTab
                case .leak: leakTab
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
                if !isNew, tab == .rules {
                    Section {
                        Button("Delete Policy", role: .destructive) { remove() }
                    }
                }
            }
            .navigationTitle(isNew ? "New Policy" : "Policy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(saving || policy.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    // MARK: Rules: what the policy catches

    @ViewBuilder private var rulesTab: some View {
        Section {
            TextField("Name", text: $policy.name)
            Toggle("On", isOn: $policy.enabled)
            Picker("Folder", selection: Binding(get: { policy.folder ?? "" }, set: { policy.folder = $0.isEmpty ? nil : $0 })) {
                Text("None").tag("")
                ForEach(model.config.folderOrder, id: \.self) { Text($0).tag($0) }
            }
        }
        Section {
            Toggle(isOn: Binding(get: { policy.allTraffic ?? false }, set: { policy.allTraffic = $0 ? true : nil })) {
                Text("Route All Traffic")
                Text("Every destination except the local network. First in the list, this works like an ordinary VPN; last, it catches what no other policy took.")
            }
        }
        let parsed = lines
        Section {
            TextEditor(text: $rules)
                .font(.body.monospaced())
                .frame(minHeight: 140)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel("Rules")
            Text(PolicyRules.summary(parsed))
                .font(.caption)
                .foregroundStyle(.secondary)
            RulesPreview(lines: parsed)
        } header: {
            Text("Rules")
        } footer: {
            Text("One rule per line. example.com a site and its subdomains (.example.com only the subdomains, as on the router), asn:13335 a network, cidr:203.0.113.0/24 or a bare address a range, # a comment. Lines with app: or !app: come from a computer and never match here: iOS does not tell an app like this one which app or process owns a connection.")
        }
    }

    // MARK: Away: on no saved router's network

    @ViewBuilder private var awayTab: some View {
        Section {
            PlacePicker(title: "Matching Traffic Goes",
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
            Text("On any network that is not one of your saved routers'. Via a router: the traffic goes through this device's tunnel to that router, and the router's own, current policies decide where it goes; nothing of them is copied here.")
        }
        Section {
            TunnelListEditor(tunnels: $policy.tunnels, inherited: above.tunnels)
            TriPicker(title: "Kill Switch", value: $policy.killSwitch, inherited: above.killSwitch ?? false)
        } header: {
            Text("My Tunnels")
        } footer: {
            Text("Tried from the top: the next one is used when the one above does not work. Kill switch on: when no tunnel works, this traffic is blocked, IPv6 and name lookups included; off: it goes out directly. Also used at routers where this policy says My Tunnels. Empty: the folder's or the global tunnels.")
        }
    }

    // MARK: At routers: one section per saved router set up here

    @ViewBuilder private var routersTab: some View {
        let set = model.config.routers.filter { policy.atRouters?[$0.key] != nil }
        if model.config.routers.isEmpty {
            Section {
                Text("No saved routers. Save one under Settings, Routers while this device is on its network.")
                    .foregroundStyle(.secondary)
            }
        }
        ForEach(set) { r in
            Section {
                PlacePicker(title: "Matching Traffic Goes", place: atBinding(r.key), router: r, unset: nil)
                Button("Remove", role: .destructive) {
                    var map = policy.atRouters ?? [:]
                    map.removeValue(forKey: r.key)
                    policy.atRouters = map.isEmpty ? nil : map
                }
            } header: {
                Text("On \(PlaceText.title(r))'s Network")
            }
        }
        let unset = model.config.routers.filter { policy.atRouters?[$0.key] == nil }
        if !unset.isEmpty {
            Section {
                Menu("Set Up for a Router") {
                    ForEach(unset) { r in
                        Button(PlaceText.title(r)) {
                            var map = policy.atRouters ?? [:]
                            map[r.key] = Place(action: .routerDecides)
                            policy.atRouters = map
                        }
                    }
                }
            } footer: {
                Text("Routers not set up here follow the Others tab.")
            }
        }
    }

    private func atBinding(_ key: String) -> Binding<Place> {
        Binding(get: { policy.atRouters?[key] ?? Place(action: .routerDecides) },
                set: { var map = policy.atRouters ?? [:]; map[key] = $0; policy.atRouters = map })
    }

    // MARK: Other known routers: saved routers not set up in this policy

    @ViewBuilder private var othersTab: some View {
        Section {
            PlacePicker(title: "Matching Traffic Goes",
                        place: Binding(get: { policy.otherRouters ?? Place() },
                                       set: { policy.otherRouters = $0.kind == nil ? nil : $0 }),
                        router: RouterLink(key: "", name: "any router"),
                        unset: policy.awayAction == .tunnel ? "Default (Router Decides)" : "Default (Same as Away)")
        } header: {
            Text("At My Other Routers")
        } footer: {
            Text("On the network of a saved router this policy has no section for under Routers. Router Decides: the traffic goes out as it is and that router's own rules route it. One of the Router's Policies: the policy with that name on whichever router it is.")
        }
    }

    // MARK: Leak protection, as on the router

    @ViewBuilder private var leakTab: some View {
        Section {
            LeakEditor(leak: $leak, inherited: above.leak ?? Leak())
        } header: {
            Text("Leak Protection")
        } footer: {
            Text("These apply while this policy's traffic goes through a tunnel, like the router's leak protection. Inherit: as the folder, else the global settings say.")
        }
    }

    private func save() {
        var p = policy
        p.name = p.name.trimmingCharacters(in: .whitespaces)
        let parsed = lines
        guard PolicyRules.apply(parsed, to: &p) else {
            complaint = PolicyRules.problems(parsed).first
            tab = .rules
            return
        }
        p.leak = leak.isEmpty ? nil : leak
        var c = model.config
        if let f = p.folder, !c.folders.contains(where: { $0.name == f }) {
            c.folders.append(Folder(name: f))
        }
        if let i = c.policies.firstIndex(where: { $0.id == p.id }) {
            c.policies[i] = p
        } else {
            c.policies.append(p)
        }
        c.groupFolders()
        saving = true
        Task {
            complaint = await model.save(c)
            saving = false
            if complaint == nil { dismiss() }
        }
    }

    private func remove() {
        var c = model.config
        c.policies.removeAll { $0.id == policy.id }
        model.apply(c)
        dismiss()
    }
}

/// The global settings or one folder's: what the policies under them inherit.
struct SettingsEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The folder's name, or nil for the global settings.
    let folder: String?
    @State private var name = ""
    @State private var off = false
    @State private var tunnels: [String] = []
    @State private var killSwitch: Bool?
    @State private var leak = Leak()
    @State private var complaint: String?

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
                    TunnelListEditor(tunnels: $tunnels, inherited: folder == nil ? [] : (model.config.global?.tunnels ?? []))
                    TriPicker(title: "Kill Switch", value: $killSwitch,
                              inherited: folder == nil ? nil : (model.config.global?.killSwitch ?? false))
                } header: {
                    Text("Tunnels")
                } footer: {
                    Text("Used by policies that choose no tunnels of their own.")
                }
                Section {
                    LeakEditor(leak: $leak, inherited: folder == nil ? nil : (model.config.global?.leak ?? Leak()))
                } header: {
                    Text("Leak Protection")
                }
                Section {
                    Text("A policy's own setting wins over its folder's, and a folder's over the global settings.")
                        .foregroundStyle(.secondary)
                }
                if folder != nil {
                    Section {
                        Button("Delete Folder", role: .destructive) { deleteFolder() }
                    } footer: {
                        Text("Its policies stay, outside any folder.")
                    }
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(folder.map { "Folder \($0)" } ?? "Global Settings")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(folder != nil && name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        let s: PolicySettings
        if let folder, let f = model.config.folders.first(where: { $0.name == folder }) {
            name = f.name
            off = f.off ?? false
            s = f.settings
        } else {
            name = folder ?? ""
            s = model.config.global ?? PolicySettings()
        }
        tunnels = s.tunnels ?? []
        killSwitch = s.killSwitch
        leak = s.leak ?? Leak()
    }

    private func save() {
        var s = PolicySettings()
        s.tunnels = tunnels.isEmpty ? nil : tunnels
        s.killSwitch = killSwitch
        s.leak = leak.isEmpty ? nil : leak
        var c = model.config
        if let folder {
            let newName = name.trimmingCharacters(in: .whitespaces)
            var f = c.folders.first(where: { $0.name == folder }) ?? Folder(name: folder)
            f.name = newName
            f.off = off ? true : nil
            f.settings = s
            c.folders.removeAll { $0.name == folder }
            c.folders.append(f)
            for i in c.policies.indices where c.policies[i].folder == folder {
                c.policies[i].folder = newName
            }
        } else {
            c.global = s.isEmpty ? nil : s
        }
        Task {
            complaint = await model.save(c)
            if complaint == nil { dismiss() }
        }
    }

    /// Takes the folder away; its policies stay, outside any folder.
    private func deleteFolder() {
        guard let folder else { return }
        var c = model.config
        c.folders.removeAll { $0.name == folder }
        for i in c.policies.indices where c.policies[i].folder == folder {
            c.policies[i].folder = nil
        }
        Task {
            complaint = await model.save(c)
            if complaint == nil { dismiss() }
        }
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

    var body: some View {
        NavigationStack {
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
                        Text("Policies of \(copies.router ?? "the Router")")
                    } footer: {
                        Text("Copies go into a folder named after the router, after your other policies. Their tunnels are this device's tunnels with the same names; a copy without one goes via the router when the router has a tunnel of this device, else it is saved off for you to finish. On the router's own network a copy leaves the traffic to the router. Tunnel keys and the router's device lists are never copied.")
                    }
                } else if problem == nil {
                    ProgressView("Asking the router…")
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle("Copy from a Router")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Copy") { copy() }
                        .disabled(picked.isEmpty || working)
                }
            }
        }
        .task {
            do {
                let c = try await model.helper.copies()
                copies = c
                picked = Set(c.policies.map(\.name))
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func summary(_ p: CopyPolicy) -> String {
        var parts: [String] = []
        let places = p.domains.count + p.asns.count + p.cidrs.count
        parts.append(places == 1 ? "1 rule" : "\(places) rules")
        if !p.tunnels.isEmpty { parts.append("through " + p.tunnels.joined(separator: ", then ")) }
        if !p.enabled { parts.append("off") }
        return parts.joined(separator: ", ")
    }

    private func copy() {
        working = true
        Task {
            do {
                let pols = try await model.helper.copyPolicies(names: Array(picked))
                var c = model.config
                c.addCopies(pols)
                if let complaint = await model.save(c) {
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
