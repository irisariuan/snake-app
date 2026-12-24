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

/// The MITM tab of a policy: what is opened of the connections it takes.
/// `editor` is the app's box for the rules of a policy, whose text is `sites`,
/// and `apps` the part of a form about apps.
public struct PolicySitesTab<Editor: View, Apps: View>: View {
    private let host: any FollowHost
    @Binding private var policy: Policy
    @Binding private var sites: String
    /// The policy's other tabs name no traffic.
    private let takesNothing: Bool
    /// This is about another computer, which takes this only from itself.
    private let elsewhere: Bool
    private let editor: () -> Editor
    private let apps: (Binding<String>) -> Apps

    public init(host: any FollowHost, policy: Binding<Policy>, sites: Binding<String>, takesNothing: Bool, elsewhere: Bool,
                @ViewBuilder editor: @escaping () -> Editor, @ViewBuilder apps: @escaping (Binding<String>) -> Apps) {
        self.host = host
        _policy = policy
        self.takesNothing = takesNothing
        self.elsewhere = elsewhere
        self.editor = editor
        self.apps = apps
        _sites = sites
    }

    private var known: Bool { host.status?.knows("policy_mitm") ?? true }

    public var body: some View {
        if policy.mitmHeld == true {
            Section {
                Label(tr("These rules came from elsewhere, such as another of your devices. They are not used here until you say so."), systemImage: "hand.raised")
                Button("Use These Rules Here") { policy.mitmHeld = nil }
                    .disabled(elsewhere)
            }
        }
        Section {
            editor().disabled(!known || elsewhere)
        } header: {
            Text("Sites to Intercept")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if !known {
                    Text(verbatim: tr("The Snake that runs the policies is older and would not keep this. Update it first."))
                } else if elsewhere {
                    Text("These rules can be changed only on \(host.here) itself.")
                } else if !host.config.intercepts.isOn {
                    Text("HTTPS interception is off, so these rules are not used yet. Switch it on under HTTPS Interception.")
                }
                Text(takesNothing
                    ? tr("This policy names no traffic, so these rules count for the connections that no other policy takes.")
                    : tr("These rules count only for connections that this policy takes. A site in its other rules is not opened by itself."))
                Text(tr("One site per line. A name covers its subdomains too, * is every site, and !name leaves a site alone whatever else is listed. List only the sites you want to look into: Snake can read everything sent to them, passwords too."))
                Text(tr("A command in front says what to do with a site’s traffic: drop:example.com/ads blocks what is below a path, drop:example.com;text:secret what contains a text, record: marks it in the live traffic, replace:example.com;text:old;to:new changes what the site sends, remove: takes a text out, and fake: has Snake answer instead of the site. * behind a command is every site that other lines open."))
            }
        }
        FakeResponsesSection(host: host, text: $sites, known: known && host.status?.knows("fake") ?? true, apps: apps)
            .disabled(!known || elsewhere)
    }
}

/// The fake: lines of the box above, to add and change in a form.
struct FakeResponsesSection<Apps: View>: View {
    let host: any FollowHost
    @Binding var text: String
    let known: Bool
    let apps: (Binding<String>) -> Apps
    @State private var draft: FakeDraft?
    @State private var problem: String?

