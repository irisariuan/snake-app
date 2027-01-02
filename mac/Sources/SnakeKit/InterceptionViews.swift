#if canImport(SwiftUI)
import SwiftUI

// The parts of HTTPS interception that are the same on the Mac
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

    /// For the first row of a list that begins with a section header. On
    /// the Mac that header stays at the top with a line of its own across the
    /// list. The row's shorter line lay on it and made it brighter there.
    @ViewBuilder public func underTopHeader(_ isTop: Bool = true) -> some View {
        #if os(macOS)
        self.listRowSeparator(isTop ? .hidden : .automatic, edges: .top)
        #else
        self
        #endif
    }
}

/// The rules of a policy that wait for the person's yes, and what goes on meanwhile.
struct WaitingRules: View {
    let host: any FollowHost
    @Binding var policy: Policy
    let isHiss: Bool
    /// As in PolicySitesTab.
    let led: [String], leading: [String]
    let elsewhere: Bool
    let look: () -> Void

    /// The rules used meanwhile, if any.
    private var agreed: MITMAgreed? {
        policy.mitmAgreed.flatMap { $0.goesOn(isHiss: isHiss, redirects: leading) ? $0 : nil }
    }

    /// Rule lists with MITM rules in version 2.1.
    private var lists: [String] { host.config.placing(policy.lists) }

    var body: some View {
        Section {
            Label(agreed == nil ? tr("These MITM rules came from elsewhere, such as a rule list or another of your devices. They are not used here until you say so.")
                : tr("New MITM rules came from elsewhere, such as a rule list or another of your devices. Until you use them here, the rules you agreed to before go on."), systemImage: "hand.raised")
                .onAppear(perform: look) // the row below may not be on the screen yet
            if let agreed { inUse(agreed) }
            LedElsewhere(led: led)
            if !policy.mitmLists.isEmpty { Text("The rule lists chosen below count too. Read them on the Rule Lists page.") }
            if !lists.isEmpty { Text(tr("Rule lists with MITM rules: \(lists.joined(separator: ", ")). Read them on the Rule Lists page.")) }
            Button("Use These Rules Here") { policy.useMITM() }
                .disabled(elsewhere)
        }
    }

