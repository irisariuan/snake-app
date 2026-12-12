import SnakeMobile
import SwiftUI

struct PoliciesView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Draft?
    @State private var testing = false

    /// A policy open in the editor.
    struct Draft: Identifiable {
        var policy: Policy
        var isNew: Bool
        var id: Int { policy.id }
    }

    var body: some View {
        Group {
            if model.status == nil {
                CoreMissing()
            } else if model.config.policies.isEmpty {
                ContentUnavailableView {
                    Label("No Policies", systemImage: "arrow.triangle.branch")
                } description: {
                    Text("A policy sends chosen sites or addresses through a tunnel, directly, or blocks them. Everything else goes out directly.")
                } actions: {
                    Button("Add Policy") { add() }
                }
            } else {
                List {
                    Section {
                        ForEach(model.config.policies) { policy in
                            PolicyRow(policy: policy) { editing = Draft(policy: policy, isNew: false) }
                        }
                        .onDelete { offsets in
                            var c = model.config
                            c.policies.remove(atOffsets: offsets)
                            model.apply(c)
                        }
                        .onMove { from, to in
                            var c = model.config
                            c.policies.move(fromOffsets: from, toOffset: to)
                            model.apply(c)
                        }
                    } footer: {
                        Text("The first policy that matches a connection decides it.")
                    }
                }
            }
        }
        .navigationTitle("Policies")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !model.config.policies.isEmpty { EditButton() }
            }
            ToolbarItem {
                Button("Test a Connection", systemImage: "questionmark.circle") { testing = true }
                    .disabled(model.status == nil)
            }
            ToolbarSpacer(.fixed)
            ToolbarItem(placement: .primaryAction) {
                Button("Add Policy", systemImage: "plus") { add() }
                    .disabled(model.status == nil)
            }
        }
        .sheet(item: $editing) { draft in
            PolicyEditor(policy: draft.policy, isNew: draft.isNew)
        }
        .sheet(isPresented: $testing) { TestSheet() }
        .task {
            // SNAKE_OPEN=policy opens the first policy (for pictures).
            guard ProcessInfo.processInfo.environment["SNAKE_OPEN"] == "policy" else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if let first = model.config.policies.first { editing = Draft(policy: first, isNew: false) }
        }
    }

    private func add() {
        editing = Draft(policy: model.config.newPolicy(), isNew: true)
    }
}

struct PolicyRow: View {
    @Environment(AppModel.self) private var model
    let policy: Policy
    let edit: () -> Void

    var body: some View {
        HStack {
            Button(action: edit) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(policy.name.isEmpty ? "Unnamed" : policy.name)
                        .foregroundStyle(.primary)
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Toggle("On", isOn: Binding(get: { policy.enabled }, set: { on in
                var c = model.config
                if let i = c.policies.firstIndex(where: { $0.id == policy.id }) {
                    c.policies[i].enabled = on
                    model.apply(c)
                }
            }))
            .labelsHidden()
        }
    }

    private var summary: String {
        let places = policy.domains.count + policy.cidrs.count + policy.asns.count
        var what = places == 0 ? "nothing chosen yet" : (places == 1 ? "1 site or address" : "\(places) sites or addresses")
        if !policy.apps.isEmpty { what += ", app rules (not on \(deviceName))" }
        let route: String
        switch policy.kind {
        case .tunnel:
            let home = policy.routerPolicy.flatMap { $0.isEmpty ? nil : $0 }
            let own = policy.tunnels.isEmpty
                ? nil : "through " + policy.tunnels.map(model.tunnelName).joined(separator: ", then ")
            let connected = model.config.mode == Mode.connected
            let parts: [String?] = [connected ? home.map { "at home by the router's \"\($0)\"" } : nil,
                                    connected && home != nil ? own.map { "away " + $0 } : own]
            let said = parts.compactMap { $0 }
            route = (said.isEmpty ? "no tunnel chosen" : said.joined(separator: ", "))
                + (policy.killSwitch == true ? ", kill switch on" : ", kill switch off")
        case .direct: route = "directly"
        case .block: route = "blocked"
        }
        return what + ", " + route
    }
}

