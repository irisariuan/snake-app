import SnakeMobile
import SwiftUI
import UniformTypeIdentifiers

/// The rule lists: sets of site rules that several policies can use,
/// typed here, read from a file or downloaded from the web.
struct RuleListsView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: OpenList?
    @State private var importing = false
    @State private var asking = false
    @State private var address = ""
    /// The lists that are being refreshed.
    @State private var working: Set<String> = []
    /// The files and downloads that are being read, by number.
    @State private var reading: [Int: String] = [:]
    @State private var readings = 0
    /// Lists that were read while something else was open.
    @State private var next: [OpenList] = []
    /// A row of a MITM list has something open.
    @State private var openMITM = false
    @State private var counts: [String: Int] = [:]
    /// How the last refresh of a list went.
    @State private var said: [String: String] = [:]
    @State private var exporting: RulesFile?
    @State private var deleting: String?
    @State private var asked: KeepHereQuestion?
    @State private var shownForTest = false

    var body: some View {
        page
        .sheet(item: $editing) { ListSheet(list: $0) }
        .asksToKeepHere($asked, host: model)
        .onChange(of: busy) {
            // Once what was open has gone: a sheet does not open over it.
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                showNext()
            }
        }
        .onChange(of: model.config.ruleLists, initial: true) { counts = model.config.ruleCounts }
        .alert("Add a List from the Web", isPresented: $asking) {
            TextField("https://example.com/list.txt", text: $address)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) { address = "" }
            Button("Download") { download() }
        } message: {
            Text("The address of a .rules file, of a block list in the AdBlock, hosts or dnsmasq format, or of a text with one MITM rule per line. You see the rules before they are saved.")
        }
        // Lists have many endings, so any file can be picked.
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .text]) { result in
            switch result {
            case .success(let url):
                read(url.lastPathComponent, name: RuleListDownload.name(of: url), source: nil) { try RuleListDownload.text(ofFile: url) }
            case .failure(let error):
                model.alert = model.reason(error)
            }
        }
        .fileExporter(isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }),
                      document: exporting, contentType: .data, defaultFilename: exporting?.name) { result in
            if case .failure(let error) = result { model.alert = tr("The list was not saved: \(model.reason(error))") }
        }
        .confirmationDialog("Delete the rule list “\(deleting ?? "")”?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { name in
            Button("Delete", role: .destructive) { delete(name) }
        }
        .task {
            // SNAKE_OPEN=list opens the first list (for pictures).
            guard ProcessInfo.processInfo.environment["SNAKE_OPEN"] == "list", !shownForTest, let list = model.config.ruleLists.first else { return }
            shownForTest = true
            try? await Task.sleep(for: .seconds(1))
            edit(list)
        }
    }

    private var page: some View {
        List {
            Section {
                if model.config.ruleLists.isEmpty, model.config.mitmLists.isEmpty, reading.isEmpty {
                    Text("No rule lists yet. A rule list is a set of rules that several policies can use, such as a block list from the web.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.config.ruleLists, id: \.name) { row($0) }
                MITMListRows(host: model, checks: model.mitmChecks, open: $openMITM, sheet: { AnyView($0.holdsNotices()) }) { editing = OpenList(.mitm($0)) }
                ForEach(reading.keys.sorted(), id: \.self) { n in
                    HStack {
                        Text("Reading \(reading[n] ?? "")…")
                        Spacer()
                        ProgressView()
                    }
                    .foregroundStyle(.secondary)
                }
            } footer: {
                if !model.config.ruleLists.isEmpty || !model.config.mitmLists.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Choose the lists of a policy in its editor. Refreshing downloads a list again from its web address. The download is a connection of this app, so it follows your policies. Touch and hold a list for more.")
                        MITMListsNote(host: model)
                    }
                }
            }
        }
        .disabled(!model.ready)
        .overlay { if model.computer != nil, !model.ready { CoreMissing().frame(maxWidth: .infinity, maxHeight: .infinity).background(.background) } }
        .navigationTitle(model.title(tr("Rule Lists")))
        .navigationBarTitleDisplayMode(.inline)
        .reads(.settings, of: model)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Add Rule List", systemImage: "plus") {
                    Button("New List", systemImage: "square.and.pencil") { editing = OpenList(.rules(RuleListDraft(list: RuleList(name: "")))) }
                    Button("Import a File", systemImage: "square.and.arrow.down") { importing = true }
                    Button("Add from the Web", systemImage: "globe") { asking = true }
                }
                .disabled(!model.ready)
            }
        }
    }

    private func row(_ list: RuleList) -> some View {
        let users = model.config.policies(usingList: list.name)
        return Button { edit(list) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(list.name)
                    Text(detail(list, users: users))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let words = said[list.name] {
                        Text(words)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if working.contains(list.name) { ProgressView() }
            }
            .contentShape(Rectangle())
        }
        .tint(.primary)
        .contextMenu { actions(list, users: users) }
        .swipeActions {
            if users.isEmpty, list.from == nil {
                Button("Delete", role: .destructive) { deleting = list.name }
            }
            if let url = list.source.flatMap(RuleListDownload.address) {
                Button("Refresh") { refresh(list, from: url) }
            }
        }
    }

    @ViewBuilder private func actions(_ list: RuleList, users: [Policy]) -> some View {
        Button("Edit") { edit(list) }
        if let url = list.source.flatMap(RuleListDownload.address) {
            Button("Refresh") { refresh(list, from: url) }
                .disabled(working.contains(list.name))
        }
        Button("Export") { export(list) }
        KeepHereButton(host: model, item: list.synced, name: list.name, asked: $asked)
        Divider()
        Button("Delete", role: .destructive) { deleting = list.name }
            .disabled(!users.isEmpty || list.from != nil)
    }

    private func detail(_ list: RuleList, users: [Policy]) -> String {
        var parts = [ruleCount(list.name)]
        switch users.count {
        case 0: parts.append(tr("no policy uses it"))
        case 1: parts.append(tr("used by “\(users[0].name)”"))
        default: parts.append(tr("used by \(users.count) policies"))
        }
        if let from = list.from { parts.append(tr("from the router “\(model.config.routerName(from))”")) }
        if let site = list.site { parts.append(tr("from \(site)")) }
        if let tag = model.keepsHere(list.synced) { parts.append(tag) }
        return parts.joined(separator: " · ")
    }

    private func ruleCount(_ name: String) -> String {
        let n = counts[name] ?? 0
        return n == 1 ? tr("1 rule") : tr("\(n) rules")
    }

    /// Something is open that a list that was read must not take away.
    private var busy: Bool { editing != nil || openMITM || asking || importing || exporting != nil || deleting != nil || asked != nil }

    private func showNext() {
        guard !busy else { return }
        if !next.isEmpty { editing = next.removeFirst() }
    }

    private func edit(_ list: RuleList) { editing = OpenList(.rules(RuleListDraft(list: list, old: list.name))) }

    private func delete(_ name: String) {
        var c = model.config
        guard c.removeList(name) else {
            model.alert = tr("A policy uses the rule list “\(name)” now, so it stays.")
            return
        }
        said[name] = nil
        model.apply(c, what: tr("Deleting the rule list “\(name)”"))
    }

    private func download() {
        let typed = address
        guard let url = RuleListDownload.address(typed) else {
            model.alert = tr("The web address must start with https://.")
            return
        }
        address = ""
        read(url.host() ?? typed, name: RuleListDownload.name(of: url), source: url.absoluteString) { try await RuleListDownload.text(from: url) }
    }

    /// Reads a new list and opens it in the editor, once nothing else is.
    private func read(_ what: String, name: String, source: String?, text: @escaping @Sendable () async throws -> String) {
        readings += 1
        let mine = readings
        reading[mine] = what
        Task {
            defer { reading[mine] = nil }
            do {
                next.append(try await model.helper.readAnyList(try await text(), name: name, source: source, mitm: model.takesMITMLists))
                showNext()
            } catch {
                model.alert = "\(what): \(model.reason(error))"
            }
        }
    }

    private func refresh(_ was: RuleList, from url: URL) {
        let name = was.name
        guard working.insert(name).inserted else { return }
        said[name] = nil
        Task {
            defer { working.remove(name) }
            do {
                let got = try await model.helper.readList(try await RuleListDownload.text(from: url))
                // The settings as they are now, not as they were when it began.
                var c = model.config
                switch c.refreshList(was, with: got) {
                case .changed: said[name] = tr("Refreshed")
                case .same:
                    said[name] = tr("Nothing new")
                    return
                case .otherList:
                    said[name] = tr("Not refreshed: the list was changed meanwhile")
                    return
                }
                model.apply(c, what: tr("Refreshing “\(name)”"), notSaved: { _ in said[name] = nil })
            } catch {
                said[name] = tr("Not refreshed: \(model.reason(error))")
            }
        }
    }

    private func export(_ list: RuleList) {
        Task {
            do {
                exporting = RulesFile(name: list.fileName, text: try await model.helper.listText(list))
            } catch {
                model.alert = tr("The list was not saved: \(model.reason(error))")
            }
        }
    }
}

