import SnakeMobile
import SwiftUI

struct PoliciesView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Draft?
    @State private var settings: SettingsTarget?
    @State private var testing = false
    @State private var copying = false
    @State private var namingFolder = false
    @State private var folderName = ""
    @State private var showProfiles = false

    /// A policy open in the editor.
    struct Draft: Identifiable {
        var policy: Policy
        var isNew: Bool
        var tab: PolicyEditor.Tab = .rules
        var id: Int { policy.id }
    }

    /// The global settings (folder nil) or a folder's, open in a sheet.
    struct SettingsTarget: Identifiable {
        var folder: String?
        var id: String { folder.map { "folder " + $0 } ?? "global" }
    }

    var body: some View {
        Group {
            if model.status == nil {
                CoreMissing()
            } else {
                List {
                    Section {
                        NavigationLink {
                            ProfilesView()
                        } label: {
                            LabeledContent {
                                Text(profileText)
                            } label: {
                                Label("Profile", systemImage: "rectangle.stack")
                            }
                        }
                    } footer: {
                        if !model.config.profiles.isEmpty {
                            Text("Only the running profile's policies apply. The numbers below stay the order for all profiles.")
                        }
                    }
                    if model.config.policies.isEmpty {
                        Section {
                            Text("A policy sends chosen sites or addresses through your tunnels, via one of your routers, directly, or blocks them. Everything else goes out directly.")
                                .foregroundStyle(.secondary)
                            Button("Add Policy") { add() }
                        }
                    } else {
                        Section {
                            ForEach(Array(model.config.policies.enumerated()), id: \.element.id) { index, policy in
                                PolicyRow(number: index + 1, policy: policy) { editing = Draft(policy: policy, isNew: false) }
                            }
                            .onDelete { offsets in
                                var c = model.config
                                c.policies.remove(atOffsets: offsets)
                                model.apply(c)
                            }
                            .onMove { from, to in
                                var c = model.config
                                c.policies.move(fromOffsets: from, toOffset: to)
                                c.groupFolders()
                                model.apply(c)
                            }
                        } footer: {
                            Text("Checked from the top: the first policy that matches a connection decides it. A folder's policies stay next to each other.")
                        }
                    }
                    Section {
                        ForEach(model.config.folderOrder, id: \.self) { name in
                            Button { settings = SettingsTarget(folder: name) } label: {
                                LabeledContent {
                                    Text(folderDetail(name))
                                } label: {
                                    Label(name, systemImage: "folder")
                                }
                            }
                            .tint(.primary)
                        }
                        Button("New Folder…", systemImage: "folder.badge.plus") {
                            folderName = ""
                            namingFolder = true
                        }
                    } header: {
                        Text("Folders")
                    } footer: {
                        Text("A folder gives its policies tunnels, a kill switch and leak protection they do not set themselves. What no folder sets comes from Settings, Global Settings.")
                    }
                }
            }
        }
        .navigationTitle("Policies")
        .navigationDestination(isPresented: $showProfiles) { ProfilesView() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !model.config.policies.isEmpty { EditButton() }
            }
            ToolbarItem {
                Menu("More", systemImage: "ellipsis") {
                    Button("Test a Connection", systemImage: "questionmark.circle") { testing = true }
                    Button("Copy from a Router", systemImage: "square.on.square") { copying = true }
                }
                .disabled(model.status == nil)
            }
            ToolbarSpacer(.fixed)
            ToolbarItem(placement: .primaryAction) {
                Button("Add Policy", systemImage: "plus") { add() }
                    .disabled(model.status == nil)
            }
        }
        .sheet(item: $editing) { draft in
            PolicyEditor(policy: draft.policy, isNew: draft.isNew, tab: draft.tab)
        }
        .sheet(item: $settings) { target in
            SettingsEditor(folder: target.folder)
        }
        .sheet(isPresented: $testing) { TestSheet() }
        .sheet(isPresented: $copying) { CopySheet() }
        .alert("New Folder", isPresented: $namingFolder) {
            TextField("Name", text: $folderName)
            Button("Cancel", role: .cancel) {}
            Button("Add") { addFolder() }
        }
        .task {
            // SNAKE_OPEN=policy or routers opens the first policy (for pictures).
            let open = ProcessInfo.processInfo.environment["SNAKE_OPEN"]
            if open == "profiles" || open == "profile" {
                try? await Task.sleep(for: .seconds(1.5))
                showProfiles = true
                return
            }
            guard open == "policy" || open == "routers" else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if let first = model.config.policies.first {
                editing = Draft(policy: first, isNew: false, tab: open == "routers" ? .routers : .rules)
            }
        }
    }

    private var profileText: String {
        if let p = model.status?.profile { return p.name }
        return model.config.profiles.isEmpty ? "Every Policy" : "None Applies"
    }

    private func add() {
        editing = Draft(policy: model.config.newPolicy(), isNew: true)
    }

    private func addFolder() {
        let name = folderName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !model.config.folders.contains(where: { $0.name == name }) else { return }
        var c = model.config
        c.folders.append(Folder(name: name))
        model.apply(c)
    }

    private func folderDetail(_ name: String) -> String {
        let n = model.config.policies.filter { $0.folder == name }.count
        let off = model.config.folders.first { $0.name == name }?.off == true
        return (n == 1 ? "1 policy" : "\(n) policies") + (off ? ", off" : "")
    }
}

struct PolicyRow: View {
    @Environment(AppModel.self) private var model
    let number: Int
    let policy: Policy
    let edit: () -> Void

    var body: some View {
        HStack {
            Text(verbatim: "\(number)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button(action: edit) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(policy.name.isEmpty ? "Unnamed" : policy.name)
                        .foregroundStyle(.primary)
                    if let folder = policy.folder, !folder.isEmpty {
                        Text("\(Image(systemName: "folder")) \(folder)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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
        let c = model.config
        let p = c.effective(policy)
        var what = policy.allTraffic == true ? "All traffic" : PolicyRules.summary(PolicyRules.parse(PolicyRules.text(of: policy)))
        if what.isEmpty { what = "Nothing chosen yet" }
        if !policy.apps.isEmpty { what += " (app rules never match on \(deviceName))" }
        var route: String
        let away = c.place(of: policy, at: nil)
        switch away.kind {
        case .tunnel, nil:
            route = p.tunnels.isEmpty ? "no tunnel chosen" : "through " + p.tunnels.map(model.tunnelName).joined(separator: ", then ")
            route += p.killSwitch == true ? ", kill switch on" : ", kill switch off"
        default:
            let said = PlaceText.describe(away, in: c)
            route = said.prefix(1).lowercased() + said.dropFirst()
        }
        if c.routerCarries(policy) { route += ", a router's policy at home" }
        if !p.enabled && policy.enabled { route += ", folder off" }
        return what + ": " + route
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
                    Section("Could Not Test") {
                        Label(complaint.sentence, systemImage: "exclamationmark.triangle")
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
