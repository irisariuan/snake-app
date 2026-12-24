#if canImport(SwiftUI)
import SwiftUI

// The parts of the HTTPS Interception page that are the same on the Mac
// and the iPhone (the first helpers also serve FollowViews.swift).

extension View {
    /// For names, addresses and patterns: nothing typed is changed.
    @ViewBuilder func asTyped() -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        self.autocorrectionDisabled()
        #endif
    }

    /// The size of a sheet on the Mac, the title's on the iPhone.
    @ViewBuilder func asSheet() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self.formStyle(.grouped).frame(minWidth: 540, minHeight: 460)
        #endif
    }
}

/// The rules for which sites are opened. `editor` is the app's box for the
/// rules of a policy.
public struct InterceptedSitesEditor<Editor: View>: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var complaint: String?
    private let editor: (Binding<String>) -> Editor
    /// Returns why it cannot be saved.
    private let save: (String) -> String?

    public init(text: String, @ViewBuilder editor: @escaping (Binding<String>) -> Editor, save: @escaping (String) -> String?) {
        _text = State(initialValue: text)
        self.editor = editor
        self.save = save
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    editor($text)
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr("One site per line. A name covers its subdomains too, * is every site, and !name leaves a site alone whatever else is listed. List only the sites you want to look into: Snake can read everything sent to them, passwords too."))
                        Text(tr("A command in front says what to do with a site’s traffic: drop:example.com/ads blocks what is below a path, drop:example.com;text:secret what contains a text, record: marks it in the live traffic, replace:example.com;text:old;to:new changes what the site sends, and remove: takes a text out. * behind a command is every site that other lines open."))
                    }
                }
                Complaint(complaint)
            }
            .navigationTitle("Sites")
            .asSheet()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        complaint = save(text)
                        if complaint == nil { dismiss() }
                    }
                }
            }
        }
    }
}

struct Complaint: View {
    let text: String?

    init(_ text: String?) { self.text = text }

    var body: some View {
        if let text {
            Section {
                Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }
    }
}

/// A content rule. `apps` edits the apps it is for (the iPhone has none:
/// iOS does not say which app a connection is from).
public struct ContentRuleEditor<Apps: View>: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ContentRuleDraft
    @State private var sites: String
    @State private var appsText: String
    @State private var complaint: String?
    private let apps: (Binding<String>) -> Apps
    /// Returns why it cannot be saved.
    private let save: (ContentRuleDraft) -> String?

    public init(draft: ContentRuleDraft, @ViewBuilder apps: @escaping (Binding<String>) -> Apps, save: @escaping (ContentRuleDraft) -> String?) {
        _draft = State(initialValue: draft)
        _sites = State(initialValue: draft.rule.sites.joined(separator: "\n"))
        _appsText = State(initialValue: draft.rule.appsText)
        self.apps = apps
        self.save = save
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: Binding(get: { draft.rule.name ?? "" }, set: { draft.rule.name = $0 }), prompt: Text("Optional"))
                }
                Section {
                    Picker("Look At", selection: $draft.rule.direction) {
                        ForEach(draft.rule.direction.choices, id: \.self) { Text($0.title).tag($0) }
                    }
                    .onChange(of: draft.rule.direction) {
                        if !draft.rule.places.contains(draft.rule.place) { draft.rule.place = .body }
                    }
                    Picker("Part", selection: $draft.rule.place) {
                        ForEach(draft.rule.places, id: \.self) { Text($0.title).tag($0) }
                    }
                    TextField("Text to Look For", text: $draft.rule.pattern, axis: .vertical)
                        .font(.body.monospaced())
                        .asTyped()
                    Toggle("Regular Expression", isOn: Binding(get: { draft.rule.regex ?? false }, set: { draft.rule.regex = $0 ? true : nil }))
                } footer: {
                    Text(draft.rule.regex == true
                        ? tr("As in Go (RE2). (?i) at the start ignores upper and lower case.")
                        : tr("Upper and lower case count the same."))
                }
                Section {
                    Picker("When It Is Found", selection: $draft.rule.action) {
                        ForEach(draft.rule.action.choices, id: \.self) { Text($0.title).tag($0) }
                    }
                    if draft.rule.action == .replace {
                        TextField("Replace With", text: Binding(get: { draft.rule.replace ?? "" }, set: { draft.rule.replace = $0 }), axis: .vertical)
                            .font(.body.monospaced())
                            .asTyped()
                    }
                } footer: {
                    switch draft.rule.action {
                    case .block: Text("The request is stopped, and the app gets an answer that says so.")
                    case .replace: Text("Every match is replaced. With a regular expression, $1 stands for its first group. An answer that arrives bit by bit reaches the app with a small delay.")
                    default: Text("The request is marked in the live traffic. Nothing is changed.")
                    }
                }
                Section {
                    TextEditor(text: $sites)
                        .font(.body.monospaced())
                        .frame(minHeight: 70)
                        .asTyped()
                        .accessibilityLabel("Sites")
                } header: {
                    Text("Sites")
                } footer: {
                    Text("One per line, also with a path: example.com/shop. Empty: every site that is intercepted. A rule does not add a site to those.")
                }
                apps($appsText)
                Complaint(complaint)
            }
            .navigationTitle(draft.old == nil ? tr("New Content Rule") : tr("Content Rule"))
            .asSheet()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveTyped() }.disabled(draft.rule.pattern.isEmpty)
                }
            }
        }
    }

    private func saveTyped() {
        var typed = draft
        complaint = typed.rule.setApps(appsText)
        guard complaint == nil else { return }
        typed.rule.sites = Lines.split(sites)
        typed.rule = typed.rule.tidied
        complaint = save(typed)
        if complaint == nil { dismiss() }
    }
}

