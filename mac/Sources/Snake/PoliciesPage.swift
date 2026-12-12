import SnakeKit
import SwiftUI
import UniformTypeIdentifiers

struct PoliciesPage: View {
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
                HelperMissing()
            } else if model.config.policies.isEmpty {
                ContentUnavailableView {
                    Label("No Policies", systemImage: "arrow.triangle.branch")
                } description: {
                    Text("A policy sends chosen apps, sites or addresses through a tunnel, directly, or blocks them. Everything else goes out directly.")
                } actions: {
                    Button("Add Policy") { add() }
                }
            } else {
                List {
                    Section {
                        ForEach(model.config.policies) { policy in
                            PolicyRow(policy: policy) { on in
                                var c = model.config
                                if let i = c.policies.firstIndex(where: { $0.id == policy.id }) {
                                    c.policies[i].enabled = on
                                    model.apply(c)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { editing = Draft(policy: policy, isNew: false) }
                            .contextMenu {
                                Button("Edit…") { editing = Draft(policy: policy, isNew: false) }
                                Button("Delete", role: .destructive) {
                                    var c = model.config
                                    c.policies.removeAll { $0.id == policy.id }
                                    model.apply(c)
                                }
                            }
                        }
                        .onMove { from, to in
                            var c = model.config
                            c.policies.move(fromOffsets: from, toOffset: to)
                            model.apply(c)
                        }
                    } footer: {
                        Text("When two policies cover the same connection, the higher one wins. Drag to reorder, double-click to edit.")
                    }
                }
            }
        }
        .navigationTitle("Policies")
        .toolbar {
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
    }

    private func add() {
        editing = Draft(policy: model.config.newPolicy(), isNew: true)
    }
}

struct PolicyRow: View {
    @Environment(AppModel.self) private var model
    let policy: Policy
    let setEnabled: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { policy.enabled }, set: setEnabled)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(policy.name)
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.switch)
    }

    private var summary: String {
        var what: [String] = []
        if !policy.apps.isEmpty { what.append(policy.apps.count == 1 ? "1 app" : "\(policy.apps.count) apps") }
        let places = policy.domains.count + policy.cidrs.count + policy.asns.count
        if places > 0 { what.append(places == 1 ? "1 site or address" : "\(places) sites or addresses") }
        if what.isEmpty { what.append("nothing chosen yet") }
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
        return what.joined(separator: " and ") + ", " + route
    }
}

