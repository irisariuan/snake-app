#if canImport(SwiftUI)
import SwiftUI
import UniformTypeIdentifiers

// The Extensions page, the same on the Mac and the iPhone (Extensions.swift).

/// The app's model, as far as the page needs it.
@MainActor
public protocol ExtensionHost: FollowHost {
    /// What an editor starts from, and whether that changed meanwhile.
    func editorBase() -> ClientConfig
    func changedElsewhere(_ base: inout ClientConfig?, _ part: (ClientConfig) -> ClientConfig) -> String?
    /// Saves the settings with this extension. A refusal offers to edit it again.
    func save(_ new: ClientConfig, extension draft: ExtensionDraft, base: ClientConfig?)
}

/// The helper's words, as a sentence.
private func words(_ text: String) -> String {
    let said = said(text)
    return said.prefix(1).uppercased() + said.dropFirst()
}

public struct ExtensionsForm: View {
    @Environment(\.seenWindow) private var seen
    private let host: any ExtensionHost
    @Binding private var editing: ExtensionDraft?
    @State private var state = ExtensionsState()
    @State private var asked: AskedExtension?
    @State private var logOf: AskedExtension?
    @State private var storageOf: AskedExtension?
    @State private var deleting: String?
    @State private var asksHere: KeepHereQuestion?
    @State private var refused: String?
    @State private var shownForTest = false

    public init(host: any ExtensionHost, editing: Binding<ExtensionDraft?>) {
        self.host = host
        _editing = editing
    }

    private var known: Bool { host.status?.knows("extensions") ?? true }
    private var watchable: Bool { host.status?.knows("extensions_watch") ?? false }

