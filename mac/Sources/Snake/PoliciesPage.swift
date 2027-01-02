import AppKit
import SnakeKit
import SwiftUI

struct PoliciesPage: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Draft?
    @State private var testing = false
    @State private var shownForTest = false
    @State private var editingFolder: FolderDraft?
    /// The router whose policies a folder holds.
    @State private var following: RouterLink?
    @State private var making: Policy?
    @State private var asked: KeepHereQuestion?
    /// The policy to delete, while the question about it shows.
    @State private var deleting: Policy?
    @State private var copying = false
    @State private var path: ShownPath?
    @State private var reviewing: MITMList?
    @State private var newFolder = false
    @State private var folderName = ""
    /// A folder open in its editor.
    struct FolderDraft: Identifiable {
        var name: String
        /// What was typed before a refused save.
        var typed: Folder? = nil
        var id: String { name }
    }

    /// A policy open in the editor.
    struct Draft: Identifiable {
        var policy: Policy
        var isNew: Bool
        var before: Int?
        var tab: PolicyEditor.Tab = .rules
        var way: PolicyExits?
        var version: RulesVersion?
        /// It comes back from a refused save.
        var refused = false
        var id: Int { policy.id }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Interception is only this Mac's own.
            if model.status != nil, model.computer == nil, InterceptionNotices.any(model.config) {
                VStack(alignment: .leading, spacing: 10) {
                    InterceptionNotices(host: model, review: { reviewing = $0 }) { editing = Draft(policy: $0, isNew: false, tab: .mitm) }
                }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                Divider()
            }
            page
        }
        .navigationTitle(model.title(.policies))
        // Whose switches the list shows: the running profile's.
        .navigationSubtitle(model.shownProfile.flatMap { id in model.config.profiles.first { $0.id == id } }
            .map { tr("Switches of “\($0.name)”") } ?? "")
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
        .sheet(item: $following) { FollowSheet(host: model, router: $0) }
        .makesOwn($making, host: model)
        .confirmationDialog("Delete the policy “\(deleting?.name ?? "")”?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { gone in
            Button("Delete", role: .destructive) {
                var c = model.config
                c.removePolicy(id: gone.id)
                c.groupFolders()
                model.apply(c)
            }
        } message: { _ in
            Text("Its connections then follow the next policy that matches, or go out directly.")
        }
        .sheet(isPresented: $copying) { CopySheet() }
        .alert("New Folder", isPresented: $newFolder) {
            TextField("Name", text: $folderName)
            Button("Cancel", role: .cancel) { folderName = "" }
            Button("Add") { addFolder() }
        } message: {
            Text("Folders keep their policies together in the list, and switch them on and off together.")
        }
        .sheet(item: $editing) { draft in
            PolicyEditor(policy: draft.policy, isNew: draft.isNew, before: draft.before, tab: draft.tab, way: draft.way, version: draft.version, refused: draft.refused)
        }
        .sheet(isPresented: $testing) { TestSheet() }
        .sheet(item: $path) { model.pathSheet($0) }
        .reviewsMITMList($reviewing, host: model)
        .onChange(of: model.reopen, initial: true) {
            // "Edit Again" after a refused save: open the editor with what was typed.
            switch model.reopen?.draft {
            case .policy(let p, let isNew, let way, let before, let version):
                editing = Draft(policy: p, isNew: isNew, before: before, way: way, version: version, refused: true)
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
            // SNAKE_TEST_EDIT=policies-path shows the first policy's path.
            if ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "policies-path", path == nil, !shownForTest,
               let first = model.config.policies.first {
                shownForTest = true
                path = ShownPath(first)
            }
            // SNAKE_TEST_EDIT=policy opens the first policy's editor, on the
            // tab SNAKE_TEST_TAB names (mitm), for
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
                let tabs: [String: PolicyEditor.Tab] = ["mitm": .mitm]
                editing = Draft(policy: first, isNew: false, tab: tabs[env["SNAKE_TEST_TAB"] ?? ""] ?? .rules)
            }
        }
    }

    private var page: some View {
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
                    showPath: { path = ShownPath($0) },
                    deletePolicy: { deleting = $0 },
                    editFolder: { name in
                        if let router = model.config.followedRouter(of: name) { following = router } else { editingFolder = FolderDraft(name: name) }
                    },
                    makeOwn: model.status?.knows("follow_own") == true ? { making = $0 } : nil,
                    folderNote: { model.keepsHere(.folder($0)) },
                    keepHere: { item in
                        guard let item, let title = model.keepHereTitle(item) else { return nil }
                        return (title, { asked = model.keepHere(item, name: model.config.name(of: item)) })
                    })
                .asksToKeepHere($asked, host: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func add() {
        editing = Draft(policy: model.config.newPolicy(intercepts: model.computer == nil && model.status?.knows("mitm_auto") == true), isNew: true)
    }

    /// Closed folders, kept between launches (their names, one per line).
    @AppStorage private var closedFolders: String

    /// `computer`: the id of the one the page is about (nil: this Mac).
    init(of computer: String? = nil) {
        _closedFolders = AppStorage(wrappedValue: "", computer.map { "closedFolders-\($0)" } ?? "closedFolders")
    }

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
        guard !name.isEmpty else { return }
        guard !model.config.folders.contains(where: { $0.name == name }) else {
            // Once the alert that asked for the name is gone: SwiftUI
            // shows no other one before.
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                model.tell(tr("There is a folder \"\(name)\" already."))
            }
            return
        }
        var c = model.config
        c.folders.append(Folder(name: name))
        model.apply(c)
    }
}

