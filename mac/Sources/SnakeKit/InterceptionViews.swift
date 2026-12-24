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
    /// The policy's redirect: rules (ClientConfig.redirects).
    private let redirects: () -> [String]
    /// They are looked for once, as rule lists can be long.
    @State private var led: [String] = []
    private let editor: () -> Editor
    private let apps: (Binding<String>) -> Apps

    public init(host: any FollowHost, policy: Binding<Policy>, sites: Binding<String>, takesNothing: Bool, elsewhere: Bool, redirects: @escaping () -> [String],
                @ViewBuilder editor: @escaping () -> Editor, @ViewBuilder apps: @escaping (Binding<String>) -> Apps) {
        self.host = host
        _policy = policy
        self.takesNothing = takesNothing
        self.elsewhere = elsewhere
        self.redirects = redirects
        self.editor = editor
        self.apps = apps
        _sites = sites
    }

    private var known: Bool { host.status?.knows("policy_mitm") ?? true }

    @ViewBuilder private var leads: some View {
        if !led.isEmpty {
            Text(tr("This policy also leads sites elsewhere. Where the rules here open the old site, Snake shows the other one under its name, with Snake’s own certificate."))
            // Short: another device may have written them.
            Text(verbatim: led.prefix(20).map { String($0.prefix(200)).escapingControls }.joined(separator: "\n")).monospaced()
            if led.count > 20 { Text(tr("and \(led.count - 20) more")) }
        }
    }

    public var body: some View {
        if policy.mitmHeld == true {
            Section {
                Label(tr("These rules came from elsewhere, such as another of your devices. They are not used here until you say so."), systemImage: "hand.raised")
                    .onAppear { led = redirects() } // the row below may not be on the screen yet
                leads
                Button("Use These Rules Here") { policy.mitmHeld = nil }
                    .disabled(elsewhere)
            }
        }
        if policy.mitmHeld != true, !led.isEmpty { Section { leads } }
        Section {
            editor().disabled(!known || elsewhere)
                .onAppear { led = redirects() }
                .onChange(of: policy.lists) { led = redirects() }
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
                if known, host.status?.knows("mitm_edit") ?? true {
                    Text(tr("Such lines can also change more: append:example.com;body:text adds to the end of what the site sends, header:example.com;set:\"User-Agent: Test\" changes a header of what you send (add: and delete: work too), and slow[delay=2s;speed=50KB]:example.com slows a site down. In JSON, replace:example.com;field:user.name;to:Bob changes one field. method=POST or status=404 in the brackets limits a line to such requests or answers."))
                }
                Text(tr("A value with a space, a colon, a semicolon or a quotation mark in it goes in quotation marks, as in replace:example.com;text:old;to:\"new text\". A backslash takes away the meaning of the character behind it: write \\\" for a quotation mark and \\\\ for a backslash."))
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

    var body: some View {
        Section {
            ForEach(FakeLines.all(in: text)) { e in
                FakeOpener(host: host, text: $text, entry: e, apps: apps).disabled(!known)
            }
            FakeOpener(host: host, text: $text, entry: nil, apps: apps).disabled(!known)
        } header: {
            Text("Fake Responses")
        } footer: {
            Text(known ? tr("Snake answers these requests itself, also when the site is down or does not exist. Only secure pages (https) can be answered.")
                : tr("The Snake that runs the policies is older and would not keep this. Update it first."))
        }
    }
}

/// Opens the form for a line, or for a new one (nil). Each has its own sheet:
/// a row that is scrolled away cannot show one for the others.
private struct FakeOpener<Apps: View>: View {
    let host: any FollowHost
    @Binding var text: String
    let entry: FakeLines.Entry?
    let apps: (Binding<String>) -> Apps
    @State private var draft: FakeDraft?
    @State private var problem: String?

    var body: some View {
        Group {
            if let entry {
                Button { open(entry) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            // The start of it: a body can be long.
                            Text(verbatim: String(entry.line.prefix(200)).escapingControls)
                                .font(.callout.monospaced()).lineLimit(2).truncationMode(.tail)
                            Spacer()
                            Image(systemName: "chevron.forward").foregroundStyle(.tertiary)
                        }
                        if let problem { Label(said(problem), systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Button("Add Fake Response…") { draft = FakeDraft() }
            }
        }
        .onChange(of: entry?.line) { problem = nil } // the row is another line's now
        .sheet(item: $draft) { d in
            FakeResponseEditor(helper: host.helper, draft: d, apps: apps) { line in
                text = FakeLines.putting(line, for: d.old, in: text)
            }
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
    /// Cancelled: an answer that still comes changes nothing.
    @State private var left = false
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
                    VStack(alignment: .leading, spacing: 6) {
                        Text("With a path, only the addresses below it. Methods are such as GET, POST. With a text, only the requests that contain it.")
                        if draft.fake.text?.isEmpty == false {
                            Text(draft.fake.regex == true
                                ? tr("As in Go (RE2). (?i) at the start ignores upper and lower case.")
                                : tr("Upper and lower case count the same."))
                        }
                    }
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
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        left = true
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { finish() }.disabled(asking || draft.fake.site.isEmpty)
                }
            }
        }
        .onDisappear { left = true }
    }

    private func finish() {
        let (fake, problem) = draft.read()
        complaint = problem
        guard problem == nil else { return }
        asking = true
        Task {
            defer { asking = false }
            do {
                let line = try await helper.line(of: fake)
                guard !left else { return }
                save(line)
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
    @State private var moved: MovedSites?
    @State private var refused: String?
    @State private var moving = false

    public init(config: Interception, host: any FollowHost, change: @escaping (String, (inout Interception) -> Void) -> Void,
                editRule: @escaping (ContentRuleDraft) -> Void) {
        self.config = config
        self.change = change
        self.host = host
        self.editRule = editRule
    }

    private func toggle(_ what: String, _ path: WritableKeyPath<Interception, Bool>) -> Binding<Bool> {
        Binding(get: { config[keyPath: path] }, set: { on in change(what) { $0[keyPath: path] = on } })
    }

    private var waiting: [String] { host.config.policies.filter { $0.hasSites && $0.mitmHeld == true }.map(\.name) }
    private var knowsECH: Bool { host.status?.knows("mitm_ech") ?? true }
    private var knowsOpenECH: Bool { host.status?.knows("open_ech") ?? true }
    private var knowsKept: Bool { host.status?.knows("keep_bodies") ?? true }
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
            if config.hiddenOnly {
                Label(tr("Snake opens only sites whose name can be hidden, because of an earlier setting. All listed sites can be opened now."), systemImage: "info.circle")
                Button("Open All Listed Sites") { change(tr("Opening all listed sites")) { $0.hiddenOnly = false } }
            }
            Toggle(isOn: toggle(tr("Upgrade Connections to ECH"), \.upgradesECH)) {
                Text("Upgrade Connections to ECH")
                Text("Snake hides the site’s name from the network (ECH) where the site can do that, also when the app does not. Off: the name goes on as the app sent it. This never changes which sites are opened.")
                if !knowsECH { Text("The Snake that runs the policies is older and would not keep this. Update it first.") }
            }
            .disabled(!knowsECH || config.hiddenOnly)
            Toggle(isOn: toggle(tr("Open Sites That Apps Hide"), \.opensECH)) {
                Text("Open Sites That Apps Hide (Experimental)")
                Text("Some browsers hide which site they connect to (ECH), and Snake leaves those connections alone. On: the sites in the MITM tabs of your policies are opened then too, and Snake itself hides their name from the network. Snake does not look into other sites, and their names stay hidden. Now and then a site may not load for a few minutes.")
                #if os(iOS)
                Text("On iPhone and iPad this does not work in a browser that uses its own encrypted DNS.")
                #else
                Text("A browser that uses its own encrypted DNS must first have accepted Snake’s certificate at another of these sites, each time Snake starts.")
                #endif
                if !knowsOpenECH { Text("The Snake that runs the policies is older and would not keep this. Update it first.") }
            }
            .disabled(!knowsOpenECH)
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
