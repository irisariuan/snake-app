import AppKit
import SnakeKit
import SwiftUI
import UniformTypeIdentifiers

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

    /// A run of policies in the list: one folder's, or ones in no folder.
    struct Item: Identifiable {
        var index: Int
        var policy: Policy
        var id: Int { policy.id }
    }

    struct Block: Identifiable {
        var folder: String?
        var items: [Item]
        var id: String { (folder ?? "") + "#" + String(items.first?.index ?? -1) }
    }

    /// The list cut into folders, in order; the numbers count through the whole list.
    private var blocks: [Block] {
        var out: [Block] = []
        for (i, p) in model.config.policies.enumerated() {
            let f = p.folder?.isEmpty == false ? p.folder : nil
            if let last = out.last, last.folder == f {
                out[out.count - 1].items.append(Item(index: i, policy: p))
            } else {
                out.append(Block(folder: f, items: [Item(index: i, policy: p)]))
            }
        }
        // Empty folders show too, at the end.
        let shown = Set(out.compactMap(\.folder))
        for f in model.config.folders where !shown.contains(f.name) {
            out.append(Block(folder: f.name, items: []))
        }
        return out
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
                List {
                    ForEach(blocks) { block in
                        Section {
                            // A closed folder shows only its header.
                            ForEach(isClosed(block.folder) ? [] : block.items) { item in
                                row(item.policy, number: item.index + 1)
                                    // Dragged into another block (past a
                                    // folder): onInsert there.
                                    .itemProvider { NSItemProvider(object: PolicyDrag.text(item.policy.id) as NSString) }
                            }
                            .onMove { from, to in move(in: block, from: from, to: to) }
                            .onInsert(of: [.plainText]) { at, providers in insert(providers, into: block, at: at) }
                        } header: {
                            if let folder = block.folder {
                                FolderHeader(name: folder, count: block.items.count,
                                             isOpen: Binding(get: { !isClosed(folder) },
                                                             set: { setClosed(folder, !$0) })) {
                                    editingFolder = FolderDraft(name: folder)
                                } drop: { id in
                                    // Dropped on the header: last in the folder.
                                    var c = model.config
                                    c.movePolicy(id, folder: folder, after: block.items.last?.policy.id)
                                    model.apply(c)
                                }
                            }
                        }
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

    private func row(_ policy: Policy, number: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // As wide as the longest number in the list, so numbers line
            // up without empty space in front of them.
            Text(verbatim: String(repeating: "0", count: String(model.config.policies.count).count))
                .monospacedDigit()
                .hidden()
                .overlay(alignment: .trailing) {
                    Text(verbatim: "\(number)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            PolicyRow(policy: policy) { on in
                var c = model.config
                if let i = c.policies.firstIndex(where: { $0.id == policy.id }) {
                    c.policies[i].enabled = on
                    model.apply(c)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { editing = Draft(policy: policy, isNew: false) }
        .contextMenu {
            Button("Edit…") { editing = Draft(policy: policy, isNew: false) }
            Menu("Move to Folder") {
                Button("None") { setFolder(nil, of: policy.id) }
                ForEach(model.config.folderOrder, id: \.self) { f in
                    Button(f) { setFolder(f, of: policy.id) }
                }
            }
            Button("Delete", role: .destructive) {
                var c = model.config
                c.policies.removeAll { $0.id == policy.id }
                model.apply(c)
            }
        }
    }

    /// Moves within one block; the numbers (the order that decides) follow.
    private func move(in block: Block, from: IndexSet, to: Int) {
        guard let last = block.items.last else { return }
        let global = IndexSet(from.map { block.items[$0].index })
        let target = to < block.items.count ? block.items[to].index : last.index + 1
        var c = model.config
        c.policies.move(fromOffsets: global, toOffset: target)
        model.apply(c)
    }

    /// A policy dragged in from another block (another folder, or none):
    /// it joins this block's folder at the place it was dropped.
    private func insert(_ providers: [NSItemProvider], into block: Block, at: Int) {
        let model = model
        for provider in providers.prefix(1) {
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let text = object as? NSString, let id = PolicyDrag.id(text as String) else { return }
                Task { @MainActor in
                    let others = block.items.filter { $0.policy.id != id }
                    let before = at < block.items.count ? block.items[at].policy.id : nil
                    var c = model.config
                    c.movePolicy(id, folder: block.folder,
                                 before: before == id ? nil : before, after: others.last?.policy.id)
                    model.apply(c)
                }
            }
        }
    }

    /// Closed folders, kept between launches (their names, one per line).
    @AppStorage("closedFolders") private var closedFolders = ""

    private func isClosed(_ folder: String?) -> Bool {
        guard let folder else { return false }
        return closedFolders.split(separator: "\n").contains { $0 == folder }
    }

    private func setClosed(_ folder: String, _ closed: Bool) {
        var names = closedFolders.split(separator: "\n").map(String.init).filter { $0 != folder }
        if closed { names.append(folder) }
        withAnimation { closedFolders = names.joined(separator: "\n") }
    }

    private func setFolder(_ folder: String?, of id: Int) {
        var c = model.config
        guard let i = c.policies.firstIndex(where: { $0.id == id }) else { return }
        var p = c.policies.remove(at: i)
        p.folder = folder
        // Into a folder: at the end of its block, so the folder stays together.
        if let folder, let end = c.policies.lastIndex(where: { $0.folder == folder }) {
            c.policies.insert(p, at: end + 1)
        } else {
            c.policies.insert(p, at: min(i, c.policies.count))
        }
        if let folder, !c.folders.contains(where: { $0.name == folder }) {
            c.folders.append(Folder(name: folder))
        }
        c.groupFolders()
        model.apply(c)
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

/// A dragged policy as text: marked, so plain text dragged in from
/// another app ("5") does not move a policy.
enum PolicyDrag {
    static let prefix = "snake-policy:"
    static func text(_ id: Int) -> String { prefix + String(id) }
    static func id(_ text: String) -> Int? {
        text.hasPrefix(prefix) ? Int(text.dropFirst(prefix.count)) : nil
    }
}

/// A folder's header in the policy list: its name, an on/off switch for
/// all of its policies, and its settings.
struct FolderHeader: View {
    @Environment(AppModel.self) private var model
    let name: String
    var count = 0
    @Binding var isOpen: Bool
    let openSettings: () -> Void
    /// A policy (its id) dropped on the header.
    var drop: (Int) -> Void = { _ in }

    var body: some View {
        HStack {
            // A disclosure triangle: points to the name when closed, down
            // when open (HIG Disclosure controls).
            Button {
                isOpen.toggle()
            } label: {
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 12)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isOpen ? "Close \(name)" : "Open \(name)")
            Label(name, systemImage: isOpen ? "folder" : "folder.fill")
            if !isOpen {
                Text(count == 1 ? "1 policy" : "\(count) policies")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("On", isOn: Binding(
                get: { !(model.config.folders.first { $0.name == name }?.off ?? false) },
                set: { on in
                    var c = model.config
                    if let i = c.folders.firstIndex(where: { $0.name == name }) {
                        c.folders[i].off = on ? nil : true
                    } else {
                        var f = Folder(name: name)
                        f.off = on ? nil : true
                        c.folders.append(f)
                    }
                    model.apply(c)
                }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
            Button("Folder Settings", systemImage: "slider.horizontal.3", action: openSettings)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { isOpen.toggle() }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first.flatMap(PolicyDrag.id) else { return false }
            drop(id)
            return true
        }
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
        if !e.enabled && policy.enabled { route.append("folder is off") }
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
