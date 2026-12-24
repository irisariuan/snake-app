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

/// What goes through intercepted connections, as it happens.
public struct LiveTrafficView: View {
    private let helper: any HelperAPI
    /// Why there is nothing to see (nil: there may be).
    private let nothing: String?
    /// Wraps the sheet about one request (the iPhone's holds alerts back).
    private let sheet: (AnyView) -> AnyView
    @State private var state = LiveTrafficState()
    @State private var shown: Exchange?
    @State private var failure: String?
    @State private var openedForTest = false
    @Environment(\.scenePhase) private var phase

    public init(helper: any HelperAPI, nothing: String?, sheet: @escaping (AnyView) -> AnyView = { $0 }) {
        self.helper = helper
        self.sheet = sheet
        self.nothing = nothing
    }

    public var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { state.keepsContent }, set: { on in Task { failure = await state.keepContent(on, helper) } })) {
                    Text("Keep Headers and Bodies")
                    Text("The start of each body, in memory only. They can hold passwords.")
                }
            } footer: {
                if let failure { Text(said(failure)).foregroundStyle(.red) }
            }
            Section {
                if let problem = state.problem {
                    Label(said(problem), systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                } else if state.live.events.isEmpty {
                    Text(nothing ?? tr("Nothing yet. Open one of the sites in an app: its requests appear here while this page is open."))
                        .foregroundStyle(.secondary)
                }
                ForEach(state.live.events.reversed()) { e in
                    Button { shown = e } label: { ExchangeRow(exchange: e) }
                        .buttonStyle(.plain)
                }
            } header: {
                HStack {
                    Text("Requests")
                    Spacer()
                    Button("Clear") { Task { failure = await state.clear(helper) } }
                        .disabled(state.live.events.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .task(id: phase == .background) {
            guard phase != .background else { return }
            while !Task.isCancelled {
                await state.read(helper)
                await openForTest()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .sheet(item: $shown) { sheet(AnyView(ExchangeView(helper: helper, exchange: $0))) }
    }

    /// Opens a request (for pictures): SNAKE_TEST_EDIT or SNAKE_OPEN is
    /// interception-request or interception-picture.
    private func openForTest() async {
        let env = ProcessInfo.processInfo.environment
        guard !openedForTest, let what = env["SNAKE_TEST_EDIT"] ?? env["SNAKE_OPEN"],
              let i = ["interception-request", "interception-picture"].firstIndex(of: what), state.live.events.count > i else { return }
        openedForTest = true
        _ = await state.keepContent(true, helper)
        shown = state.live.events[i]
    }
}

private struct ExchangeRow: View {
    let exchange: Exchange

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: exchange.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(exchange.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(exchange.outcome)
                .foregroundStyle(exchange.blocked != nil || exchange.error != nil ? .red : .secondary)
        }
        .contentShape(Rectangle())
    }
}

/// One request and its answer.
private struct ExchangeView: View {
    let helper: any HelperAPI
    @State var exchange: Exchange
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Request") {
                    LabeledContent("Address") { Text(verbatim: exchange.address).textSelection(.enabled) }
                    LabeledContent("Method", value: exchange.method.escapingControls)
                    if !exchange.app.shownName.isEmpty { LabeledContent("App", value: exchange.app.shownName) }
                    LabeledContent("Time") { Text(exchange.time, format: .dateTime.hour().minute().second()) }
                    LabeledContent("Sent", value: Exchange.size(exchange.sent))
                }
                Section("Answer") {
                    LabeledContent("Status", value: exchange.outcome)
                    LabeledContent("Received", value: Exchange.size(exchange.received))
                    if let error = exchange.error { LabeledContent("Problem", value: said(error).escapingControls) }
                }
                if !exchange.matches.isEmpty {
                    Section("Content Rules") {
                        ForEach(Array(exchange.matches.enumerated()), id: \.offset) { _, m in
                            LabeledContent(m.rule, value: m.count == 1 ? tr("1 match") : tr("\(m.count) matches"))
                        }
                    }
                }
                ExchangeContents(exchange: exchange)
                Complaint(problem.map { said($0) })
            }
            .navigationTitle(exchange.host.escapingControls)
            .asSheet()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task {
            // The list has no headers and bodies; and it may not be over.
            repeat {
                do {
                    exchange = try await helper.exchange(exchange.id)
                } catch {
                    if !Task.isCancelled { problem = error.localizedDescription }
                    return
                }
                if !exchange.done { try? await Task.sleep(for: .seconds(1)) }
            } while !exchange.done && !Task.isCancelled
        }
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
    let editRule: (ContentRuleDraft) -> Void
    let showLive: AnyView

    public init(config: Interception, knowsRules: Bool, change: @escaping (String, (inout Interception) -> Void) -> Void, editSites: @escaping () -> Void,
                editRule: @escaping (ContentRuleDraft) -> Void, live: some View) {
        self.config = config
        self.change = change
        self.editSites = editSites
        self.knowsRules = knowsRules
        self.editRule = editRule
        showLive = AnyView(live)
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
            Toggle(isOn: toggle(tr("Only Open Sites That Support ECH"), \.hiddenOnly)) {
                Text("Only Open Sites That Support ECH")
                Text("ECH hides a site’s name from the network. On: listed sites without ECH are left alone, so your rules do nothing for them. Off: they are opened too, and their name stays visible to the network as usual.")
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
        Section { showLive }
    }

    private func delete(_ r: ContentRule) {
        change(tr("Deleting “\(r.title)”")) { m in
            if let i = m.rules.firstIndex(of: r) { m.rules.remove(at: i) }
        }
    }
}
#endif