    var body: some View {
        Section {
            ForEach(FakeLines.all(in: text)) { e in
                Button { open(e) } label: {
                    HStack {
                        Text(verbatim: e.line.escapingControls)
                            .font(.callout.monospaced()).lineLimit(2).truncationMode(.tail)
                        Spacer()
                        Image(systemName: "chevron.forward").foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!known)
            }
            Button("Add Fake Response…") { draft = FakeDraft() }
                .disabled(!known)
                .sheet(item: $draft) { d in
                    FakeResponseEditor(helper: host.helper, draft: d, apps: apps) { line in
                        text = FakeLines.putting(line, for: d.old, in: text)
                    }
                }
            if let problem { Label(said(problem), systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
        } header: {
            Text("Fake Responses")
        } footer: {
            Text(known ? tr("Snake answers these requests itself, also when the site is down or does not exist. Only secure pages (https) can be answered.")
                : tr("The Snake that runs the policies is older and would not keep this. Update it first."))
        }
    }

    private func open(_ e: FakeLines.Entry) {
        let helper = host.helper
        problem = nil
        Task {
            do {
                if let f = try await helper.fake(of: e.line) { draft = FakeDraft(f, old: e) }
                else { problem = tr("This line cannot be read. Correct it in the box above.") }
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

/// The form of a fake response. It gives back a line for the box.
struct FakeResponseEditor<Apps: View>: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: FakeDraft
    @State private var complaint: String?
    @State private var asking = false
    private let helper: any HelperAPI
    private let apps: (Binding<String>) -> Apps
    private let save: (String) -> Void

    init(helper: any HelperAPI, draft: FakeDraft, apps: @escaping (Binding<String>) -> Apps, save: @escaping (String) -> Void) {
        self.helper = helper
        _draft = State(initialValue: draft)
        self.apps = apps
        self.save = save
    }

    private func optional(_ path: WritableKeyPath<FakeResponse, String?>) -> Binding<String> {
        Binding(get: { draft.fake[keyPath: path] ?? "" }, set: { draft.fake[keyPath: path] = $0 })
    }

    private func optional(_ path: WritableKeyPath<FakeResponse, Bool?>) -> Binding<Bool> {
        Binding(get: { draft.fake[keyPath: path] ?? false }, set: { draft.fake[keyPath: path] = $0 ? true : nil })
    }

    /// The label stands beside the text, also on the iPhone.
    private func field(_ label: String, _ text: Binding<String>, _ prompt: String) -> some View {
        LabeledContent(label) {
            TextField(text: text, prompt: Text(verbatim: prompt)) { Text(verbatim: label) }
                .labelsHidden().multilineTextAlignment(.trailing).font(.body.monospaced()).asTyped()
        }
    }

    private func box(_ text: Binding<String>, _ label: String) -> some View {
        TextEditor(text: text).font(.body.monospaced()).frame(minHeight: 70).asTyped().accessibilityLabel(label)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field(tr("Site"), $draft.fake.site, "example.com/api")
                    field(tr("Methods"), $draft.methods, tr("All"))
                    field(tr("Text to Look For"), optional(\.text), tr("Optional"))
                    if draft.fake.text?.isEmpty == false {
                        Picker("Part", selection: optional(\.part)) {
                            Text("Anywhere").tag("")
                            ForEach(ContentRule.Place.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                        }
                        Toggle("Regular Expression", isOn: optional(\.regex))
                    }
                } header: {
                    Text("Which Requests")
                } footer: {
                    Text("With a path, only the addresses below it. Methods are such as GET, POST. With a text, only the requests that contain it.")
                }
                Section {
                    field(tr("Status"), $draft.status, "200")
                    field(tr("Content Type"), optional(\.type), tr("Automatic"))
                    field(tr("Delay in Seconds"), $draft.delay, "0")
                } header: {
                    Text("Answer")
                }
                Section {
                    box($draft.headers, tr("Headers"))
                } header: {
                    Text("Headers")
                } footer: {
                    Text("One per line, as in X-Test: 1.")
                }
                Section {
                    box(optional(\.body), tr("Body"))
                    Toggle(isOn: optional(\.binary)) {
                        Text("The Body Is Base64")
                        Text("For pictures and other files that are not text.")
                    }
                    Toggle(isOn: optional(\.vars)) {
                        Text("Fill In Parts of the Request")
                        Text(tr("\("{url}, {host}, {path}, {query}, {method}") in the headers and the body become those of the request."))
                    }
                } header: {
                    Text("Body")
                }
                apps($draft.apps)
                Complaint(complaint)
            }
            .navigationTitle(draft.old == nil ? tr("New Fake Response") : tr("Fake Response"))
            .asSheet()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { finish() }.disabled(asking || draft.fake.site.isEmpty)
                }
            }
        }
    }

    private func finish() {
        let (fake, problem) = draft.read()
        complaint = problem
        guard problem == nil else { return }
        asking = true
        Task {
            defer { asking = false }
            do {
                save(try await helper.line(of: fake))
                dismiss()
            } catch {
                complaint = said(error.localizedDescription)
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
    let host: any FollowHost
    let editRule: (ContentRuleDraft) -> Void
    let showLive: AnyView
    @State private var moved: MovedSites?
    @State private var refused: String?
    @State private var moving = false

    public init(config: Interception, host: any FollowHost, change: @escaping (String, (inout Interception) -> Void) -> Void,
                editRule: @escaping (ContentRuleDraft) -> Void, live: some View) {
        self.config = config
        self.change = change
        self.host = host
        self.editRule = editRule
        showLive = AnyView(live)
    }

    private func toggle(_ what: String, _ path: WritableKeyPath<Interception, Bool>) -> Binding<Bool> {
        Binding(get: { config[keyPath: path] }, set: { on in change(what) { $0[keyPath: path] = on } })
    }

    private var waiting: [String] { host.config.policies.filter { $0.hasSites && $0.mitmHeld == true }.map(\.name) }
    private var names: [String] { host.config.policies.filter(\.hasSites).map(\.name) }

    /// The list for all connections, from before.
    private var earlier: some View {
        let known = host.status?.knows("mitm_move") ?? true
        return LabeledContent {
            Button("Move into Policies", action: move).disabled(!known || moving)
        } label: {
            Text("Earlier List")
            Text(verbatim: config.sitesText + ": " + config.list.joined(separator: ", ")).lineLimit(6)
            Text(known ? tr("From before each policy had its own rules. It still counts for every connection. Moving it opens no other site and does not change where anything goes.")
                : tr("The Snake that runs the policies is older and would not keep this. Update it first."))
        }
    }

    private func move() {
        let host = host, helper = host.helper, name = tr("Intercepted Sites"), result = Answer()
        (moving, refused) = (true, nil)
        Task {
            refused = await host.follow({ _ in }, { ($0.intercepts.domains, $0.intercepts.siteRules) = ([], []) }) {
                await result.set(try await helper.moveSites(name: name))
                return try await helper.status()
            }
            moved = await result.value
            moving = false
        }
    }

    private actor Answer {
        var value: MovedSites?
        func set(_ v: MovedSites) { value = v }
    }

    public var body: some View {
        Section {
            LabeledContent {
                Text(verbatim: names.isEmpty ? tr("None") : names.joined(separator: ", ")).multilineTextAlignment(.trailing)
            } label: {
                Text("Policies with Rules")
                Text("The MITM tab of a policy says which sites are opened.")
            }
            if !waiting.isEmpty {
                Label(tr("These wait for your yes in that tab: \(waiting.joined(separator: ", "))."), systemImage: "hand.raised")
            }
            if !config.list.isEmpty { earlier }
            if let moved { Text(verbatim: moved.text).foregroundStyle(.secondary) }
            if let refused { Label(said(refused), systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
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
        Section { showLive }
    }

    private func delete(_ r: ContentRule) {
        change(tr("Deleting “\(r.title)”")) { m in
            if let i = m.rules.firstIndex(of: r) { m.rules.remove(at: i) }
        }
    }
}
#endif
