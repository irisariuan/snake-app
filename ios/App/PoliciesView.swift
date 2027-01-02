import SnakeMobile
import SwiftUI

struct PoliciesView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Draft?
    @State private var settings: SettingsTarget?
    /// The router whose policies a folder holds.
    @State private var following: RouterLink?
    @State private var making: Policy?
    @State private var asked: KeepHereQuestion?
    /// Policies to delete, while the question about them shows.
    @State private var deleting: [Policy] = []
    @State private var testing = false
    @State private var copying = false
    @State private var path: ShownPath?
    @State private var reviewing: MITMList?
    @State private var namingFolder = false
    @State private var folderName = ""
    @State private var showProfiles = false
    @State private var showLists = false
    @State private var showExtensions = false

    /// A policy open in the editor.
    struct Draft: Identifiable {
        var policy: Policy
        var isNew: Bool
        var tab: PolicyEditor.Tab = .rules
        var id: Int { policy.id }
    }

    /// The global settings (folder nil) or a folder's, open in a sheet.
    struct SettingsTarget: Identifiable {
        var folder: String
        var id: String { folder }
    }

    var body: some View {
        // Not a Group: an open sheet would go when what it shows changes.
        ZStack {
            if !model.ready {
                CoreMissing()
            } else {
                List {
                    // Interception is only this device's own.
                    if model.computer == nil, InterceptionNotices.any(model.config) {
                        Section {
                            InterceptionNotices(host: model, review: { reviewing = $0 }) {
                                editing = Draft(policy: $0, isNew: false, tab: .mitm)
                            }
                        }
                    }
                    Section {
                        ProfileSwitcher()
                        NavigationLink {
                            ProfilesView().environment(model)
                        } label: {
                            Text(model.config.profiles.isEmpty ? tr("Add a Profile") : tr("Manage Profiles"))
                        }
                        NavigationLink {
                            RuleListsView().environment(model)
                        } label: {
                            LabeledContent("Rule Lists", value: model.config.ruleLists.isEmpty ? tr("None") : "\(model.config.ruleLists.count)")
                        }
                        // They run on this device, and only here one can allow them.
                        if model.computer == nil {
                            NavigationLink {
                                ExtensionsView().environment(model)
                            } label: {
                                LabeledContent("Extensions", value: model.config.extensions.isEmpty ? tr("None") : "\(model.config.extensions.count)")
                            }
                        }
                    } footer: {
                        if !model.config.profiles.isEmpty {
                            Text("Each profile keeps its own on and off for every policy: switching profile switches the policies below. The numbers stay the order for all profiles.")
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
                        // folder and a folder's row moves the whole folder.
                        // Where a drop lands follows the shared rules
                        // (SnakeKit PolicyTree, the same on every platform).
                        let shown = model.config.listRows(closed: closedSet)
                        let rows = shown.map(\.row), tree = PolicyTree(model.config)
                        Section {
                            ForEach(Array(shown.enumerated()), id: \.element.row) { _, s in
                                listRow(s.row)
                                // Rows of one level line up: a policy's number
                                // starts where a folder's arrow of that level does.
                                .padding(.leading, CGFloat(s.depth) * 20)
                                .moveDisabled(tree.stays(s.row))
                                .contextMenu { moveMenu(s.row, stays: tree.stays(s.row)) }
                            }
                            .onMove { from, to in
                                guard let f = from.first else { return }
                                var c = model.config
                                guard c.listMove(from: f, to: to, closed: closedSet) else { return }
                                model.apply(c, what: movingText(rows[f]))
                            }
                        } footer: {
                            Text("Checked from the top: the first policy that matches a connection decides it. Tap Edit to move policies and folders; a folder moves with all in it. Dropped among a folder's rows, a row goes into that folder. To put one at the end of a folder, touch and hold it and choose Move To.")
                        }
                    }
                    Section {
                        Button("New Folder…", systemImage: "folder.badge.plus") {
                            folderName = ""
                            namingFolder = true
                        }
                    } footer: {
                        Text("A folder keeps policies together and switches them on and off together. Tap its name to change it.")
                    }
                }
            }
        }
        // What is kept between launches changes outside withAnimation.
        .animation(.default, value: closedFolders)
        .navigationTitle(model.title(tr("Policies")))
        .navigationDestination(isPresented: $showProfiles) { ProfilesView().environment(model) }
        .navigationDestination(isPresented: $showLists) { RuleListsView().environment(model) }
        .navigationDestination(isPresented: $showExtensions) { ExtensionsView().environment(model) }
        .reads(.settings, of: model)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if model.ready, !model.config.policies.isEmpty { EditButton() }
            }
            ToolbarItem {
                Menu("More", systemImage: "ellipsis") {
                    Button("Test a Connection", systemImage: "questionmark.circle") { testing = true }
                    Button("Copy from a Router", systemImage: "square.on.square") { copying = true }
                }
                .disabled(!model.ready)
            }
            ToolbarSpacer(.fixed)
            ToolbarItem(placement: .primaryAction) {
                Button("Add Policy", systemImage: "plus") { add() }
                    .disabled(!model.ready)
            }
        }
        .sheet(item: $editing) { draft in
            PolicyEditor(policy: draft.policy, isNew: draft.isNew, tab: draft.tab)
        }
        .sheet(item: $settings) { target in
            SettingsEditor(folder: target.folder)
        }
        .sheet(item: $following) { FollowSheet(host: model, router: $0).holdsNotices() }
        .makesOwn($making, host: model)
        .asksToKeepHere($asked, host: model)
        .confirmationDialog(deleting.count == 1 ? tr("Delete the policy “\(deleting[0].name)”?") : tr("Delete \(deleting.count) policies?"),
                            isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } }),
                            titleVisibility: .visible, presenting: deleting) { gone in
            Button("Delete", role: .destructive) { delete(gone) }
        } message: { _ in
            Text("Its connections then follow the next policy that matches, or go out directly.")
        }
        .sheet(isPresented: $testing) { TestSheet() }
        .sheet(item: $path) { model.pathSheet($0) }
        .reviewsMITMList($reviewing, host: model, sheet: { AnyView($0.holdsNotices()) })
        .sheet(isPresented: $copying) { CopySheet() }
        .alert("New Folder", isPresented: $namingFolder) {
            TextField("Name", text: $folderName)
            Button("Cancel", role: .cancel) {}
            Button("Add") { addFolder() }
        }
        .task {
            // SNAKE_OPEN=policy or mitm opens the first policy (for pictures).
            let open = ProcessInfo.processInfo.environment["SNAKE_OPEN"]
            if open == "profiles" || open == "profile" {
                try? await Task.sleep(for: .seconds(1.5))
                showProfiles = true
                return
            }
            if open == "lists" || open == "list" {
                try? await Task.sleep(for: .seconds(1.5))
                showLists = true
                return
            }
            if open?.hasPrefix("extensions") == true {
                try? await Task.sleep(for: .seconds(1.5))
                showExtensions = true
                return
            }
            if open == "path" { // the first policy's
                try? await Task.sleep(for: .seconds(1.5))
                path = model.config.policies.first.map { ShownPath($0) }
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
            guard open == "policy" || open == "mitm" else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if let first = model.config.policies.first {
                editing = Draft(policy: first, isNew: false, tab: open == "mitm" ? .mitm : .rules)
            }
        }
    }


    private func add() {
        editing = Draft(policy: model.config.newPolicy(intercepts: model.computer == nil && model.status?.knows("mitm_auto") == true), isNew: true)
    }

    private func delete(_ gone: [Policy]) {
        var c = model.config
        for p in gone { c.removePolicy(id: p.id) }
        model.apply(c, what: gone.count == 1 ? tr("Deleting “\(gone[0].name)”") : tr("Deleting \(gone.count) policies"))
    }

    @ViewBuilder
    private func listRow(_ row: PolicyListRow) -> some View {
        switch row {
        case .folder(let name):
            let router = model.config.followedRouter(of: name)
            FolderRow(name: name, detail: folderDetail(name), followed: router != nil,
                      isOpen: Binding(get: { !closedSet.contains(name) }, set: { setClosed(name, !$0) })) {
                if let router { following = router } else { settings = SettingsTarget(folder: name) }
            }
        case .policy(let id):
            if let i = model.config.policies.firstIndex(where: { $0.id == id }) {
                let policy = model.config.policies[i]
                PolicyRow(number: i + 1, policy: policy) { editing = Draft(policy: policy, isNew: false) }
                    // Not onDelete: its row is gone before the question is
                    // answered. No destructive role for the same reason.
                    .swipeActions(allowsFullSwipe: false) {
                        // The router's: it would come back.
                        if policy.from == nil {
                            Button("Delete", systemImage: "trash") { deleting = [policy] }.tint(.red)
                        }
                    }
            }
        }
    }

    /// "Move To" in a row's menu: to the end of a folder, or of the
    /// list. The drag in Edit mode cannot pick that place when it is
    /// also "after the folder" (iOS reports only the gap).
    @ViewBuilder
    private func moveMenu(_ row: PolicyListRow, stays: Bool) -> some View {
        if case .policy(let id) = row, let policy = model.config.policies.first(where: { $0.id == id }) {
            Button("Show Path", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { path = ShownPath(policy) }
            if model.canMakeOwn(policy) {
                Button("Make It Your Own…", systemImage: "square.and.pencil") { making = policy }
            }
        }
        // A router's policy stays in its folder.
        if !stays {
            Menu("Move To", systemImage: "folder") {
                Button("No Folder") { moveToEnd(row, of: nil) }
                ForEach(model.config.folders(for: row), id: \.self) { name in
                    Button(name) { moveToEnd(row, of: name) }
                }
            }
        }
        let item: SyncedItem? = switch row {
        case .policy(let id): model.config.policies.first { $0.id == id }?.synced
        case .folder(let name): .folder(name)
        }
        KeepHereButton(host: model, item: item, name: item.map(model.config.name) ?? "", asked: $asked)
        if case .policy(let id) = row, let policy = model.config.policies.first(where: { $0.id == id }), policy.from == nil {
            Button("Delete…", systemImage: "trash", role: .destructive) { deleting = [policy] }
        }
    }

    private func moveToEnd(_ row: PolicyListRow, of folder: String?) {
        var c = model.config
        guard c.move(row, toEndOf: folder) else { return }
        model.apply(c, what: movingText(row))
    }

    private func movingText(_ row: PolicyListRow) -> String {
        switch row {
        case .folder(let name): return tr("Moving the folder “\(name)”")
        case .policy(let id): return tr("Moving “\(model.config.policies.first { $0.id == id }?.name ?? "")”")
        }
    }

    /// Folders shown closed (only their row), kept between launches.
    @AppStorage private var closedFolders: String

    /// `computer`: the id of the one the page is about (nil: this device).
    init(of computer: String? = nil) {
        _closedFolders = AppStorage(wrappedValue: "", computer.map { "closedFolders-\($0)" } ?? "closedFolders")
    }

    private var closedSet: Set<String> {
        Set(closedFolders.split(separator: "\n").map(String.init))
    }

    private func setClosed(_ folder: String, _ closed: Bool) {
        var names = closedFolders.split(separator: "\n").map(String.init).filter { $0 != folder }
        if closed { names.append(folder) }
        closedFolders = names.joined(separator: "\n")
    }

    private func addFolder() {
        let name = folderName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        guard !model.config.folders.contains(where: { $0.name == name }) else {
            // Once the alert that asked for the name is gone: SwiftUI
            // shows no other one before.
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                model.say(tr("Could Not Save"), tr("There is a folder \"\(name)\" already."))
            }
            return
        }
        var c = model.config
        c.folders.append(Folder(name: name))
        model.apply(c, what: tr("Adding the folder “\(name)”"))
    }

    private func folderDetail(_ name: String) -> String {
        // Policies in it at any depth.
        let n = model.config.policies.filter { model.config.folder($0.folder, isIn: name) }.count
        let off = model.config.folders.first { $0.name == name }?.off == true
        return (n == 1 ? tr("1 policy") : tr("\(n) policies")) + (off ? tr(", off") : "")
            + (model.keepsHere(.folder(name)).map { " · " + $0 } ?? "")
    }
}

