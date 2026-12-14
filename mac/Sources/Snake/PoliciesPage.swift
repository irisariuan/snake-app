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
    /// The row being dragged, where it would land, and the row the drop
    /// line is drawn on (at its top or bottom edge).
    @State private var dragging: PolicyListRow?
    @State private var dropAt: PolicyDrop?
    @State private var dropLineY: CGFloat?
    /// Where each row is. Kept out of SwiftUI's state: rows move every
    /// frame while a folder opens, and redrawing the page for each of
    /// those moves made opening a folder slow.
    @State private var rowFrames = RowFrames()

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
                // One flat list, so a drag can take a policy past a folder
                // and a folder's header can move the whole folder. Our own
                // drop line shows where it lands: its indent is the level,
                // chosen by how far down the pointer is between two rows
                // (ClientConfig.dropTarget).
                let rows = model.config.policyRows(closed: closedSet)
                // A plain stack, not a List: a List keeps drags to itself
                // and draws its own drop line.
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element) { n, r in
                            if n > 0 { Divider().padding(.leading, 10) }
                            Group {
                                switch r {
                                case .folder(let folder):
                                    FolderHeader(name: folder,
                                                 count: model.config.policies.filter { model.config.folder($0.folder, isIn: folder) }.count,
                                                 isOpen: Binding(get: { !isClosed(folder) },
                                                                 set: { setClosed(folder, !$0) })) {
                                        editingFolder = FolderDraft(name: folder)
                                    }
                                    .contextMenu {
                                        Menu("Move to Folder") {
                                            Button("None") { setParent(of: folder, to: nil) }
                                            ForEach(model.config.folderOrder.filter { !model.config.folder($0, isIn: folder) }, id: \.self) { f in
                                                Button(f) { setParent(of: folder, to: f) }
                                            }
                                        }
                                        Button("Folder Settings…") { editingFolder = FolderDraft(name: folder) }
                                    }
                                    .accessibilityIdentifier("folder-row-" + folder)
                                case .policy(let id):
                                    if let i = model.config.policies.firstIndex(where: { $0.id == id }) {
                                        row(model.config.policies[i], number: i + 1)
                                            .accessibilityIdentifier("policy-row-\(id)")
                                    }
                                }
                            }
                            // Inside a folder: under its name, one step per level.
                            .padding(.leading, CGFloat(model.config.depth(of: r)) * Self.indent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { rowFrames.frames[r] = $0 }
                            .onDrag {
                                dragging = r
                                return NSItemProvider(object: String(describing: r) as NSString)
                            }
                            // Opening or closing a folder slides its rows in or out.
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .background(.background, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
                    .overlay(alignment: .topLeading) {
                        if let y = dropLineY, let at = dropAt {
                            DropLine()
                                .padding(.leading, 6 + CGFloat(at.depth) * Self.indent)
                                .padding(.trailing, 10)
                                .offset(y: y - 4)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(.bottom, 40)  // room to drop after the last row
                    .coordinateSpace(name: Self.space)
                    .onDrop(of: [.plainText], delegate: ListDrop(
                        update: { p in hover(at: p.y, rows: rows) },
                        exit: { dropAt = nil; dropLineY = nil },
                        perform: { finishDrop(rows: rows) },
                        active: { dragging != nil }))
                    .animation(.snappy(duration: 0.25), value: rows)
                    .padding()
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
        // Side by side with the row's switch, so a click on it is not held
        // back waiting for a possible second click.
        .simultaneousGesture(TapGesture(count: 2).onEnded { editing = Draft(policy: policy, isNew: false) })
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

    /// Closed folders, kept between launches (their names, one per line).
    @AppStorage("closedFolders") private var closedFolders = ""

    static let indent: CGFloat = 20

    static let space = "policyList"

    /// The pointer is `y` points down the list while dragging.
    private func hover(at y: CGFloat, rows: [PolicyListRow]) {
        guard let item = dragging, let first = rows.first, let last = rows.last else { return }
        let frame = { (r: PolicyListRow) in rowFrames.frames[r] ?? .zero }
        // The row under the pointer; above the first or below the last row: that row.
        // (Between two rows, on the divider: the upper one, so the line
        // does not jump.)
        let row = rows.last { frame($0).minY <= y } ?? first
        _ = last
        let f = frame(row)
        let fy = f.height > 0 ? Double((y - f.minY) / f.height) : 0.5
        let at = model.config.dropTarget(rows: rows, dragging: item, over: row, y: fy, closed: closedSet)
        // The line goes between the rows around the gap.
        let d = model.config.dropRows(rows, dragging: item)
        // The dragged row still shows where it was, so its own gap is
        // drawn at its top edge (just under the row above it).
        let from = rows.firstIndex(of: item) ?? 0
        let ownGap = rows[..<from].filter { d.contains($0) }.count
        let lineY: CGFloat
        if at.gap == ownGap { lineY = frame(item).minY }
        else if at.gap < d.count { lineY = frame(d[at.gap]).minY }
        else { lineY = frame(d.last ?? last).maxY }
        if at != dropAt { dropAt = at }
        if dropLineY != lineY { dropLineY = lineY }
    }

    private func finishDrop(rows: [PolicyListRow]) -> Bool {
        defer { dragging = nil; dropAt = nil; dropLineY = nil }
        guard let item = dragging, let at = dropAt else { return false }
        var c = model.config
        c.drop(item, rows: rows, at: at, closed: closedSet)
        // SNAKE_TEST_MOVES=<file>: a log of the drops, for trying it by hand.
        if let log = ProcessInfo.processInfo.environment["SNAKE_TEST_MOVES"] {
            let shown = c.policyRows().map { r -> String in
                let inside = c.parent(of: r).map { "@" + $0 } ?? ""
                switch r {
                case .folder(let n): return "[\(n)]" + inside
                case .policy(let id): return String(id) + inside
                }
            }
            let line = "drop \(item) gap \(at.gap) level \(at.depth): \(shown.joined(separator: " "))\n"
            if let h = FileHandle(forWritingAtPath: log) ?? {
                FileManager.default.createFile(atPath: log, contents: nil)
                return FileHandle(forWritingAtPath: log)
            }() {
                h.seekToEndOfFile()
                h.write(Data(line.utf8))
                try? h.close()
            }
        }
        if c != model.config { model.apply(c) }
        return true
    }

    private var closedSet: Set<String> {
        Set(closedFolders.split(separator: "\n").map(String.init))
    }

    private func isClosed(_ folder: String?) -> Bool {
        guard let folder else { return false }
        return closedFolders.split(separator: "\n").contains { $0 == folder }
    }

    private func setClosed(_ folder: String, _ closed: Bool) {
        var names = closedFolders.split(separator: "\n").map(String.init).filter { $0 != folder }
        if closed { names.append(folder) }
        withAnimation(.snappy(duration: 0.2)) { closedFolders = names.joined(separator: "\n") }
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

    private func setParent(of folder: String, to parent: String?) {
        var c = model.config
        c.setParent(of: folder, to: parent)
        if c != model.config { model.apply(c) }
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
    var count = 0
    @Binding var isOpen: Bool
    let openSettings: () -> Void
    @State private var pressed = false

    var body: some View {
        HStack {
            // A disclosure triangle: points to the name when closed, down
            // when open (HIG Disclosure controls). It acts on mouse down,
            // so the row's drag never holds the click back.
            Image(systemName: "chevron.right")
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
                .highPriorityGesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !pressed { pressed = true; isOpen.toggle() }
                    }
                    .onEnded { _ in pressed = false })
                .accessibilityElement()
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(isOpen ? "Close \(name)" : "Open \(name)")
                .accessibilityAction { isOpen.toggle() }
            // The rest of the header (not the arrow): a double-click opens
            // or closes it. The arrow itself answers a single click at once.
            HStack {
                Label(name, systemImage: isOpen ? "folder" : "folder.fill")
                if !isOpen {
                    Text(count == 1 ? "1 policy" : "\(count) policies")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { isOpen.toggle() }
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

/// The blue line that shows where a dragged row lands. The ring at its
/// start sits at the level the row will take.
private struct DropLine: View {
    var body: some View {
        HStack(spacing: 0) {
            Circle()
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .frame(width: 8, height: 8)
            Rectangle()
                .fill(Color.accentColor)
                .frame(height: 2)
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

/// Passes a drag over the policy list to the page.
private struct ListDrop: DropDelegate {
    var update: (CGPoint) -> Void
    var exit: () -> Void
    var perform: () -> Bool
    var active: () -> Bool

    func validateDrop(info: DropInfo) -> Bool { active() }
    func dropEntered(info: DropInfo) { update(info.location) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info.location)
        return DropProposal(operation: .move)
    }
    func dropExited(info: DropInfo) { exit() }
    func performDrop(info: DropInfo) -> Bool { perform() }
}

/// Row frames of the policy list, read only while dragging.
final class RowFrames {
    var frames: [PolicyListRow: CGRect] = [:]
}
