import AppKit
import SnakeKit
import SwiftUI

struct PoliciesPage: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Draft?
    @State private var testing = false
    @State private var shownForTest = false
    @State private var editingFolder: FolderDraft?
    @State private var copying = false
    @State private var newFolder = false
    @State private var folderName = ""
    /// The global settings (name nil) or a folder open in the settings editor.
    struct FolderDraft: Identifiable {
        var name: String?
        /// What was typed before a refused save.
        var typed: Folder? = nil
        var id: String { name ?? "\u{0}global" }
    }

    /// A policy open in the editor.
    struct Draft: Identifiable {
        var policy: Policy
        var isNew: Bool
        var tab: PolicyEditor.Tab = .rules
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
                // The Mac's outline view: rows in folders, with dragging
                // (see PolicyOutline).
                PolicyOutline(
                    config: model.config,
                    shownProfile: model.shownProfile,
                    closed: Binding(get: { closedSet }, set: { closedFolders = $0.sorted().joined(separator: "\n") }),
                    summary: { PolicySummary.text($0, model: model) },
                    apply: { model.apply($0) },
                    editPolicy: { editing = Draft(policy: $0, isNew: false) },
                    editFolder: { editingFolder = FolderDraft(name: $0) })
            }
        }
        .navigationTitle("Policies")
        // Whose switches the list shows: the running profile's.
        .navigationSubtitle(model.shownProfile.flatMap { id in model.config.profiles.first { $0.id == id } }
            .map { "Switches of “\($0.name)”" } ?? "")
        .toolbar {
            ToolbarItem {
                Button("Test a Connection", systemImage: "questionmark.circle") { testing = true }
                    .disabled(model.status == nil)
            }
            ToolbarItem {
                Button("Copy Policies from a Router", systemImage: "doc.on.doc") { copying = true }
                    .disabled(model.status?.home?.state != HomeStatus.home)
                    .help("Copies the rules of the saved router of this network into your policies.")
            }
            ToolbarItem {
                Button("New Folder", systemImage: "folder.badge.plus") { newFolder = true }
                    .disabled(model.status == nil)
            }
            ToolbarSpacer(.fixed)
            ToolbarItem(placement: .primaryAction) {
                Button("Add Policy", systemImage: "plus") { add() }
                    .disabled(model.status == nil)
            }
        }
        .sheet(item: $editingFolder) { draft in SettingsEditor(folder: draft.name, draft: draft.typed) }
        .sheet(isPresented: $copying) { CopySheet() }
        .alert("New Folder", isPresented: $newFolder) {
            TextField("Name", text: $folderName)
            Button("Cancel", role: .cancel) { folderName = "" }
            Button("Add") { addFolder() }
        } message: {
            Text("Folders keep their policies together in the list and can give them tunnels, a kill switch and leak protection.")
        }
        .sheet(item: $editing) { draft in
            PolicyEditor(policy: draft.policy, isNew: draft.isNew, tab: draft.tab)
        }
        .sheet(isPresented: $testing) { TestSheet() }
        .onChange(of: model.reopen, initial: true) {
            // "Edit Again" after a refused save: open the editor with what was typed.
            switch model.reopen?.draft {
            case .policy(let p, let isNew):
                editing = Draft(policy: p, isNew: isNew)
            case .settings(let folder, let typed):
                editingFolder = FolderDraft(name: folder, typed: typed)
            default:
                return
            }
            model.reopen = nil
        }
        .onChange(of: model.config.policies, initial: true) {
            // SNAKE_TEST_CLOSE=1 closes the first folder, for a picture.
            if ProcessInfo.processInfo.environment["SNAKE_TEST_CLOSE"] == "1",
               let f = model.config.folderOrder.first, !isClosed(f) {
                setClosed(f, true)
            }
            // SNAKE_TEST_EDIT=policy opens the first policy's editor, on the
            // tab SNAKE_TEST_TAB names (away, routers, leak), for
            // pictures.
            let env = ProcessInfo.processInfo.environment
            if env["SNAKE_TEST_EDIT"] == "policy", editing == nil, !shownForTest,
               var first = model.config.policies.first {
                shownForTest = true
                // SNAKE_TEST_RULES=1: rules with a mistake, for a picture
                // of the editor's colours and underlines.
                if env["SNAKE_TEST_RULES"] == "1" {
                    first.apps += ["folder:Tools", "children:/Applications/iTerm.app"]
                    first.domains = ["**.video.example # streaming", "=example.org", "exa mple.com", "!ads.example.org"]
                    first.cidrs = ["203.0.113.0/24"]
                }
                let tabs: [String: PolicyEditor.Tab] = ["away": .away, "routers": .routers, "leak": .leak]
                editing = Draft(policy: first, isNew: false, tab: tabs[env["SNAKE_TEST_TAB"] ?? ""] ?? .rules)
            }
        }
    }

    private func add() {
        editing = Draft(policy: model.config.newPolicy(), isNew: true)
    }

    /// Closed folders, kept between launches (their names, one per line).
    @AppStorage("closedFolders") private var closedFolders = ""

    private var closedSet: Set<String> {
        Set(closedFolders.split(separator: "\n").map(String.init))
    }

    private func isClosed(_ folder: String?) -> Bool {
        guard let folder else { return false }
        return closedFolders.split(separator: "\n").contains { $0 == folder }
    }

    private func setClosed(_ folder: String, _ closed: Bool) {
        var names = closedSet
        if closed { names.insert(folder) } else { names.remove(folder) }
        closedFolders = names.sorted().joined(separator: "\n")
    }

    private func addFolder() {
        let name = folderName.trimmingCharacters(in: .whitespaces)
        folderName = ""
        guard !name.isEmpty, !model.config.folders.contains(where: { $0.name == name }) else { return }
        var c = model.config
        c.folders.append(Folder(name: name))
        model.apply(c)
    }
}