/// A folder's row in the policy list: opens or closes the folder, and
/// opens its settings, or what is followed for the folder of a router's
/// policies.
struct FolderRow: View {
    let name: String
    let detail: String
    let followed: Bool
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
                    // 44 points to touch, without moving what is around it.
                    .padding(12)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .padding(.horizontal, -12)
                    .padding(.vertical, -10)
            }
            .buttonStyle(.plain)
            .zIndex(1)
            .accessibilityLabel(isOpen ? tr("Close \(name)") : tr("Open \(name)"))
            Button(action: edit) {
                LabeledContent {
                    Text(detail)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).fontWeight(.semibold)
                            if followed { Text("Follows this router").font(.caption).foregroundStyle(.secondary) }
                        }
                    } icon: {
                        Image(systemName: followed ? "wifi.router" : "folder")
                    }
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
                    Text(policy.name.isEmpty ? tr("Unnamed") : policy.name)
                        .foregroundStyle(.primary)
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // The running profile's switch (no profile: the policy's own).
            Toggle(policy.name.isEmpty ? tr("Unnamed") : policy.name, isOn: Binding(get: { model.config.isOn(policy.id, in: model.shownProfile) },
                                       set: { model.setPolicy(policy, on: $0) }))
            .labelsHidden()
        }
    }

    /// What the policy covers, then how its connections go right now
    /// (PolicyWayText: the helper's phrases, the same on every app).
    private var summary: String {
        var idle = false
        var what = policy.allTraffic == true ? tr("All traffic") : PolicyRules.summary(PolicyRules.counted(policy))
        if policy.allTraffic != true, !policy.lists.isEmpty {
            let lists = policy.lists.count == 1 ? tr("1 rule list") : tr("\(policy.lists.count) rule lists")
            what = policy.domains.isEmpty && Hiss.mitmRules(policy) == 0 && policy.asns.isEmpty && policy.cidrs.isEmpty && policy.apps.isEmpty && policy.excludeApps.isEmpty
                ? lists.sentence : what + " · " + lists
        }
        if what.isEmpty { what = tr("Nothing chosen yet") }
        if model.computer == nil {
            // Of rules in version 2 only the apps beside them are known here.
            let phone = PhoneRules(Hiss.isHiss(policy.domains) ? PolicyRules.appsText(of: policy) : PolicyRules.text(of: policy))
            if !phone.limiting.isEmpty {
                idle = true
                what += tr(" (only for apps: does nothing on this \(deviceName))")
            } else if !phone.idle.isEmpty {
                what += tr(" (\(phone.idle.count) not supported on this \(deviceName))")
            }
        }
        if let from = policy.from { what = tr("From “\(model.config.routerName(from))”") + " · " + what }
        let tag = model.keepsHere(policy.synced).map { " · " + $0 } ?? ""
        // Nothing goes this way here, so it does not say that it is connected.
        guard !idle, let way = PolicyWayText.line(policy, config: model.config, status: model.status, profile: model.shownProfile) else { return what + tag }
        return what + " · " + way + tag
    }
}

struct TestSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Another computer tells which app a connection is of.
    @State private var program = ""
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
                    if model.computer != nil {
                        TextField("App", text: $program, prompt: Text("Path of the app’s program on \(model.here)"))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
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
        .holdsNotices()
        // An answer is about what was asked.
        .onChange(of: [program, name, address]) {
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
                    appPath: program.trimmingCharacters(in: .whitespaces),
                    name: name.trimmingCharacters(in: .whitespaces),
                    address: address.trimmingCharacters(in: .whitespaces))
                guard question == asked else { return }
                complaint = nil
                answer = v.describe(tunnelName: model.tunnelName)
            } catch {
                guard question == asked else { return }
                answer = nil
                complaint = model.reason(error)
            }
        }
    }
}