    public var body: some View {
        Form {
            Section {
                if !known {
                    Text(DemoHelper.noExtensions).foregroundStyle(.secondary)
                } else if host.config.extensions.isEmpty {
                    Text("An extension is a small script in JavaScript that you write. A rule asks it whether a policy takes a connection, or lets it change the requests, answers and WebSocket messages of a site. It can also run by itself every few minutes.")
                        .foregroundStyle(.secondary)
                }
                ForEach(host.config.extensions, id: \.name) { row($0) }
                Button("New Extension…") { editing = ExtensionDraft(ExtensionCode(name: "", code: ExtensionDraft.start)) }
                    .disabled(!known || host.status == nil)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let problem = state.problem, known, host.status != nil {
                        Label(words(problem), systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                    if let refused { Label(refused, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                    Text("Use one with the rule extension:NAME in a policy, or with extension:example.com;run:NAME in its MITM tab. An extension has no access to files. What else it needs, such as a storage or the network, its code asks for, and you switch each on by itself. It runs only after you have allowed its code on this device, and again after each change.")
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $asked) { ExtensionQuestion(name: $0.id, allowed: $0.allowed, watchable: watchable, state: state, helper: host.helper) }
        .background {
            // Two sheets on one view: only the last would open. Not on a row
            // either: one that is scrolled away opens nothing.
            Color.clear.sheet(item: $logOf) { ExtensionLog(name: $0.id, helper: host.helper) }
            Color.clear.sheet(item: $storageOf) { ExtensionStorages(name: $0.id, helper: host.helper) }
            Color.clear.sheet(item: $editing) { ExtensionEditor(host: host, draft: $0) }
        }
        .confirmationDialog("Delete the extension “\(deleting ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { name in
            Button("Delete", role: .destructive) { delete(name) }
            Button("Cancel", role: .cancel) {}
        } message: { name in
            if let p = host.config.policies(usingExtension: name).first {
                Text("The policy “\(p.name)” asks it. Its rule then gets no answer.")
            }
        }
        .asksToKeepHere($asksHere, host: host)
        .task {
            while !Task.isCancelled {
                if known, host.status != nil { await state.read(host.helper) }
                openForTest()
                await seen.pause(.seconds(2))
            }
        }
    }

    /// SNAKE_TEST_EDIT (Mac) or SNAKE_OPEN (iPhone) = extensions-… opens a
    /// sheet, for pictures.
    private func openForTest() {
        let env = ProcessInfo.processInfo.environment
        guard !shownForTest, let what = env["SNAKE_TEST_EDIT"] ?? env["SNAKE_OPEN"], what.hasPrefix("extensions-"), let first = host.config.extensions.first,
              let waiting = state.list.first(where: { !$0.allowed }) else { return }
        shownForTest = true
        switch what {
        case "extensions-edit", "extensions-try": editing = ExtensionDraft(first, old: first.name)
        case "extensions-allow": asked = AskedExtension(id: waiting.name)
        case "extensions-permissions":
            if let x = state.list.first(where: { $0.wishes.contains(where: \.hasSwitch) }) { asked = AskedExtension(id: x.name, allowed: x.allowed) }
        case "extensions-storage": storageOf = state.list.first(where: \.hasStorage).map { AskedExtension(id: $0.name) }
        default: break
        }
    }

    @ViewBuilder private func row(_ x: ExtensionCode) -> some View {
        let info = state.info(x.name)
        // Saved here, and not at the helper yet.
        let current = info?.code == x.code ? info : nil
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button { open(x, current) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: x.name).foregroundStyle(.primary)
                        if let from = x.from {
                            Text("From the router “\(host.config.routerName(from))”: it can be changed on the router only.").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(detail(x, current)).font(.caption).foregroundStyle(current?.paused == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                        if current?.allowed == true, let why = current?.problem {
                            Text(words(why).escapingControls).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Menu("More", systemImage: "ellipsis.circle") { actions(x, current) }
                    .labelStyle(.iconOnly)
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
            }
            if let current, current.closed == true {
                Label("It could know more by now than you were told, so it reaches no site and changes no page. Look at its permissions again.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
                Button("Permissions…") { asked = AskedExtension(id: x.name, allowed: true) }
                    .buttonStyle(.borderless)
            } else if let current, !current.allowed {
                Button("Look at the Code and Allow It…") { asked = AskedExtension(id: x.name) }
                    .buttonStyle(.borderless)
            }
        }
        .contextMenu { actions(x, current) }
    }

    @ViewBuilder private func actions(_ x: ExtensionCode, _ info: ExtensionInfo?) -> some View {
        if x.from == nil {
            Button("Edit…") { open(x, info) }
        } else if info != nil {
            Button("Look at the Code…") { open(x, info) }
        }
        if let info, info.allowed, watchable || info.wishes.contains(where: \.hasSwitch) {
            Button("Permissions…") { asked = AskedExtension(id: x.name, allowed: true) }
        }
        if info?.hasStorage == true { Button("Storage…") { storageOf = AskedExtension(id: x.name) } }
        Button("Log…") { logOf = AskedExtension(id: x.name) }
        if info?.allowed == true {
            Button("Do Not Allow Any More") { stop(x.name) }
        } else if info != nil {
            Button("Allow…") { asked = AskedExtension(id: x.name) }
        }
        KeepHereButton(host: host, item: x.synced, name: x.name, asked: $asksHere)
        if x.from == nil {
            Divider()
            Button("Delete…", role: .destructive) { deleting = x.name }
        }
    }

    /// A router's is only looked at, once the helper has it.
    private func open(_ x: ExtensionCode, _ info: ExtensionInfo?) {
        if x.from == nil {
            editing = ExtensionDraft(x, old: x.name)
        } else if let info {
            asked = AskedExtension(id: x.name, allowed: info.allowed)
        }
    }

    private func detail(_ x: ExtensionCode, _ info: ExtensionInfo?) -> String {
        var parts: [String] = []
        if let info {
            if !info.allowed {
                parts.append(info.before == nil ? tr("Does not run: you have not allowed it here yet") : tr("Does not run: its code changed since you allowed it"))
            } else if info.paused != nil {
                parts.append(tr("Paused: it failed several times"))
            } else if info.watch == true {
                parts.append(tr("Only watches: its log says what it would do"))
            } else {
                parts.append(tr("Allowed"))
            }
        }
        let users = host.config.policies(usingExtension: x.name)
        switch users.count {
        case 0: parts.append(tr("no policy uses it"))
        case 1: parts.append(tr("used by “\(users[0].name)”"))
        default: parts.append(tr("used by \(users.count) policies"))
        }
        if let tag = host.keepsHere(x.synced) { parts.append(tag) }
        return parts.joined(separator: " · ")
    }

    private func stop(_ name: String) {
        refused = nil
        Task { refused = await state.allow(name, code: nil, host.helper).map(words) }
    }

    private func delete(_ name: String) {
        host.change(tr("Deleting the extension “\(name)”")) { c in
            c.extensions.removeAll { $0.name.extensionKey == name.extensionKey }
        }
    }
}

private struct AskedExtension: Identifiable {
    let id: String
    var allowed = false
}

/// Lines of code or of a message. Nothing is cut: long ones go on below.
struct ShownLines: View {
    let lines: [ShownLine]

    var body: some View {
        ForEach(Array(ShownLine.pieces(lines).enumerated()), id: \.offset) { _, l in
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: l.number.map(String.init) ?? "")
                    .foregroundStyle(.tertiary)
                    .frame(minWidth: 34, alignment: .trailing)
                    .accessibilityHidden(true)
                Text(verbatim: l.kind ?? " ")
                    .accessibilityLabel(l.kind == "+" ? tr("New Line") : l.kind == "-" ? tr("Removed Line") : "")
                Text(verbatim: l.text.isEmpty ? " " : l.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .font(.caption.monospaced())
            .padding(.vertical, 1)
            .background(l.kind == "+" ? Color.green.opacity(0.16) : l.kind == "-" ? Color.red.opacity(0.16) : l.odd == true ? Color.orange.opacity(0.2) : .clear)
        }
    }
}

/// A page of a sheet with words at the top and maybe thousands of lines.
private struct LinesPage<Top: View>: View {
    let lines: [ShownLine]
    @ViewBuilder let top: Top

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) { top }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 12)
                ShownLines(lines: lines)
            }
            .padding()
        }
    }
}

/// Asks whether an extension may run on this device, or only shows its code.
struct ExtensionQuestion: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    /// It may run already: there is nothing to ask unless it changes.
    let allowed: Bool
    let watchable: Bool
    let state: ExtensionsState
    let helper: any HelperAPI
    @State private var shown: ShownCode?
    @State private var problem: String?
    @State private var refusal: String?
    @State private var onlyChanges = false
    @State private var asking = false
    /// The doors that are switched on.
    @State private var open: Set<String> = []
    /// It is to change nothing. nil: as the helper has it. What the person
    /// chose outlives a refusal, or the next click would allow more.
    @State private var watch: Bool?
    /// Counts the readings: the code can change while it is looked at.
    @State private var turn = 0

    var body: some View {
        NavigationStack {
            LinesPage(lines: shown.map { s in onlyChanges && s.changed ? s.lines.filter { $0.kind != nil } : s.lines } ?? []) {
                if let refusal { Label(refusal, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                if let shown {
                    Text(!asks ? tr("You have allowed this code on this device.")
                         : shown.changed ? tr("Its code changed since you allowed it on this device. Read what is new before you allow it again.")
                         : tr("Read the code before you allow it. It runs on this device only, and Snake asks again when the code changes."))
                    ForEach(may, id: \.self) { Label($0, systemImage: "eye") }
                    if watchable {
                        Toggle(isOn: Binding(get: { watches }, set: { watch = $0 })) {
                            Text("Only watch: it runs, but changes nothing. Its log says what it would have done.").fixedSize(horizontal: false, vertical: true)
                        }
                        .disabled(asking)
                    }
                    if shown.hasSwitches { switches(shown) }
                    if !asks, state.info(name)?.closed == true { Text("It is closed off for now, as it could know more than you were told. Save to allow it with what is listed here.").bold() }
                    if shown.odd {
                        Label("The code has characters that cannot be seen, or that change how others look. They are written as \\u{…} below. Allow it only if you know why they are there.",
                              systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    if shown.changed { Toggle("Show Only What Changed", isOn: $onlyChanges) }
                } else if problem == nil {
                    ProgressView()
                }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }
            .navigationTitle(asks ? tr("Allow “\(name)”?") : name)
            .asSheet()
            .toolbar {
                if asks {
                    ToolbarItem(placement: .cancellationAction) { Button("Not Now") { dismiss() }.disabled(asking) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Allow") { allow() }.disabled(shown == nil || asking)
                    }
                } else if shown?.hasSwitches == true || watchable {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(asking) }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { allow() }.disabled(shown == nil || asking) }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
        // Nobody would see why it was refused.
        .interactiveDismissDisabled(asking)
        .task(id: turn) { await read() }
    }

    private var asks: Bool { !allowed || shown?.changed == true }
    private var watches: Bool { watchable && (watch ?? shown?.watch ?? false) }

    /// What it may see. Always all of it: which functions the code has is
    /// known only from running it, and it can have others the next time.
    private var may: [String] {
        [tr("It learns the site, address and app of each connection that a rule asks it about."),
         tr("It can read and change all of the requests, answers and WebSocket messages that a MITM rule gives it, also passwords and what keeps you logged in."),
         shown?.hasSwitches == true ? tr("It has no access to files, nor to anything it does not ask for here.") : tr("It has no access to files or the network.")]
    }

    /// What the code asks for, off unless it was on before, and what could go
    /// out through it.
    @ViewBuilder private func switches(_ s: ShownCode) -> some View {
        Text("It also asks for this. It runs without it too, so switch on only what you want:").bold()
        ForEach(s.wishes, id: \.door) { w in
            let text = said(w.text).escapingControls
            if w.hasSwitch {
                Toggle(isOn: Binding(get: { open.contains(w.door) }, set: { if $0 { open.insert(w.door) } else { open.remove(w.door) } })) {
                    Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
                }
                .disabled(asking)
            } else {
                Text(verbatim: text).foregroundStyle(.secondary)
            }
        }
        if !s.say.isEmpty {
            Label(s.warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            ForEach(s.say, id: \.self) { Text(verbatim: "• " + said($0).escapingControls) }
        }
    }

    private func read() async {
        do {
            let s = try await helper.shownCode(name)
            shown = s
            open = Set(s.wishes.filter { $0.open == true }.map(\.door))
            let t = try await helper.checkExtension(s.code)
            if let e = t.error { problem = tr("The code does not run yet. \(e.text)") }
        } catch {
            if !Task.isCancelled { problem = words(error.localizedDescription) }
        }
    }

    private func allow() {
        guard let shown else { return }
        asking = true
        let state = state, helper = helper, name = name
        var grant = ExtensionGrant()
        grant.open = shown.wishes.map(\.door).filter(open.contains)
        grant.told = shown.knows
        grant.watch = watches
        Task {
            if let why = await state.allow(name, code: shown.code, grant: grant, helper) {
                // The code may be another one now. It is read again from its
                // top, where the reason is too: nobody allows it unseen.
                self.shown = nil
                problem = nil
                onlyChanges = false
                refusal = words(why)
                asking = false
                turn += 1
            } else {
                dismiss()
            }
        }
    }
}

/// What an extension stored, its own and what it shares.
struct ExtensionStorages: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    let helper: any HelperAPI
    @State private var all: [ExtensionStorage]?
    /// As they were before they were emptied, until that is done.
    @State private var before: [String: ExtensionStorage] = [:]
    @State private var turn = 0
    @State private var problem: String?
    @State private var emptying: ExtensionStorage?

    var body: some View {
        NavigationStack {
            List {
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                if all == nil, problem == nil { ProgressView() }
                ForEach(all ?? []) { s in
                    Section {
                        Text(s.detail).foregroundStyle(.secondary).underTopHeader(problem == nil && s.area == all?.first?.area)
                        if !s.holds.isEmpty {
                            Text(verbatim: ([tr("It can hold:")] + s.holds.map { "• " + said($0).escapingControls }).joined(separator: "\n"))
                        }
                        ForEach(Array(s.values.enumerated()), id: \.offset) { _, v in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: v.name.escapingControls).bold()
                                Text(verbatim: v.value.escapingControls + (v.cut == true ? "…" : ""))
                            }
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                        }
                        if s.count > s.values.count { Text("Only the first \(s.values.count) are shown.").foregroundStyle(.secondary) }
                        Button("Empty…", role: .destructive) { emptying = s }.disabled(s.count == 0 && s.holds.isEmpty)
                    } header: { Text(verbatim: s.title) }
                }
            }
            .navigationTitle(tr("Storage of “\(name)”"))
            .asSheet()
            // It stays until it is known whether they were emptied.
            .interactiveDismissDisabled(!before.isEmpty)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(!before.isEmpty) } }
            .confirmationDialog("Delete everything in this storage?", isPresented: Binding(get: { emptying != nil }, set: { if !$0 { emptying = nil } }),
                                titleVisibility: .visible, presenting: emptying) { s in
                Button("Empty", role: .destructive) { empty(s) }
                Button("Cancel", role: .cancel) {}
            } message: { Text(verbatim: $0.title + ($0.icloud == true ? "\n" + tr("While the sync with iCloud is on, it is emptied on your other devices too.") : "")) }
        }
        .task {
            do {
                let now = try await helper.extensionStorage(name)
                if turn == 0 { all = now }
            } catch {
                if !Task.isCancelled { problem = words(error.localizedDescription) }
            }
        }
    }

    /// Shown at once; one that the helper did not empty comes back.
    private func empty(_ s: ExtensionStorage) {
        turn += 1
        let mine = turn
        problem = nil
        if before[s.area] == nil { before[s.area] = s }
        put(s.emptied)
        Task {
            do {
                let now = try await helper.emptyExtensionStorage(name, area: s.area)
                before[s.area] = nil
                // What is still being emptied may not be in this answer.
                if mine == turn { all = now.map { before[$0.area] == nil ? $0 : $0.emptied } }
            } catch {
                if let was = before.removeValue(forKey: s.area) { put(was) }
                problem = words(error.localizedDescription)
            }
        }
    }

    private func put(_ s: ExtensionStorage) {
        if let i = all?.firstIndex(where: { $0.area == s.area }) { all?[i] = s }
    }
}

/// What a script wrote, and why answers of it are missing.
struct ExtensionLog: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.seenWindow) private var seen
    let name: String
    let helper: any HelperAPI
    @State private var lines: [ExtensionLogLine]?
    /// Counts the clearings: an answer from before one is old.
    @State private var turn = 0
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                if let lines, lines.isEmpty {
                    Text("Nothing yet. A script writes here with log(\"text\"). What it writes is not saved.").foregroundStyle(.secondary)
                }
                ForEach(Array((lines ?? []).enumerated().reversed()), id: \.offset) { _, l in
                    HStack(alignment: .firstTextBaseline) {
                        Text(l.time, format: .dateTime.hour().minute().second()).foregroundStyle(.secondary)
                        Text(verbatim: (l.problem == true ? words(l.text) : l.would == true ? said(l.text) : l.text).escapingControls)
                            .foregroundStyle(l.problem == true ? .red : .primary)
                            .textSelection(.enabled)
                    }
                    .font(.callout.monospaced())
                }
            }
            .navigationTitle(tr("Log of “\(name)”"))
            .asSheet()
            .toolbar {
                ToolbarItem(placement: .automatic) { Button("Clear") { clear() }.disabled(lines?.isEmpty != false) }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task {
            while !Task.isCancelled {
                await read()
                await seen.pause(.seconds(2))
            }
        }
    }

    private func read() async {
        let mine = turn
        do {
            let now = try await helper.extensionLog(name)
            guard mine == turn else { return }
            if lines != now { lines = now }
            problem = nil
        } catch {
            if !Task.isCancelled { problem = words(error.localizedDescription) }
        }
    }

    private func clear() {
        let was = lines
        lines = []
        turn += 1
        Task {
            defer { turn += 1 }
            do {
                _ = try await helper.clearExtensionLog(name)
                lines = []
            } catch {
                lines = was
                problem = words(error.localizedDescription)
            }
        }
    }
}