/// The line under a policy's name in the list: what it covers and where
/// it sends it.
@MainActor
enum PolicySummary {
    static func text(_ policy: Policy, model: AppModel) -> String {
        let c = model.config
        let e = c.effective(policy)
        var what: [String] = []
        if policy.allTraffic == true {
            what.append(policy.apps.isEmpty ? "all traffic" : "all traffic of " + (policy.apps.count == 1 ? "1 app" : "\(policy.apps.count) apps"))
        } else if !policy.apps.isEmpty {
            what.append(policy.apps.count == 1 ? "1 app" : "\(policy.apps.count) apps")
        }
        let places = policy.domains.count + policy.cidrs.count + policy.asns.count
        if places > 0 { what.append(places == 1 ? "1 site or address" : "\(places) sites or addresses") }
        if what.isEmpty { what.append("nothing chosen yet") }
        var route: [String] = []
        let away = c.place(of: policy, at: nil)
        switch away.kind {
        case .tunnel:
            route.append(e.tunnels.isEmpty ? "no tunnel chosen" : "through " + e.tunnels.map(model.tunnelName).joined(separator: ", then "))
            route.append(e.killSwitch == true ? "kill switch on" : "kill switch off")
        default:
            route.append(PlaceText.lowerFirst(PlaceText.describe(away, in: c)))
        }
        if c.mode == Mode.connected || away.kind == .via {
            for r in c.routers where policy.atRouters?[r.key] != nil {
                route.append("at \(RouterPage.title(r)): " + PlaceText.lowerFirst(PlaceText.describe(c.place(of: policy, at: r.key), in: c)))
            }
        }
        if e.leak.map({ !$0.isEmpty }) == true { route.append("leak protection") }
        if !c.folderOn(policy) && c.isOn(policy.id, in: model.shownProfile) { route.append("folder is off") }
        return what.joined(separator: " and ") + ", " + route.joined(separator: ", ")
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

/// The running apps, to add one by name or by process id.
struct ProcessPicker: View {
    @Environment(\.dismiss) private var dismiss
    let add: (String) -> Void
    @State private var search = ""

    private var running: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.executableURL != nil && $0.processIdentifier > 0 }
            .filter { app in
                let q = search.trimmingCharacters(in: .whitespaces)
                return q.isEmpty || (app.localizedName ?? "").localizedCaseInsensitiveContains(q)
                    || (app.executableURL?.lastPathComponent ?? "").localizedCaseInsensitiveContains(q)
            }
            .sorted { ($0.localizedName ?? "") .localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            List(running, id: \.processIdentifier) { app in
                HStack {
                    if let icon = app.icon {
                        Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                    }
                    VStack(alignment: .leading) {
                        Text(app.localizedName ?? app.executableURL?.lastPathComponent ?? "?")
                        Text("\(app.executableURL?.lastPathComponent ?? "") · process \(app.processIdentifier)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("By Name") {
                        add("name:" + (app.executableURL?.lastPathComponent ?? ""))
                        dismiss()
                    }
                    Button("By Process ID") {
                        add("pid:\(app.processIdentifier)")
                        dismiss()
                    }
                }
            }
            .searchable(text: $search, prompt: "Name")
            .navigationTitle("Running Apps")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .frame(minWidth: 520, minHeight: 440)
    }
}
