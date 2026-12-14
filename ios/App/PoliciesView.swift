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
                        // One flat list, so a move can take a policy past a
                        // folder and a folder's row moves the whole folder
                        // (SnakeKit ClientConfig.moveRow decides where a drop lands).
                        let rows = model.config.policyRows(closed: closedSet)
                        Section {
                            ForEach(rows, id: \.self) { r in
                                switch r {
                                case .folder(let name):
                                    FolderRow(name: name, detail: folderDetail(name),
                                              isOpen: Binding(get: { !closedSet.contains(name) },
                                                              set: { setClosed(name, !$0) })) {
                                        settings = SettingsTarget(folder: name)
                                    }
                                    .padding(.leading, CGFloat(model.config.depth(of: r)) * 16)
                                    .deleteDisabled(true)
                                case .policy(let id):
                                    if let i = model.config.policies.firstIndex(where: { $0.id == id }) {
                                        let policy = model.config.policies[i]
                                        PolicyRow(number: i + 1, policy: policy) { editing = Draft(policy: policy, isNew: false) }
                                            // Inside a folder: under its name, one step per level.
                                            .padding(.leading, CGFloat(model.config.depth(of: r)) * 16)
                                    }
                                }
                            }
                            .onDelete { offsets in
                                var c = model.config
                                let ids = offsets.compactMap { i -> Int? in
                                    if case .policy(let id) = rows[i] { return id }
                                    return nil
                                }
                                let names = c.policies.filter { ids.contains($0.id) }.map(\.name)
                                c.policies.removeAll { ids.contains($0.id) }
                                model.apply(c, what: names.count == 1 ? "Deleting “\(names[0])”" : "Deleting \(names.count) policies")
                            }
                            .onMove { from, to in
                                guard let f = from.first else { return }
                                var c = model.config
                                c.moveRow(in: rows, from: f, to: to)
                                if c != model.config {
                                    let moved: String
                                    switch rows[f] {
                                    case .folder(let name): moved = "Moving the folder “\(name)”"
                                    case .policy(let id): moved = "Moving “\(c.policies.first { $0.id == id }?.name ?? "")”"
                                    }
                                    model.apply(c, what: moved)
                                }
                            }
                        } footer: {
                            Text("Checked from the top: the first policy that matches a connection decides it. Tap Edit to move policies: a policy moved in among a folder's policies joins that folder, anywhere else it leaves it; moving a folder's row moves the whole folder. A policy or folder moved right under an empty folder goes into it.")
                        }
                    }
                    Section {
                        Button("New Folder…", systemImage: "folder.badge.plus") {
                            folderName = ""
                            namingFolder = true
                        }
                    } footer: {
                        Text("A folder gives its policies tunnels, a kill switch and leak protection they do not set themselves. What no folder sets comes from Settings, Default. Tap a folder's name to change it.")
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
            if open == "nested" {
                // A folder inside "Work" holding the third policy.
                try? await Task.sleep(for: .seconds(1.5))
                var c = model.config
                var inner = Folder(name: "Hotspot")
                inner.parent = "Work"
                inner.off = true
                c.folders.append(inner)
                if c.policies.count > 2 { c.policies[2].folder = "Hotspot" }
                c.groupFolders()
                model.apply(c)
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

    /// Folders shown closed (only their row), kept between launches.
    @AppStorage("closedFolders") private var closedFolders = ""

    private var closedSet: Set<String> {
        Set(closedFolders.split(separator: "\n").map(String.init))
    }

    private func setClosed(_ folder: String, _ closed: Bool) {
        var names = closedFolders.split(separator: "\n").map(String.init).filter { $0 != folder }
        if closed { names.append(folder) }
        withAnimation { closedFolders = names.joined(separator: "\n") }
    }

    private func addFolder() {
        let name = folderName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !model.config.folders.contains(where: { $0.name == name }) else { return }
        var c = model.config
        c.folders.append(Folder(name: name))
        model.apply(c, what: "Adding the folder “\(name)”")
    }

    private func folderDetail(_ name: String) -> String {
        // Policies in it at any depth.
        let n = model.config.policies.filter { model.config.folder($0.folder, isIn: name) }.count
        let off = model.config.folders.first { $0.name == name }?.off == true
        return (n == 1 ? "1 policy" : "\(n) policies") + (off ? ", off" : "")
    }
}

/// A folder's row in the policy list: opens or closes the folder, and
/// opens its settings.
struct FolderRow: View {
    let name: String
    let detail: String
    @Binding var isOpen: Bool
    let edit: () -> Void

    var body: some View {
        HStack {
            Button {
                isOpen.toggle()
            } label: {
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOpen ? "Close \(name)" : "Open \(name)")
            Button(action: edit) {
                LabeledContent {
                    Text(detail)
                } label: {
                    Label(name, systemImage: "folder")
                        .fontWeight(.semibold)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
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
                    model.apply(c, what: (on ? "Switching on “" : "Switching off “") + policy.name + "”")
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