/// The apps and sites that are left alone since a certificate was refused.
public struct LeftAloneSection: View {
    let state: InterceptionState
    let askAgain: () -> Void

    public init(state: InterceptionState, askAgain: @escaping () -> Void) {
        self.state = state
        self.askAgain = askAgain
    }

    public var body: some View {
        if let list = state.status?.list, !list.isEmpty {
            Section {
                ForEach(list) { p in
                    LabeledContent {
                        Text(p.blocked == true ? tr("Blocked") : tr("Left alone"))
                    } label: {
                        Text(verbatim: p.app.shownName.isEmpty ? p.name : p.app.shownName + " · " + p.name)
                        Text(said(p.reason))
                    }
                }
                Button("Ask Again", action: askAgain)
            } header: {
                Text("Not Intercepted")
            } footer: {
                Text("Some apps accept only their own site’s certificate, so nothing can open their connections. Snake tries again after a while.")
            }
        }
    }
}

/// The sites, how they are treated and the content rules: what is saved
/// with the settings.
public struct InterceptionSettings: View {
    let config: Interception
    /// Changes the settings; what: for the alert when it is refused.
    let change: (_ what: String, _ edit: (inout Interception) -> Void) -> Void
    let editSites: () -> Void
    /// The helper keeps rules for the sites.
    let knowsRules: Bool
    /// And how much of a body live traffic keeps.
    let knowsKept: Bool
    let editRule: (ContentRuleDraft) -> Void

    public init(config: Interception, knowsRules: Bool, knowsKept: Bool, change: @escaping (String, (inout Interception) -> Void) -> Void, editSites: @escaping () -> Void,
                editRule: @escaping (ContentRuleDraft) -> Void) {
        self.config = config
        self.change = change
        self.editSites = editSites
        self.knowsRules = knowsRules
        self.knowsKept = knowsKept
        self.editRule = editRule
    }

    private func toggle(_ what: String, _ path: WritableKeyPath<Interception, Bool>) -> Binding<Bool> {
        Binding(get: { config[keyPath: path] }, set: { on in change(what) { $0[keyPath: path] = on } })
    }

    public var body: some View {
        Section {
            LabeledContent {
                Button("Edit…", action: editSites).disabled(!knowsRules)
            } label: {
                Text("Sites")
                Text(config.sitesText)
                if !knowsRules { Text(verbatim: tr("The Snake that runs the policies is older and would not keep this. Update it first.")) }
            }
            Toggle(isOn: toggle(tr("Only Sites Whose Name Can Be Hidden"), \.hiddenOnly)) {
                Text("Only Sites Whose Name Can Be Hidden")
                Text("Snake hides the site’s name from the network (ECH) where the site can do that. Other sites are then left alone.")
            }
            Toggle(isOn: toggle(tr("Block Apps That Refuse the Certificate"), \.blocksRefused)) {
                Text("Block Apps That Refuse the Certificate")
                Text("Off: their connections to the site go on unopened.")
            }
        } header: {
            Text("What Is Opened")
        }
        Section {
            ForEach(Array(config.rules.enumerated()), id: \.offset) { _, r in
                Toggle(isOn: Binding(get: { r.isOn }, set: { on in
                    var new = r
                    new.isOn = on
                    change(tr("Switching “\(r.title)”")) { $0.save(new, replacing: r) }
                })) {
                    Button { editRule(ContentRuleDraft(r, old: r)) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: r.title).lineLimit(1)
                            Text(r.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .contextMenu {
                    Button("Edit…") { editRule(ContentRuleDraft(r, old: r)) }
                    Button("Delete", role: .destructive) { delete(r) }
                }
                #if os(iOS)
                .swipeActions { Button("Delete", role: .destructive) { delete(r) } }
                #endif
            }
            Button("Add Content Rule…") { editRule(ContentRuleDraft()) }
        } header: {
            Text("Content Rules")
        } footer: {
            Text("Look for a text in what apps send and sites answer, and record, block or replace it.")
        }
        Section {
            Picker(selection: Binding(get: { config.kept }, set: { most in change(tr("Changing how much is kept")) { $0.kept = most } })) {
                ForEach(config.keptChoices, id: \.value) { Text(verbatim: $0.name).tag($0.value) }
            } label: {
                Text("Keep of Each Body")
                Text(verbatim: knowsKept ? tr("How much of each request and answer is kept while live traffic is on. Small pictures are kept whole.") : tr("The Snake that runs the policies is older and would not keep this. Update it first."))
            }
            .disabled(!knowsKept)
        } header: {
            Text("Live Traffic")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("The requests to these sites are in Activity, with Live Traffic switched on there.")
                if config.kept != 0 { Text("Larger bodies go to files on this device that other users and apps cannot read. Snake deletes them when you clear the requests or switch live traffic off, and when it stops. It leaves 1 GB of the storage free.") }
            }
        }
    }

    private func delete(_ r: ContentRule) {
        change(tr("Deleting “\(r.title)”")) { m in
            if let i = m.rules.firstIndex(of: r) { m.rules.remove(at: i) }
        }
    }
}
#endif
