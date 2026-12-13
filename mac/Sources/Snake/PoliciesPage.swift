import AppKit
import SnakeKit
import SwiftUI
import UniformTypeIdentifiers

struct PoliciesPage: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Draft?
    @State private var testing = false
    @State private var shownForTest = false
    @State private var encryptedDNS = false
    @State private var editingFolder: FolderDraft?
    @State private var copying = false
    @State private var newFolder = false
    @State private var folderName = ""

    /// The global settings (name nil) or a folder open in the settings editor.
    struct FolderDraft: Identifiable {
        var name: String?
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
                    Button("Encrypted DNS…") { encryptedDNS = true }
                }
            } else {
                List {
                    ForEach(blocks) { block in
                        Section {
                            ForEach(block.items) { item in
                                row(item.policy, number: item.index + 1)
                            }
                            .onMove { from, to in move(in: block, from: from, to: to) }
                        } header: {
                            if let folder = block.folder {
                                FolderHeader(name: folder) { editingFolder = FolderDraft(name: folder) }
                            }
                        }
                    }
                    Section("All Apps") {
                        Button { editingFolder = FolderDraft(name: nil) } label: {
                            LabeledContent {
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            } label: {
                                Text("Global Settings")
                                Text("Tunnels, kill switch and leak protection that folders and policies inherit.")
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button { encryptedDNS = true } label: {
                            LabeledContent {
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            } label: {
                                Text("Encrypted DNS")
                                Text(EncryptedDNS.summary(model.config))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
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
        .sheet(item: $editingFolder) { draft in SettingsEditor(folder: draft.name) }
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
        .sheet(isPresented: $encryptedDNS) { EncryptedDNSSheet() }
        .onChange(of: model.config.policies, initial: true) {
            // SNAKE_TEST_EDIT=dns opens the encrypted DNS sheet (for pictures).
            if ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "dns", !shownForTest {
                shownForTest = true
                encryptedDNS = true
            }
            // SNAKE_TEST_EDIT=policy opens the first policy's editor, on the
            // tab SNAKE_TEST_TAB names (apps, away, routers, others, leak), for
            // pictures; =global the global settings.
            let env = ProcessInfo.processInfo.environment
            if env["SNAKE_TEST_EDIT"] == "policy", editing == nil, !shownForTest,
               let first = model.config.policies.first {
                shownForTest = true
                let tabs: [String: PolicyEditor.Tab] = ["apps": .apps, "away": .away, "routers": .routers, "others": .others, "leak": .leak]
                editing = Draft(policy: first, isNew: false, tab: tabs[env["SNAKE_TEST_TAB"] ?? ""] ?? .rules)
            }
            if env["SNAKE_TEST_EDIT"] == "global", !shownForTest {
                shownForTest = true
                editingFolder = FolderDraft(name: nil)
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

/// A folder's header in the policy list: its name, an on/off switch for
/// all of its policies, and its settings.
struct FolderHeader: View {
    @Environment(AppModel.self) private var model
    let name: String
    let openSettings: () -> Void

    var body: some View {
        HStack {
            Label(name, systemImage: "folder")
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

/// The rules as the router's web editor shows them: line numbers, a
/// colour per kind of rule, and problems marked.
struct RulesPreview: View {
    let lines: [PolicyRules.Line]

    var body: some View {
        let shown = lines.filter { $0.kind != .blank }
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(shown, id: \.number) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: "\(line.number)")
                            .foregroundStyle(.tertiary)
                            .frame(width: 26, alignment: .trailing)
                        Text(verbatim: label(line.kind))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(color(line))
                            .frame(width: 70, alignment: .leading)
                        Text(verbatim: line.kind == .comment ? line.text.trimmingCharacters(in: .whitespaces) : line.value)
                            .foregroundStyle(line.kind == .comment ? .secondary : .primary)
                        if let problem = line.problem {
                            Label(problem, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                    .font(.callout.monospaced())
                }
            }
            .textSelection(.enabled)
        }
    }

    private func label(_ k: PolicyRules.Kind) -> String {
        switch k {
        case .app: return "app"
        case .leftOut: return "left out"
        case .site: return "site"
        case .asn: return "network"
        case .address: return "address"
        case .comment: return "comment"
        case .blank: return ""
        }
    }

    private func color(_ l: PolicyRules.Line) -> Color {
        if l.problem != nil { return .red }
        switch l.kind {
        case .app: return .purple
        case .leftOut: return .orange
        case .site: return .green
        case .asn, .address: return .blue
        default: return .secondary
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

/// The device-wide switches of encrypted DNS, as the router's settings.
struct EncryptedDNSSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var dot = EncryptedDNS.Mode.policy
    @State private var doh = EncryptedDNS.Mode.policy
    @State private var canary = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    picker("DNS over TLS", $dot)
                    picker("Known DNS over HTTPS", $doh)
                } footer: {
                    Text("Blocked, apps fall back to plain DNS, which Snake answers itself, through the tunnel a name's policy picks. \"Set by Each Policy\" uses the Leak Protection of the policy that covers the app. Plain DNS to any server, over UDP or TCP, is always answered by Snake.")
                }
                Section {
                    Toggle("Ask Firefox and iCloud Private Relay to Use Plain DNS", isOn: $canary)
                } footer: {
                    Text("Answers \(EncryptedDNS.canaryNames.joined(separator: ", ")) with \"no such name\", which turns Firefox's own DNS over HTTPS and iCloud Private Relay off on this Mac.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Encrypted DNS")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var c = model.config
                        c.dotMode = dot
                        c.dohMode = doh
                        c.canaryOn = canary
                        model.apply(c)
                        dismiss()
                    }
                }
            }
        }
        .frame(width: 480)
        .onAppear {
            dot = model.config.dotMode
            doh = model.config.dohMode
            canary = model.config.canaryOn
        }
    }

    private func picker(_ title: String, _ value: Binding<EncryptedDNS.Mode>) -> some View {
        Picker(title, selection: value) {
            Text("Set by Each Policy").tag(EncryptedDNS.Mode.policy)
            Text("Block for All Apps").tag(EncryptedDNS.Mode.always)
            Text("Allow for All Apps").tag(EncryptedDNS.Mode.never)
        }
    }
}