struct PolicyEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var policy: Policy
    @State private var apps: String
    @State private var excluded: String
    @State private var sites: String
    @State private var addresses: String
    @State private var networks: String
    @State private var choosingApp = false
    @State private var saving = false
    @State private var complaint: String?
    private let isNew: Bool

    init(policy: Policy, isNew: Bool) {
        self.isNew = isNew
        _policy = State(initialValue: policy)
        _apps = State(initialValue: Lines.join(policy.apps))
        _excluded = State(initialValue: Lines.join(policy.excludeApps))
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
                            Text("Import a tunnel on the Tunnels page first.")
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
                            if model.config.mode == Mode.connected {
                                Text("On the home network the router carries this traffic with the policy chosen here, and the tunnels above are used away from home.")
                            }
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
                    editor($apps)
                    Button("Choose App…") { choosingApp = true }
                    Toggle("Include Programs These Apps Start", isOn: Binding(
                        get: { AppRules.allHaveChildren(Lines.split(apps)) },
                        set: { apps = Lines.join(AppRules.setChildren(Lines.split(apps), $0)) }))
                        .disabled(Lines.split(apps).isEmpty)
                } header: {
                    Text("Apps")
                } footer: {
                    Text("One per line: the path of an app, program or folder, or name:curl, or name:Google Chrome*. With apps and nothing below, everything those apps do follows this policy. With apps and sites, only those sites in those apps. An app's own helpers inside its bundle are always included. With children: in front of a line (the switch does that for every line), programs from elsewhere that the app starts are included too, such as the commands run in a terminal. Helpers that the system starts on an app's behalf are not started by the app itself, so this does not cover them.")
                }
                Section {
                    editor($excluded)
                } header: {
                    Text("Apps to Leave Out")
                }
                Section {
                    editor($sites)
                } header: {
                    Text("Sites")
                } footer: {
                    Text("One rule per line, written as on the router: example.com covers the domain and all its subdomains, .example.com only the subdomains.")
                }
                Section {
                    editor($addresses)
                    TextField("Network Numbers (ASN)", text: $networks, prompt: Text("13335, 15169"))
                } header: {
                    Text("Addresses")
                } footer: {
                    Text("Address ranges, one per line, such as 203.0.113.0/24.")
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "New Policy" : "Edit Policy")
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
        .frame(minWidth: 540, minHeight: 620)
        .fileImporter(isPresented: $choosingApp, allowedContentTypes: [.applicationBundle, .unixExecutable]) { result in
            if case .success(let url) = result {
                apps = Lines.join(Lines.split(apps) + [url.path(percentEncoded: false).trimmingSuffix("/")])
            }
        }
        .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications"))
    }

    private func editor(_ text: Binding<String>) -> some View {
        TextEditor(text: text)
            .font(.body.monospaced())
            .frame(minHeight: 54)
            .autocorrectionDisabled()
    }

    private var routerPolicy: Binding<String> {
        Binding(
            get: { policy.routerPolicy ?? "" },
            set: { policy.routerPolicy = $0.isEmpty ? nil : $0 })
    }

    /// The router's offered policies, and the saved choice when the
    /// router is not in reach to list it.
    private var routerChoices: [String] {
        var names = (model.status?.home?.policies ?? []).map(\.name)
        if let saved = policy.routerPolicy, !saved.isEmpty, !names.contains(saved) { names.append(saved) }
        return names
    }

    /// A tunnel's switch: turning it on puts it last in the order.
    private func uses(_ id: String) -> Binding<Bool> {
        Binding(
            get: { policy.tunnels.contains(id) },
            set: { on in
                policy.tunnels.removeAll { $0 == id }
                if on { policy.tunnels.append(id) }
            })
    }

    private func save() {
        guard let asns = Lines.asns(networks) else {
            complaint = "Network numbers must be numbers, such as 13335."
            return
        }
        var p = policy
        p.name = p.name.trimmingCharacters(in: .whitespaces)
        p.apps = Lines.split(apps)
        p.excludeApps = Lines.split(excluded)
        p.domains = Lines.split(sites)
        p.cidrs = Lines.split(addresses)
        p.asns = asns
        if p.kind != .tunnel {
            p.tunnels = []
            p.killSwitch = nil
            p.routerPolicy = nil
        }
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
}

extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) && count > suffix.count ? String(dropLast(suffix.count)) : self
    }
}

/// Asks the helper which policy a connection would follow.
struct TestSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var app = ""
    @State private var name = ""
    @State private var address = ""
    @State private var answer: String?
    @State private var complaint: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("App Path", text: $app, prompt: Text("/Applications/Safari.app"))
                    TextField("Site", text: $name, prompt: Text("example.com"))
                    TextField("Address", text: $address, prompt: Text("203.0.113.7"))
                } footer: {
                    Text("Fill in what you know. One field is enough.")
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
            .formStyle(.grouped)
            .navigationTitle("Test a Connection")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Test") { run() }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 320)
    }

    private func run() {
        Task {
            do {
                let v = try await model.helper.test(
                    appPath: app.trimmingCharacters(in: .whitespaces),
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
        let policy = v.policyName ?? "a policy"
        let rule = v.rule.map { $0 == "app" ? " (the app itself)" : " (rule \($0))" } ?? ""
        switch Action(rawValue: v.action) ?? .tunnel {
        case .tunnel:
            return "Policy “\(policy)”\(rule) sends it through \(v.tunnels.map(model.tunnelName).joined(separator: ", then "))."
        case .direct:
            return "Policy “\(policy)”\(rule) sends it out directly."
        case .block:
            return "Policy “\(policy)”\(rule) blocks it."
        }
    }
}