/// The editor of a list. A new one can be for the MITM tab instead.
struct ListSheet: View {
    @Environment(AppModel.self) private var model
    @State private var list: OpenList

    init(list: OpenList) { _list = State(initialValue: list) }

    var body: some View {
        switch list.kind {
        case .rules(let draft): RuleListEditor(draft: draft, change: change)
        case .mitm(let draft):
            MITMListEditor(host: model, draft: draft, change: change) { rules in
                RuleEditor(text: rules, mode: .intercept, label: tr("Rules"), placeholder: "example.com")
            }
            .holdsNotices()
        }
    }

    private var change: ((String, String?, String?) -> String?)? {
        guard list.isNew, model.takesMITMLists else { return nil }
        return { list.change(name: $0, source: $1, text: $2) }
    }
}

/// A rule list as a file.
private struct RulesFile: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    var name: String
    var text: String

    init(name: String, text: String) {
        self.name = name
        self.text = text
    }

    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

/// A rule list's name, address and rules.
struct RuleListEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: RuleListDraft
    @State private var rules: String
    @State private var version: RulesVersion
    @State private var complaint: String?
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?
    @State private var keep = KeepHere()
    /// The router's own (SnakeKit Follow.swift): only to look at.
    private var followed: Bool { draft.list.from != nil }
    /// Too many rules to edit: how many.
    private let long: Int?
    @State private var summary = ""
    /// Makes a new list one for the MITM tab (OpenList.change).
    private let change: ((_ name: String, _ source: String?, _ text: String?) -> String?)?

    init(draft: RuleListDraft, change: ((String, String?, String?) -> String?)? = nil) {
        self.change = change
        _draft = State(initialValue: draft)
        _version = State(initialValue: draft.version)
        long = draft.list.tooLongToEdit ? draft.list.count : nil
        _rules = State(initialValue: draft.list.tooLongToEdit ? "" : draft.list.text)
    }

    var body: some View {
        NavigationStack {
            Form {
                // From version 2.1 on, one list has the rules for both.
                if let change, !Hiss.isHiss(text: rules), long == nil || !Hiss.isHiss(draft.list.domains) {
                    Section { ListKindRow(isMITM: false) { change(draft.list.name, draft.list.source, long == nil ? rules : nil) } }
                }
                Section {
                    Group {
                        TextField("Name", text: $draft.list.name)
                        TextField("Web Address (Optional)", text: Binding(get: { draft.list.source ?? "" }, set: { draft.list.source = $0 }))
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    .disabled(followed)
                } footer: {
                    if let from = draft.list.from {
                        Text("From the router “\(model.config.routerName(from))”: it can be changed on the router only.")
                    } else { Text("With a web address, Refresh downloads the list again and replaces the rules below.") }
                }
                if !followed { KeepHereSection(host: model, item: draft.old.map(SyncedItem.list), name: draft.old ?? "", mark: $draft.list.onlyHere, keep: $keep) }
                Section {
                    if let long {
                        Text("This list has \(long) rules, too many to edit here.")
                            .foregroundStyle(.secondary)
                    } else {
                        if !followed {
                            RulesVersionRow(helper: model.helper, stop: model.hissStop(list: draft.old), rules: Binding(get: { .init(text: rules) }, set: { rules = $0.text }), version: $version, offersOne: model.offersOneText)
                        }
                        RuleEditor(text: $rules, mode: .sites, label: tr("Rules"), placeholder: "example.com")
                            .disabled(followed)
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let note = draft.note {
                        Label(note, systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Rules")
                } footer: {
                    if Hiss.isHiss(text: rules) {
                        Text(verbatim: Hiss.isNewer(text: rules) ? Hiss.help + " " + Hiss.oneHelp : Hiss.help)
                    } else {
                        Text("One rule per line, as in a policy: example.com a site and its subdomains, asn:13335 a network, cidr:203.0.113.0/24 or a bare address a range, # a comment.")
                    }
                }
                if let complaint {
                    Section("Could Not Save") {
                        Label(complaint.sentence, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(draft.old == nil ? tr("New Rule List") : tr("Rule List"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(followed || draft.list.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .asksToKeepHere($keep, mark: $draft.list.onlyHere, host: model) { save() }
        .onAppear { if base == nil { base = model.editorBase() } }
        .onChange(of: rules, initial: true) { if long == nil { summary = PolicyRules.summary(PolicyRules.parse(rules, mode: .sites)) } }
        .holdsNotices()
    }

    private func save() {
        guard keep.isAnswered(model, draft.old.map(SyncedItem.list), name: draft.old ?? "", mark: draft.list.onlyHere) else { return }
        if keep.takes {
            model.settle(.take, of: draft.old.map(SyncedItem.list))
            return dismiss()
        }
        var typed = draft
        typed.version = version
        if long == nil, let problem = typed.list.setText(rules) {
            complaint = tr("Rules, ") + problem
            return
        }
        if let old = draft.old, let changed = model.changedElsewhere(&base, { c in
            var part = ClientConfig()
            part.ruleLists = c.ruleLists.filter { $0.name == old }
            return part
        }) {
            complaint = changed
            return
        }
        var c = model.config
        if let problem = c.saveList(typed.list, replacing: draft.old) {
            complaint = problem
            return
        }
        // Shown at once; a refusal is undone with an alert (AppModel.apply).
        model.apply(c, what: tr("Saving the rule list “\(typed.list.name)”"), draft: .list(typed), base: base)
        model.settle(keep.choice, of: draft.old.map(SyncedItem.list), now: .list(typed.list.name.trimmingCharacters(in: .whitespacesAndNewlines)))
        dismiss()
    }
}