/// The line under a policy's name in the list: what it covers, then how
/// its connections go right now (PolicyWayText, the phrases every app
/// shares).
@MainActor
enum PolicySummary {
    static func text(_ policy: Policy, model: AppModel) -> String {
        var what: [String] = []
        if policy.allTraffic == true {
            what.append(policy.apps.isEmpty ? tr("all traffic") : tr("all traffic of ") + (policy.apps.count == 1 ? tr("1 app") : tr("\(policy.apps.count) apps")))
        } else if !policy.apps.isEmpty {
            what.append(policy.apps.count == 1 ? tr("1 app") : tr("\(policy.apps.count) apps"))
        }
        let hiss = Hiss.isHiss(policy.domains) || Hiss.isHiss(policy.mitm)
        let places = Hiss.places(policy.domains) + Hiss.mitmRules(policy) + policy.cidrs.count + policy.asns.count
        if places > 0 { what.append(hiss ? places == 1 ? tr("1 rule") : tr("\(places) rules") : places == 1 ? tr("1 site or address") : tr("\(places) sites or addresses")) }
        if !policy.lists.isEmpty { what.append(policy.lists.count == 1 ? tr("1 rule list") : tr("\(policy.lists.count) rule lists")) }
        if what.isEmpty { what.append(tr("nothing chosen yet")) }
        var line = what.joined(separator: tr(" and "))
        line = line.prefix(1).uppercased() + line.dropFirst()
        if let from = policy.from { line = tr("From “\(model.config.routerName(from))”") + " · " + line }
        let tag = model.keepsHere(policy.synced).map { " · " + $0 } ?? ""
        guard let way = PolicyWayText.line(policy, config: model.config, status: model.status, profile: model.shownProfile) else { return line + tag }
        return line + " · " + way + tag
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
    /// Counts the questions: only the newest one's answer is shown.
    @State private var asked = 0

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
        // An answer is about what was asked.
        .onChange(of: [app, name, address]) {
            asked += 1
            (answer, complaint) = (nil, nil)
        }
    }

    private func run() {
        asked += 1
        let question = asked
        Task {
            do {
                let v = try await model.helper.test(
                    appPath: app.trimmingCharacters(in: .whitespaces),
                    name: name.trimmingCharacters(in: .whitespaces),
                    address: address.trimmingCharacters(in: .whitespaces))
                guard question == asked else { return }
                complaint = nil
                answer = v.describe(tunnelName: model.tunnelName)
            } catch {
                guard question == asked else { return }
                answer = nil
                complaint = error.localizedDescription
            }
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
