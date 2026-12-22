import SnakeKit
import SwiftUI
import UniformTypeIdentifiers

/// The rule lists: sets of site rules that several policies can use,
/// typed here, read from a file or downloaded from the web.
struct RuleListsPage: View {
    @Environment(AppModel.self) private var model
    @State private var editing: RuleListDraft?
    @State private var importing = false
    @State private var asking = false
    @State private var address = ""
    /// What is being read or refreshed now.
    @State private var working: Set<String> = []
    /// How the last refresh of a list went.
    @State private var said: [String: String] = [:]
    @State private var exporting: RulesFile?
    @State private var deleting: String?
    @State private var shownForTest = false

    var body: some View {
        Group {
            if model.status == nil {
                HelperMissing()
            } else if model.config.ruleLists.isEmpty {
                ContentUnavailableView {
                    Label("No Rule Lists", systemImage: Page.lists.symbol)
                } description: {
                    Text("A rule list is a set of sites and addresses that several policies can use, such as a block list from the web.")
                } actions: {
                    Button("New List") { editing = RuleListDraft(list: RuleList(name: "")) }
                }
            } else {
                Form {
                    Section {
                        ForEach(model.config.ruleLists, id: \.name) { row($0) }
                    } footer: {
                        Text("Choose the lists of a policy in its editor. Refreshing downloads a list again from its web address. The download is a connection of this app, so it follows your policies.")
                    }
                }
                .formStyle(.grouped)
            }
        }
        .navigationTitle(model.title(.lists))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Add Rule List", systemImage: "plus") {
                    Button("New List…", systemImage: "square.and.pencil") { editing = RuleListDraft(list: RuleList(name: "")) }
                    Button("Import a File…", systemImage: "square.and.arrow.down") { importing = true }
                    Button("Add from the Web…", systemImage: "globe") { asking = true }
                }
                .disabled(model.status == nil)
            }
        }
        .sheet(item: $editing) { RuleListEditor(draft: $0) }
        .alert("Add a List from the Web", isPresented: $asking) {
            TextField("Address", text: $address, prompt: Text("https://example.com/list.txt"))
            Button("Cancel", role: .cancel) { address = "" }
            Button("Download") { download() }
        } message: {
            Text("The address of a .rules file, or of a block list in the AdBlock, hosts or dnsmasq format.")
        }
        // Lists have many endings, so any file can be picked.
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else { return }
            read(url.lastPathComponent, name: RuleListDownload.name(of: url), source: nil) { try RuleListDownload.text(ofFile: url) }
        }
        .fileExporter(isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }),
                      document: exporting, contentType: .data, defaultFilename: exporting?.name) { result in
            if case .failure(let error) = result { model.alert = tr("The list was not saved: \(error.localizedDescription)") }
        }
        .confirmationDialog("Delete the rule list “\(deleting ?? "")”?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { name in
            Button("Delete", role: .destructive) { delete(name) }
        }
        .onChange(of: model.reopen, initial: true) {
            // "Edit Again" after a refused save.
            guard case .list(let draft)? = model.reopen?.draft else { return }
            editing = draft
            model.reopen = nil
        }
        .onChange(of: model.config.ruleLists.count, initial: true) {
            // SNAKE_TEST_EDIT=lists-edit opens the first list (for pictures).
            if ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "lists-edit", !shownForTest, let list = model.config.ruleLists.first {
                shownForTest = true
                editing = RuleListDraft(list: list, old: list.name)
            }
        }
    }

    private func row(_ list: RuleList) -> some View {
        let users = model.config.policies(usingList: list.name)
        return HStack {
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
            if working.contains(list.name) {
                ProgressView().controlSize(.small)
            }
            Menu("More", systemImage: "ellipsis.circle") { actions(list, users: users) }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { edit(list) }
        .contextMenu { actions(list, users: users) }
    }

    @ViewBuilder private func actions(_ list: RuleList, users: [Policy]) -> some View {
        Button("Edit…") { edit(list) }
        if let url = list.source.flatMap(RuleListDownload.address) {
            Button("Refresh") { refresh(list.name, from: url) }
                .disabled(working.contains(list.name))
        }
        Button("Export…") { export(list) }
        Divider()
        Button("Delete…", role: .destructive) { deleting = list.name }
            .disabled(!users.isEmpty)
    }

    private func detail(_ list: RuleList, users: [Policy]) -> String {
        var parts = [list.count == 1 ? tr("1 rule") : tr("\(list.count) rules")]
        switch users.count {
        case 0: parts.append(tr("no policy uses it"))
        case 1: parts.append(tr("used by “\(users[0].name)”"))
        default: parts.append(tr("used by \(users.count) policies"))
        }
        if let site = list.site { parts.append(tr("from \(site)")) }
        return parts.joined(separator: " · ")
    }

    private func edit(_ list: RuleList) { editing = RuleListDraft(list: list, old: list.name) }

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

    /// Reads a new list and opens it in the editor.
    private func read(_ what: String, name: String, source: String?, text: @escaping @Sendable () async throws -> String) {
        Task {
            do {
                let got = try await model.helper.readList(try await text())
                editing = RuleListDraft(got, name: name, source: source)
            } catch {
                model.alert = "\(what): \(error.localizedDescription)"
            }
        }
    }

    private func refresh(_ name: String, from url: URL) {
        guard working.insert(name).inserted else { return }
        said[name] = nil
        Task {
            defer { working.remove(name) }
            do {
                let got = try await model.helper.readList(try await RuleListDownload.text(from: url))
                // The settings as they are now, not as they were when it began.
                var c = model.config
                guard c.refreshList(name, with: got) else {
                    said[name] = tr("Nothing new")
                    return
                }
                said[name] = tr("Refreshed")
                model.apply(c, what: tr("Refreshing “\(name)”"), notSaved: { _ in said[name] = nil })
            } catch {
                said[name] = tr("Not refreshed: \(error.localizedDescription)")
            }
        }
    }

    private func export(_ list: RuleList) {
        Task {
            do {
                exporting = RulesFile(name: list.fileName, text: try await model.helper.listText(list))
            } catch {
                model.alert = tr("The list was not saved: \(error.localizedDescription)")
            }
        }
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
    @State private var complaint: String?
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?
    private let long: Bool

    init(draft: RuleListDraft) {
        _draft = State(initialValue: draft)
        long = draft.list.count > RuleList.editMax
        _rules = State(initialValue: long ? "" : draft.list.text)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $draft.list.name, prompt: Text("Trackers"))
                    TextField("Web Address", text: Binding(get: { draft.list.source ?? "" }, set: { draft.list.source = $0 }),
                              prompt: Text("Optional"))
                } footer: {
                    Text("With a web address, Refresh downloads the list again and replaces the rules below.")
                }
                Section {
                    if long {
                        Text("This list has \(draft.list.count) rules, too many to edit here.")
                            .foregroundStyle(.secondary)
                    } else {
                        RuleEditor(text: $rules, mode: .sites, label: tr("Rules"), placeholder: "example.com")
                        Text(PolicyRules.summary(PolicyRules.parse(rules, mode: .sites)))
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
                    Text("One rule per line, as in a policy: example.com a site and its subdomains, asn:13335 a network, cidr:203.0.113.0/24 or a bare address a range, # a comment.")
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(draft.old == nil ? tr("New Rule List") : tr("Rule List"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(draft.list.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .frame(minWidth: 560, minHeight: 520)
        .onAppear { if base == nil { base = model.editorBase() } }
    }

    private func save() {
        var typed = draft
        if !long, let problem = typed.list.setText(rules) {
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
        dismiss()
    }
}