/// The code of an extension.
public struct ExtensionEditor: View {
    @Environment(\.dismiss) private var dismiss
    let host: any ExtensionHost
    @State private var draft: ExtensionDraft
    @State private var base: ClientConfig?
    @State private var checked: ExtensionTrial?
    @State private var checkProblem: String?
    @State private var complaint: String?
    @State private var opening = false
    @State private var keep = KeepHere()
    @State private var trying: Bool

    public init(host: any ExtensionHost, draft: ExtensionDraft) {
        self.host = host
        _draft = State(initialValue: draft)
        _trying = State(initialValue: ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "extensions-try" || ProcessInfo.processInfo.environment["SNAKE_OPEN"] == "extensions-try")
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $draft.it.name, prompt: Text(verbatim: "work-hours"))
                        .asTyped()
                    if draft.old == nil {
                        let starts = ExtensionDraft.starts { host.status?.knows($0) ?? false }
                        Picker("Begin With", selection: Binding(get: { starts.firstIndex { $0.code == draft.it.code } ?? 0 }, set: { draft.it.code = starts[$0].code })) {
                            ForEach(starts.indices, id: \.self) { Text(verbatim: starts[$0].title).tag($0) }
                        }
                        .disabled(!draft.it.code.isEmpty && !starts.contains { $0.code == draft.it.code })
                    }
                }
                Section {
                    PlainEditor(text: $draft.it.code, label: tr("The code"), badLine: checked?.error?.line)
                        .frame(minHeight: 260)
                    result
                    Button("Open a File…") { opening = true }
                        .fileImporter(isPresented: $opening, allowedContentTypes: [.javaScript, .text, .data]) { open($0) }
                    Button("Try It…") { trying = true }
                        .disabled(checked?.info?.canTry != true)
                } header: {
                    Text("The code")
                } footer: {
                    Text("Try It asks the code about a connection or request that was there. That changes no real traffic.")
                }
                KeepHereSection(host: host, item: old, name: draft.old ?? "", mark: $draft.it.onlyHere, keep: $keep)
                Complaint(complaint)
            }
            .navigationTitle(draft.old == nil ? tr("New Extension") : tr("Extension"))
            .asSheet()
            .navigationDestination(isPresented: $trying) {
                ExtensionTry(code: draft.it.code, functions: checked?.info?.functions ?? [], helper: host.helper)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(draft.it.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .asksToKeepHere($keep, mark: $draft.it.onlyHere, host: host) { save() }
        .onAppear { if base == nil { base = host.editorBase() } }
        .task(id: draft.it.code) { await check() }
    }

    @ViewBuilder private var result: some View {
        if let e = checked?.error {
            Label(e.text, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
        } else if let f = checked?.info?.functions {
            if f.isEmpty {
                Label("The code runs, but it has none of the functions that Snake calls.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else {
                Label("The code runs. It has: \(f.joined(separator: ", ")).", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            }
        } else if let checkProblem {
            Label(checkProblem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
        } else {
            Text("Checking the code…").foregroundStyle(.secondary)
        }
    }

    /// Once nothing was typed for a moment.
    private func check() async {
        if checked != nil || checkProblem != nil {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
        }
        do {
            let t = try await host.helper.checkExtension(draft.it.code)
            guard !Task.isCancelled else { return }
            (checked, checkProblem) = (t, nil)
        } catch {
            guard !Task.isCancelled else { return }
            (checked, checkProblem) = (nil, words(error.localizedDescription))
        }
    }

    private func open(_ picked: Result<URL, any Error>) {
        complaint = nil
        do {
            let url = try picked.get()
            let mine = url.startAccessingSecurityScopedResource()
            defer { if mine { url.stopAccessingSecurityScopedResource() } }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let data = try file.read(upToCount: ExtensionCode.most + 1) ?? Data()
            guard data.count <= ExtensionCode.most else { return complaint = tr("The file is too long: 256 KB are the most.") }
            guard let text = String(data: data, encoding: .utf8) else { return complaint = tr("The file is not text.") }
            draft.it.code = text
            if draft.it.name.isEmpty { draft.it.name = ExtensionDraft.name(ofFile: url.lastPathComponent) }
        } catch {
            complaint = error.localizedDescription
        }
    }

    private var old: SyncedItem? { draft.old.map { .script($0.extensionKey) } }

    private func save() {
        guard keep.isAnswered(host, old, name: draft.old ?? "", mark: draft.it.onlyHere) else { return }
        if keep.takes {
            host.settle(.take, of: old)
            return dismiss()
        }
        if let old = draft.old, let changed = host.changedElsewhere(&base, { $0.only(extension: old) }) {
            complaint = changed
            return
        }
        var c = host.config
        if let why = c.saveExtension(draft) {
            complaint = why
            return
        }
        host.save(c, extension: draft, base: base)
        host.settle(keep.choice, of: old, now: .script(draft.it.name.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping.extensionKey))
        dismiss()
    }
}

/// Asks code about a connection or request that the person picks.
struct ExtensionTry: View {
    let code: String
    let functions: [String]
    let helper: any HelperAPI
    @State private var records: [FlowRecord] = []
    @State private var requests: [Exchange] = []
    @State private var read = false
    @State private var problem: String?
    @State private var picked: PickedSample?

    private var messages: Bool { functions.contains("request") || functions.contains("answer") }

    var body: some View {
        List {
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            if functions.contains("connection") {
                Section {
                    if read, records.isEmpty { Text("No connections yet. Open a site, then come back.").foregroundStyle(.secondary).underTopHeader(problem == nil) }
                    ForEach(Array(records.prefix(50).enumerated()), id: \.offset) { i, r in
                        pick(.connection(r)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: (r.name ?? r.reverseName ?? r.dst).escapingControls).lineLimit(1).truncationMode(.middle)
                                Text(verbatim: [r.isLookup ? tr("Name lookup") : r.dst, r.app.shownName].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .underTopHeader(problem == nil && i == 0)
                    }
                } header: { Text("Connections") }
            }
            if messages {
                let top = problem == nil && !functions.contains("connection")
                // One without an answer yet has no row when only answers are tried.
                let first = requests.prefix(50).first { functions.contains("request") || $0.status ?? 0 > 0 }?.id
                Section {
                    if read, requests.isEmpty {
                        Text("No requests are kept. Switch on Live Traffic on the Activity page and open an intercepted site, then come back.").foregroundStyle(.secondary).underTopHeader(top)
                    }
                    ForEach(requests.prefix(50)) { e in
                        if functions.contains("request") {
                            pick(.message(e.id, answer: false)) {
                                RequestLines(exchange: e)
                                Text("Try the request").font(.caption)
                            }
                            .underTopHeader(top && e.id == first)
                        }
                        if functions.contains("answer"), e.status ?? 0 > 0 {
                            pick(.message(e.id, answer: true)) {
                                RequestLines(exchange: e)
                                Text("Try the answer").font(.caption)
                            }
                            .underTopHeader(top && e.id == first && !functions.contains("request"))
                        }
                    }
                } header: { Text("Requests") }
            }
        }
        .navigationTitle("Try It")
        .navigationDestination(item: $picked) { TrialResult(code: code, sample: $0.sample, helper: helper) }
        .task { await load() }
    }

    private func pick(_ sample: ExtensionSample, @ViewBuilder label: () -> some View) -> some View {
        Button { picked = PickedSample(sample: sample) } label: {
            VStack(alignment: .leading, spacing: 2, content: label)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        do {
            if functions.contains("connection") { records = try await helper.records() }
            if messages { requests = try await helper.liveTraffic(after: 0).events.filter { $0.hasContent == true && $0.webSocket != true }.sorted { $0.id > $1.id } }
            read = true
        } catch {
            if !Task.isCancelled { problem = words(error.localizedDescription) }
        }
    }
}

private struct PickedSample: Hashable, Identifiable {
    let id = UUID()
    let sample: ExtensionSample

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

private struct TrialResult: View {
    let code: String
    let sample: ExtensionSample
    let helper: any HelperAPI
    @State private var trial: ExtensionTrial?
    @State private var problem: String?

    var body: some View {
        LinesPage(lines: trial?.lines ?? []) {
            if let trial {
                if let e = trial.error {
                    Label(e.text, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                } else if let outcome = trial.outcome {
                    Text(outcome).font(.headline)
                }
                if let note = trial.bodyNote { Text(note).foregroundStyle(.secondary) }
                if trial.edited == true {
                    Text("Snake had already changed this message before it was kept, maybe with this extension.").foregroundStyle(.secondary)
                }
                if !trial.log.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Log").font(.subheadline.weight(.semibold))
                        ForEach(Array(trial.log.enumerated()), id: \.offset) { Text(verbatim: $1.escapingControls).font(.caption.monospaced()) }
                    }
                }
                Text(title).font(.subheadline.weight(.semibold))
            } else if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Try It")
        .task {
            do { trial = try await helper.tryExtension(code, with: sample) } catch {
                if !Task.isCancelled { problem = words(error.localizedDescription) }
            }
        }
    }

    private var title: String {
        if case .connection = sample { return tr("What It Was Told") }
        return trial?.change?.reply == true ? tr("Its Answer") : tr("The Message")
    }
}
#endif