struct PolicyEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var policy: Policy
    @State private var sites: String
    @State private var addresses: String
    @State private var networks: String
    @State private var saving = false
    @State private var complaint: String?
    private let isNew: Bool

    init(policy: Policy, isNew: Bool) {
        self.isNew = isNew
        _policy = State(initialValue: policy)
        _sites = State(initialValue: Lines.join(policy.domains))
        _addresses = State(initialValue: Lines.join(policy.cidrs))
        _networks = State(initialValue: policy.asns.map(String.init).joined(separator: ", "))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $policy.name)
                    Toggle("On", isOn: $policy.enabled)
                }
                Section {
                    Picker("Matching Traffic Goes", selection: $policy.kind) {
                        Text("Through a Tunnel").tag(Action.tunnel)
                        Text("Directly").tag(Action.direct)
                        Text("Nowhere (Blocked)").tag(Action.block)
                    }
                    if policy.kind == .tunnel {
                        if model.config.tunnels.isEmpty {
                            Text("Import a tunnel on the Tunnels tab first.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(model.config.tunnels) { tunnel in
                            Toggle(tunnel.name, isOn: uses(tunnel.id))
                        }
                        if model.config.mode == Mode.connected {
                            Picker("At Home, Use the Router's", selection: routerPolicy) {
                                Text("Nothing (Router Decides)").tag("")
                                ForEach(routerChoices, id: \.self) { name in
                                    Text(name).tag(name)
                                }
                            }
                        }
                        Toggle("Kill Switch", isOn: Binding(
                            get: { policy.killSwitch ?? false },
                            set: { policy.killSwitch = $0 }))
                    }
                } header: {
                    Text("Route")
                } footer: {
                    if policy.kind == .tunnel {
                        VStack(alignment: .leading, spacing: 4) {
                            if policy.tunnels.count > 1 {
                                Text("Order: \(policy.tunnels.map(model.tunnelName).joined(separator: ", then ")). The next one is used when the one before it does not work.")
                            }
                            Text(policy.killSwitch == true
                                ? "Kill switch on: when no tunnel works, this traffic is blocked. It never goes out without a tunnel, IPv6 and name lookups included."
                                : "Kill switch off: when no tunnel works, this traffic goes out directly, without a tunnel.")
                        }
                    }
                }
                Section {
                    TextEditor(text: $sites)
                        .font(.body.monospaced())
                        .frame(minHeight: 110)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Sites")
                } footer: {
                    Text("One per line, in the router's rule format. example.com covers its subdomains too; =example.com is that name only; *.example.net is one level below; ~word is any name with that word in it.")
                }
                Section {
                    TextEditor(text: $addresses)
                        .font(.body.monospaced())
                        .frame(minHeight: 70)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Addresses")
                } footer: {
                    Text("One per line: 203.0.113.0/24 or 2001:db8::/32.")
                }
                Section {
                    TextField("Network Numbers", text: $networks, prompt: Text("13335, 15169"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Networks (ASN)")
                }
                if !policy.apps.isEmpty || !policy.excludeApps.isEmpty {
                    Section {
                        Text("This policy has app rules from another device. iOS does not tell which app a connection belongs to, so on this \(deviceName) a policy with app rules matches nothing.")
                            .foregroundStyle(.secondary)
                        Button("Remove the App Rules Here", role: .destructive) {
                            policy.apps = []
                            policy.excludeApps = []
                        }
                    } header: {
                        Text("Apps")
                    }
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
                if !isNew {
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

    private func uses(_ id: String) -> Binding<Bool> {
        Binding(
            get: { policy.tunnels.contains(id) },
            set: { on in
                if on {
                    if !policy.tunnels.contains(id) { policy.tunnels.append(id) }
                } else {
                    policy.tunnels.removeAll { $0 == id }
                }
            })
    }

    private var routerPolicy: Binding<String> {
        Binding(get: { policy.routerPolicy ?? "" }, set: { policy.routerPolicy = $0.isEmpty ? nil : $0 })
    }

    /// The router's offers, plus the saved name when the router is not here to list it.
    private var routerChoices: [String] {
        var names = model.status?.home?.policies.map(\.name) ?? []
        if let saved = policy.routerPolicy, !saved.isEmpty, !names.contains(saved) { names.append(saved) }
        return names
    }

    private func save() {
        guard let asns = Lines.asns(networks) else {
            complaint = "Network numbers are numbers such as 13335, separated by commas."
            return
        }
        var p = policy
        p.name = p.name.trimmingCharacters(in: .whitespaces)
        p.domains = Lines.split(sites)
        p.cidrs = Lines.split(addresses)
        p.asns = asns
        var c = model.config
        if let i = c.policies.firstIndex(where: { $0.id == p.id }) {
            c.policies[i] = p
        } else {
            c.policies.append(p)
        }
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

struct TestSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""
    @State private var answer: String?
    @State private var complaint: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Site", text: $name, prompt: Text("example.com"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Address", text: $address, prompt: Text("203.0.113.7"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("Fill in what you know. One field is enough.")
                }
                Section {
                    Button("Test") { run() }
                }
                if let answer {
                    Section("Result") { Text(answer) }
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Test a Connection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func run() {
        Task {
            do {
                let v = try await model.helper.test(
                    appPath: "",
                    name: name.trimmingCharacters(in: .whitespaces),
                    address: address.trimmingCharacters(in: .whitespaces))
                complaint = nil
                answer = describe(v)
            } catch {
                answer = nil
                complaint = error.localizedDescription
            }
        }
    }

    private func describe(_ v: Verdict) -> String {
        guard v.matched else { return "No policy covers it. It goes out directly." }
        let policy = v.policyName.map { "Policy \"\($0)\"" } ?? "A policy"
        let rule = v.rule.map { " (rule \($0))" } ?? ""
        switch v.action {
        case "direct": return "\(policy)\(rule): it goes out directly."
        case "block": return "\(policy)\(rule): it is blocked."
        default:
            let tunnels = v.tunnels.map(model.tunnelName).joined(separator: ", then ")
            let fallback = v.killSwitch == true ? "blocked when no tunnel works" : "directly when no tunnel works"
            return "\(policy)\(rule): through \(tunnels.isEmpty ? "no tunnel" : tunnels); \(fallback)."
        }
    }
}