    @ViewBuilder private func inUse(_ a: MITMAgreed) -> some View {
        DisclosureGroup("Rules in Use Now") {
            VStack(alignment: .leading, spacing: 6) {
                let (texts, more) = a.shown(50)
                if !texts.isEmpty { Text(verbatim: texts.joined(separator: "\n")).monospaced() }
                if more > 0 { Text(tr("and \(more) more")) }
                if a.auto { Text(tr("Snake also intercepts the sites that need it by itself.")) }
                Text(tr("Sites that a new redirect: rule leads elsewhere are left alone for now. If the policy takes other traffic than before, only rules that are names of sites go on."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

}

private struct LedElsewhere: View {
    let led: [String]

    var body: some View {
        if !led.isEmpty {
            Text(tr("This policy also leads sites elsewhere. Where the rules here open the old site, Snake shows the other one under its name, with Snake’s own certificate."))
            // Short: another device may have written them.
            Text(verbatim: led.prefix(20).map { String($0.prefix(200)).escapingControls }.joined(separator: "\n")).monospaced()
            if led.count > 20 { Text(tr("and \(led.count - 20) more")) }
        }
    }
}

/// The MITM tab of a policy: what is opened of the connections it takes.
/// `editor` is the app's box for the rules of a policy, whose text is `sites`,
/// and `apps` the part of a form about apps.
public struct PolicySitesTab<Editor: View, Apps: View>: View {
    private let host: any FollowHost
    @Binding private var policy: Policy
    @Binding private var sites: String
    /// The lines that only this device has, which `editor` shows too.
    private let here: String
    /// The policy's other tabs name no traffic.
    private let takesNothing: Bool
    /// The policy's rules are in version 2, and so is this tab.
    private let isHiss: Bool
    /// This is about another computer, which takes this only from itself.
    private let elsewhere: Bool
    /// The policy as it would be saved now.
    private let draft: () -> Policy
    /// Its redirect: rules. They are looked for once, as rule lists can be long.
    @State private var led: [String] = []
    /// The same as MITMAgreed.redirects has them.
    @State private var leading: [String] = []
    @State private var pictured: ContentRuleDraft?
    private let editor: () -> Editor
    private let apps: (Binding<String>) -> Apps

    public init(host: any FollowHost, policy: Binding<Policy>, sites: Binding<String>, here: String = "", takesNothing: Bool, isHiss: Bool = false, elsewhere: Bool, draft: @escaping () -> Policy,
                @ViewBuilder editor: @escaping () -> Editor, @ViewBuilder apps: @escaping (Binding<String>) -> Apps) {
        self.host = host
        _policy = policy
        self.here = here
        self.takesNothing = takesNothing
        self.isHiss = isHiss
        self.elsewhere = elsewhere
        self.draft = draft
        self.editor = editor
        self.apps = apps
        _sites = sites
    }

    private var known: Bool { (host.status?.knows("policy_mitm") ?? true) && (!isHiss || host.status?.knows(Hiss.tabFeature) ?? true) }
    private var knowsStars: Bool { host.status?.canTryStars ?? true }

    /// There is something to say yes to: a policy that waits may have no rules
    /// any more, and only the switch for the sites that need interception.
    private var asks: Bool {
        policy.mitmHeld == true && (policy.hasMITMRules || hasLines || host.config.placesMITM(policy) || !host.config.redirects(of: draft()).isEmpty)
    }

    /// As they count: this device's first.
    private var all: String { here.isEmpty ? sites : here + "\n" + sites }

    private func look() {
        let p = draft()
        (led, leading) = (host.config.shownRedirects(of: p), host.config.redirects(of: p))
    }

    private var hasLines: Bool { isHiss ? Hiss.count(all.components(separatedBy: "\n")) > 0 : !Lines.split(all).isEmpty }

    @ViewBuilder private var commands: some View {
        Text(tr("A command in front says what to do with a site’s traffic: drop:example.com/ads blocks what is below a path, drop:example.com;text:secret what contains a text, record: marks it in the live traffic, replace:example.com;text:old;to:new changes what the site sends, remove: takes a text out, and fake: has Snake answer instead of the site. * behind a command is every site that other lines open."))
        if known, knowsStars { Text(tr("In a path, * is any text up to the next / and ** is any text: drop:example.com/a/*/b. ** behind a command is every site there is.")) }
        if known, host.status?.knows("mitm_edit") ?? true {
            Text(tr("Such lines can also change more: append:example.com;body:text adds to the end of what the site sends, header:example.com;set:\"User-Agent: Test\" changes a header of what you send (add: and delete: work too), and slow[delay=2s;speed=50KB]:example.com slows a site down. In JSON, replace:example.com;field:user.name;to:Bob changes one field. method=POST or status=404 in the brackets limits a line to such requests or answers."))
        }
        if known, host.status?.knows("mitm_where") ?? true {
            Text(tr("The brackets also limit a line to some requests: param=\"id=1\" to those with this in the address, reqheader=\"X-Test: 1\" to those with this header, and respheader=\"Content-Type: text/html*\" to answers with this header. * is any text."))
        }
        if known, host.status?.knows("mitm_rewrite") ?? true {
            Text(tr("rewrite:example.com/v1;to:/v2 asks the same site for another path: /v1/a becomes /v2/a, and the app keeps the old address."))
        }
        if known, host.status?.knows("mitm_rewrite_site") ?? true {
            Text(tr("rewrite:example.com/v1;to:example.net/v2 asks another site instead, by the same tunnel. Cookies and sign-in headers of the first site are left out. Lead only to sites you trust: to the app, the answer comes from the first site."))
        }
        Text(tr("A value with a space, a colon, a semicolon or a quotation mark in it goes in quotation marks, as in replace:example.com;text:old;to:\"new text\". A backslash takes away the meaning of the character behind it: write \\\" for a quotation mark and \\\\ for a backslash."))
    }

    public var body: some View {
        if asks { WaitingRules(host: host, policy: $policy, isHiss: isHiss, led: led, leading: leading, elsewhere: elsewhere, look: look) }
        NeededSitesSection(host: host, policy: $policy, sites: all, elsewhere: elsewhere, draft: draft) { LedElsewhere(led: led) }
        Section {
            editor().disabled(!known || elsewhere)
                .onAppear(perform: look)
                .onChange(of: policy.lists) { look() }
                .task {
                    // SNAKE_TEST_RULE=1 opens the first content rule, for
                    // pictures: its own row may not be on the screen.
                    guard pictured == nil, let r = policy.content.first, ProcessInfo.processInfo.environment["SNAKE_TEST_RULE"] == "1" else { return }
                    try? await Task.sleep(for: .seconds(1))
                    pictured = ContentRuleDraft(r, old: r)
                }
                .sheet(item: $pictured) { ContentRuleEditor(draft: $0, apps: apps) { _ in nil } }
            if isHiss { HissTools(helper: host.helper, text: $sites).disabled(!known || elsewhere) }
            DisclosureGroup("How to Write Commands") {
                VStack(alignment: .leading, spacing: 6) {
                    if isHiss { ForEach(Hiss.tabCommands, id: \.self) { Text(verbatim: $0) } } else { commands }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } header: {
            Text("Sites to Intercept")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if !known {
                    Text(verbatim: tr("The Snake that runs the policies is older and would not keep this. Update it first."))
                } else if elsewhere {
                    Text("These rules can be changed only on \(host.here) itself.")
                } else if !host.config.intercepts.isOn {
                    Text("HTTPS interception is off, so these rules are not used yet. Switch it on in Settings.")
                    #if os(macOS)
                    SettingsLink { Text("Open Settings…") }
                    #endif
                }
                Text(takesNothing
                    ? tr("This policy names no traffic, so these rules count for the connections that no other policy takes.")
                    : tr("These rules count only for connections that this policy takes. Of the sites in its other rules, only those above can be opened by themselves."))
                if isHiss { Text(verbatim: Hiss.tabHelp) } else {
                    Text(tr("One site per line. A name covers its subdomains too, and !name leaves a site alone whatever else is listed. List only the sites you want to look into: Snake can read everything sent to them, passwords too."))
                    Text(knowsStars ? tr("(a.com|b.com) stands for both names. * alone on a line is every site that the other rules of this policy name, and ** is every site there is.") : tr("* alone on a line is every site."))
                }
            }
        }
        // The form for a fake answer and the lists are of version 1. What is chosen
        // can still be switched off.
        if !isHiss {
            FakeResponsesSection(host: host, text: $sites, known: known && host.status?.knows("fake") ?? true, apps: apps)
                .disabled(!known || elsewhere)
        }
        if !isHiss || !policy.mitmLists.isEmpty {
            MITMListPicks(policy: $policy, lists: host.config.mitmLists, known: host.status?.knows("mitm_lists") ?? true)
                .disabled(elsewhere)
        }
        ContentRulesSection(policy: $policy, known: host.status?.knows("policy_content") ?? true, apps: apps)
            .disabled(elsewhere)
        if !elsewhere, policy.hasMITMRules || hasLines {
            TryRulesButton(host: host, text: all, policy: policy)
        }
    }
}

/// The switch for what a policy opens by itself, and the sites that need it.
/// `leads` stands in for the list where the helper cannot make it.
struct NeededSitesSection<Leads: View>: View {
    let host: any FollowHost
    @Binding var policy: Policy
    let sites: String
    let elsewhere: Bool
    /// The policy's rules are one text, in version 2.1.
    var isOne = false
    let draft: () -> Policy
    @ViewBuilder let leads: () -> Leads
    /// nil: the helper did not say yet.
    @State private var needed: [NeededSite]?
    @State private var failed = false

    /// What the answer depends on, but for the policy's other tabs: they are
    /// not on the screen with this one.
    private struct Question: Equatable {
        var sites: String
        var lists: [String], mitmLists: [String]
        var auto: Bool, held: Bool?, on: Bool
        var revision: String?
    }

    private var question: Question {
        Question(sites: sites, lists: policy.lists, mitmLists: policy.mitmLists, auto: policy.mitmAuto, held: policy.mitmHeld,
                 on: host.config.intercepts.isOn, revision: host.config.revision)
    }

    var body: some View {
        let known = host.status?.knows("mitm_auto") ?? true
        Section {
            Toggle("Intercept Sites That Need It", isOn: $policy.mitmAuto)
                .disabled(!known || elsewhere)
                .task(id: question) { await ask(known) }
            if let needed {
                ForEach(Array(needed.prefix(20).enumerated()), id: \.offset) { _, s in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: s.title).monospaced().lineLimit(2)
                            Text(verbatim: s.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: s.isIntercepted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(s.isIntercepted ? .green : .orange)
                            .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                }
                if needed.count > 20 { Text(tr("and \(needed.count - 20) more")) }
            } else if !known || failed, policy.mitmHeld != true { // else they stand above
                leads()
            }
        } header: {
            Text("Sites That Need Interception")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if !known { Text(verbatim: tr("The Snake that runs the policies is older and would not keep this. Update it first.")) }
                Text(isOne ? tr("A rule with redirect shows another site under the old name. The browser warns that such a page is not secure, unless Snake intercepts the old site and gives its own certificate.") : tr("A redirect: rule shows another site under the old name. The browser warns that such a page is not secure, unless Snake intercepts the old site and gives its own certificate."))
                Text(isOne ? tr("With the switch on, Snake does that by itself for the sites of this policy that need it, while HTTPS interception is on. It can read everything sent to them. !name in @place mitm { } still leaves a site alone.") : tr("With the switch on, Snake does that by itself for the sites of this policy that need it, while HTTPS interception is on. It can read everything sent to them. !name in the rules below still leaves a site alone."))
                if needed?.isEmpty == true { Text(tr("No site of this policy needs it now.")) }
            }
        }
    }

    private func ask(_ known: Bool) async {
        guard known else { return }
        // Typing: a moment after the last key.
        if needed != nil {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
        }
        // While a line is not finished the last answer stays.
        let new = try? await host.helper.neededSites(draft())
        guard !Task.isCancelled else { return }
        if let new { needed = NeededSite.shown(new) } else { failed = true }
    }
}

/// A policy's content rules, for what it opens. They are saved with it.
struct ContentRulesSection<Apps: View>: View {
    @Binding var policy: Policy
    let known: Bool
    let apps: (Binding<String>) -> Apps

    var body: some View {
        Section {
            ForEach(Array(policy.content.enumerated()), id: \.offset) { _, r in
                ContentRuleRow(policy: $policy, rule: r, apps: apps).disabled(!known)
            }
            ContentRuleRow(policy: $policy, rule: nil, apps: apps).disabled(!known)
        } header: {
            Text("Content Rules")
        } footer: {
            Text(known ? tr("Look for a text in what apps send and the sites above answer, and record, block or replace it. These rules open no site by themselves.")
                : tr("The Snake that runs the policies is older and would not keep this. Update it first."))
        }
    }
}

/// A content rule, or the button for a new one (nil). Each has its own sheet,
/// as a FakeOpener.
private struct ContentRuleRow<Apps: View>: View {
    @Binding var policy: Policy
    let rule: ContentRule?
    let apps: (Binding<String>) -> Apps
    @State private var draft: ContentRuleDraft?

    var body: some View {
        Group {
            if let rule {
                Toggle(isOn: Binding(get: { rule.isOn }, set: { on in
                    var new = rule
                    new.isOn = on
                    policy.save(new, replacing: rule)
                })) {
                    Button { draft = ContentRuleDraft(rule, old: rule) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: String(rule.title.prefix(200)).escapingControls).lineLimit(1)
                            Text(rule.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .contextMenu {
                    Button("Edit…") { draft = ContentRuleDraft(rule, old: rule) }
                    Button("Delete", role: .destructive) { policy.delete(rule) }
                }
                #if os(iOS)
                .swipeActions { Button("Delete", role: .destructive) { policy.delete(rule) } }
                #endif
            } else {
                Button("Add Content Rule…") { draft = ContentRuleDraft() }
            }
        }
        .sheet(item: $draft) { d in
            ContentRuleEditor(draft: d, apps: apps) { typed in
                policy.save(typed.rule, replacing: d.old)
                return nil
            }
        }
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
            FakeResponseEditor(helper: host.helper, draft: d, conditions: host.status?.knows("mitm_where") ?? true, apps: apps) { line, _ in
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

/// The form of a fake response. It gives back a line for the box, and what it says.
struct FakeResponseEditor<Apps: View>: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: FakeDraft
    @State private var complaint: String?
    @State private var asking = false
    /// Cancelled: an answer that still comes changes nothing.
    @State private var left = false
    private let helper: any HelperAPI
    /// The helper knows them.
    private let conditions: Bool
    private let onlyAnswer: Bool
    private let apps: (Binding<String>) -> Apps
    private let save: (String, FakeResponse) -> Void

    /// `onlyAnswer`: which requests it is for is chosen elsewhere.
    init(helper: any HelperAPI, draft: FakeDraft, conditions: Bool, onlyAnswer: Bool = false, apps: @escaping (Binding<String>) -> Apps, save: @escaping (String, FakeResponse) -> Void) {
        self.onlyAnswer = onlyAnswer
        self.helper = helper
        _draft = State(initialValue: draft)
        self.conditions = conditions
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

    private func condition(_ title: String, _ text: Binding<String>, _ example: String) -> some View {
        Section {
            box(text, title)
        } header: {
            Text(verbatim: title)
        } footer: {
            Text(tr("One per line, as in \(example). With only the name any value will do, and * is any text. A request needs all of them."))
        }
    }

    private func box(_ text: Binding<String>, _ label: String) -> some View {
        TextEditor(text: text).font(.body.monospaced()).frame(minHeight: 70).asTyped().accessibilityLabel(label)
    }

    var body: some View {
        NavigationStack {
            Form {
                if !onlyAnswer { which }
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
                    PlainEditor(text: optional(\.body), label: tr("Body"), code: draft.fake.binary == true ? nil : CodeType(helper: helper, type: draft.fake.type ?? ""))
                        .frame(height: 130)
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

    @ViewBuilder private var which: some View {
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
        if conditions {
            condition(tr("URL Parameters"), $draft.params, "id=1")
            condition(tr("Request Headers"), $draft.reqHeaders, "X-Test: 1")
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
                let line = try await helper.line(of: fake)
                guard !left else { return }
                save(line, fake)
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
                    Text("One per line, also with a path: example.com/shop. Empty: every site that the policy opens. A rule does not add a site to those.")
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

/// The sites whose connections are left alone since a certificate was
/// refused, for the Activity page: one row that opens.
public struct LeftAloneGroup: View {
    let state: InterceptionState
    let askAgain: () -> Void

    public init(state: InterceptionState, askAgain: @escaping () -> Void) {
        self.state = state
        self.askAgain = askAgain
    }

    public var body: some View {
        if let list = state.status?.list, !list.isEmpty {
            DisclosureGroup {
                ForEach(list) { p in
                    LabeledContent {
                        Text(p.blocked == true ? tr("Blocked") : tr("Left alone"))
                    } label: {
                        Text(verbatim: p.app.shownName.isEmpty ? p.name : p.app.shownName + " · " + p.name)
                        Text(said(p.reason))
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Some apps accept only their own site’s certificate, so nothing can open their connections. Snake tries again after a while.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Ask Again", action: askAgain).buttonStyle(.borderless)
                }
            } label: {
                LabeledContent("Not Intercepted") { Text(verbatim: "\(list.count)") }
            }
        }
    }
}

extension View {
    /// Reads every two seconds what interception does, while the page is
    /// open and `when` holds.
    public func followsInterception(_ state: InterceptionState, _ helper: any HelperAPI, here: Bool, when: Bool) -> some View {
        modifier(FollowsInterception(state: state, helper: helper, here: here, when: when))
    }
}

private struct FollowsInterception: ViewModifier {
    @Environment(\.scenePhase) private var phase
    let state: InterceptionState
    let helper: any HelperAPI
    let here: Bool
    let when: Bool

    func body(content: Content) -> some View {
        content.task(id: when && phase != .background) {
            guard when, phase != .background else { return }
            while !Task.isCancelled {
                await state.read(helper, here: here)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

/// What the Policies page says about interception rules that need the
/// person: rows that are there only until that is done. A click leads to the
/// place for the yes; with several, a menu asks which.
public struct InterceptionNotices: View {
    private let host: any FollowHost
    /// Shows the new version of a list (reviewsMITMList, on the page: this row
    /// can go while it is read).
    private let review: (MITMList) -> Void
    /// Opens the policy's editor where it asks for the yes.
    private let edit: (Policy) -> Void

    public init(host: any FollowHost, review: @escaping (MITMList) -> Void, edit: @escaping (Policy) -> Void) {
        self.host = host
        self.review = review
        self.edit = edit
    }

    /// There is something to say.
    public static func any(_ config: ClientConfig) -> Bool {
        !config.waitingForYes.isEmpty || !config.updatesWaiting.isEmpty
    }

    public var body: some View {
        let waiting = host.config.policiesWaiting
        if !waiting.isEmpty {
            row(tr("MITM rules wait for your yes in the editor of these policies: \(waiting.map(\.name).joined(separator: ", "))."),
                waiting, id: \.id, name: \.name, open: edit)
        }
        let updates = host.config.mitmLists.filter { $0.waiting != nil }
        if !updates.isEmpty {
            row(tr("These MITM rule lists have a new version that waits for your yes on the Rule Lists page: \(updates.map(\.shownName).joined(separator: ", "))."),
                updates, id: \.name, name: \.shownName, open: review)
        }
    }

    @ViewBuilder private func row<T, ID: Hashable>(_ text: String, _ items: [T], id: KeyPath<T, ID>, name: KeyPath<T, String>, open: @escaping (T) -> Void) -> some View {
        let label = HStack {
            Label { Text(verbatim: text).multilineTextAlignment(.leading) } icon: { Image(systemName: "hand.raised") }
            Spacer(minLength: 8)
            Image(systemName: items.count == 1 ? "chevron.forward" : "chevron.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        if items.count == 1 {
            Button { open(items[0]) } label: { label }
                .buttonStyle(.plain)
        } else {
            Menu {
                ForEach(items, id: id) { item in
                    Button { open(item) } label: { Text(verbatim: item[keyPath: name]) }
                }
            } label: { label }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
        }
    }
}

extension View {
    /// Asks about the new version of a MITM rule list. sheet: wraps what it
    /// shows (the iPhone's holds alerts back).
    public func reviewsMITMList(_ list: Binding<MITMList?>, host: any FollowHost, sheet: @escaping (AnyView) -> AnyView = { $0 }) -> some View {
        self.sheet(item: Binding(get: { list.wrappedValue.map { ReviewedList(list: $0) } }, set: { list.wrappedValue = $0?.list })) {
            sheet(AnyView(MITMUpdateReview(host: host, list: $0.list)))
        }
    }
}

private struct ReviewedList: Identifiable {
    let list: MITMList
    var id: String { list.name }
}

/// How interception works, for the section with its switch on the
/// settings page.
public struct InterceptionOptions: View {
    let config: Interception
    let status: HelperStatus?
    /// Changes the settings; what: for the alert when it is refused.
    let change: (_ what: String, _ edit: (inout Interception) -> Void) -> Void

    public init(config: Interception, status: HelperStatus?, change: @escaping (String, (inout Interception) -> Void) -> Void) {
        self.config = config
        self.status = status
        self.change = change
    }

    private func toggle(_ what: String, _ path: WritableKeyPath<Interception, Bool>) -> Binding<Bool> {
        Binding(get: { config[keyPath: path] }, set: { on in change(what) { $0[keyPath: path] = on } })
    }

    private func knows(_ word: String) -> Bool { status?.knows(word) ?? true }

    public var body: some View {
        if config.isOn { options }
        // Also while it is off: what comes in then is used once it is on.
        Toggle(isOn: toggle(tr("Accept Incoming MITM Rules"), \.acceptsIncoming)) {
            Text("Accept Incoming MITM Rules")
            Text("On: new MITM rules from your other devices in iCloud, new versions of MITM rule lists from their web address, and new redirect: rules from a router that this device follows are used at once. So whoever can change those can have Snake read and change more of your traffic without asking you. Off: they wait for your yes. What waits already needs your yes in any case. This switch counts for this device only.")
            if !knows("mitm_accept") { Text("The Snake that runs the policies is older and would not keep this. Update it first.") }
        }
        .disabled(!knows("mitm_accept"))
    }

    @ViewBuilder private var options: some View {
        let (knowsECH, knowsOpenECH, knowsKept, knowsUnseen) = (knows("mitm_ech"), knows("open_ech"), knows("keep_bodies"), knows("mitm_requests"))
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
        Toggle(isOn: toggle(tr("Capture in Background"), \.capturesUnseen)) {
            Text("Capture in Background")
            Text("Snake notes the newest requests to these sites also while Activity is closed. It keeps their full address, which can hold private codes, the app and the result in memory only. Off: requests are noted only while Activity is open.")
            if !knowsUnseen { Text("The Snake that runs the policies is older and would not keep this. Update it first.") }
        }
        .disabled(!knowsUnseen)
        Picker(selection: Binding(get: { config.kept }, set: { most in change(tr("Changing how much is kept")) { $0.kept = most } })) {
            ForEach(config.keptChoices, id: \.value) { Text(verbatim: $0.name).tag($0.value) }
        } label: {
            Text("Keep of Each Body")
            Text("The requests to these sites are in Activity. Switch on Live Traffic there to see their headers and bodies too.")
            Text(verbatim: knowsKept ? tr("How much of each request and answer is kept while live traffic is on. Small pictures are kept whole.") : tr("The Snake that runs the policies is older and would not keep this. Update it first."))
            if config.kept != 0 { Text("Larger bodies go to files on this device that other users and apps cannot read. Snake deletes them when you clear the requests or switch live traffic off, and when it stops. It leaves 1 GB of the storage free.") }
        }
        .disabled(!knowsKept)
    }
}
#endif
