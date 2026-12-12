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

    /// A policy open in the editor.
    struct Draft: Identifiable {
        var policy: Policy
        var isNew: Bool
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
                    Section {
                        ForEach(model.config.policies) { policy in
                            PolicyRow(policy: policy) { on in
                                var c = model.config
                                if let i = c.policies.firstIndex(where: { $0.id == policy.id }) {
                                    c.policies[i].enabled = on
                                    model.apply(c)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { editing = Draft(policy: policy, isNew: false) }
                            .contextMenu {
                                Button("Edit…") { editing = Draft(policy: policy, isNew: false) }
                                Button("Delete", role: .destructive) {
                                    var c = model.config
                                    c.policies.removeAll { $0.id == policy.id }
                                    model.apply(c)
                                }
                            }
                        }
                        .onMove { from, to in
                            var c = model.config
                            c.policies.move(fromOffsets: from, toOffset: to)
                            model.apply(c)
                        }
                    }
                    Section("All Apps") {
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
            ToolbarSpacer(.fixed)
            ToolbarItem(placement: .primaryAction) {
                Button("Add Policy", systemImage: "plus") { add() }
                    .disabled(model.status == nil)
            }
        }
        .sheet(item: $editing) { draft in
            PolicyEditor(policy: draft.policy, isNew: draft.isNew)
        }
        .sheet(isPresented: $testing) { TestSheet() }
        .sheet(isPresented: $encryptedDNS) { EncryptedDNSSheet() }
        .onChange(of: model.config.policies, initial: true) {
            // SNAKE_TEST_EDIT=dns opens the encrypted DNS sheet (for pictures).
            if ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "dns", !shownForTest {
                shownForTest = true
                encryptedDNS = true
            }
            // SNAKE_TEST_EDIT=policy opens the first policy's editor (for pictures).
            if ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "policy", editing == nil, !shownForTest,
               let first = model.config.policies.first {
                shownForTest = true
                editing = Draft(policy: first, isNew: false)
            }
        }
    }

    private func add() {
        editing = Draft(policy: model.config.newPolicy(), isNew: true)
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
        var what: [String] = []
        if !policy.apps.isEmpty { what.append(policy.apps.count == 1 ? "1 app" : "\(policy.apps.count) apps") }
        if policy.leak.map({ !$0.isEmpty }) == true { what.append("leak protection") }
        let places = policy.domains.count + policy.cidrs.count + policy.asns.count
        if places > 0 { what.append(places == 1 ? "1 site or address" : "\(places) sites or addresses") }
        if what.isEmpty { what.append("nothing chosen yet") }
        let route: String
        switch policy.kind {
        case .tunnel:
            let own = policy.tunnels.isEmpty
                ? nil : "through " + policy.tunnels.map(model.tunnelName).joined(separator: ", then ")
            let routers = model.config.mode == Mode.connected
                ? model.config.routers.filter { !$0.policy(for: policy.id).isEmpty }.map {
                    "at \(RouterPage.title($0)) by its \"\($0.policy(for: policy.id))\""
                } : []
            let parts: [String?] = routers.map { Optional($0) } + [routers.isEmpty ? own : own.map { "elsewhere " + $0 }]
            let said = parts.compactMap { $0 }
            route = (said.isEmpty ? "no tunnel chosen" : said.joined(separator: ", "))
                + (policy.killSwitch == true ? ", kill switch on" : ", kill switch off")
        case .direct: route = "directly"
        case .block: route = "blocked"
        }
        return what.joined(separator: " and ") + ", " + route
    }
}

struct PolicyEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var policy: Policy
    @State private var rules: String
    @State private var leak: Leak
    @State private var choosingApp = false
    @State private var choosingProcess = false
    @State private var saving = false
    @State private var complaint: String?
    private let isNew: Bool

    init(policy: Policy, isNew: Bool) {
        self.isNew = isNew
        _policy = State(initialValue: policy)
        _rules = State(initialValue: PolicyRules.text(of: policy))
        _leak = State(initialValue: policy.leak ?? Leak())
    }

    private var lines: [PolicyRules.Line] { PolicyRules.parse(rules) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $policy.name)
                    Toggle("On", isOn: $policy.enabled)
                }
                route
                rulesSection
                if policy.kind == .tunnel {
                    leakSection
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "New Policy" : "Edit Policy")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(saving || policy.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .frame(minWidth: 580, minHeight: 680)
        .fileImporter(isPresented: $choosingApp, allowedContentTypes: [.applicationBundle, .unixExecutable]) { result in
            if case .success(let url) = result {
                rules = PolicyRules.adding(apps: [url.path(percentEncoded: false).trimmingSuffix("/")], to: rules)
            }
        }
        .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications"))
        .sheet(isPresented: $choosingProcess) {
            ProcessPicker { rule in
                rules = PolicyRules.adding(apps: [rule], to: rules)
            }
        }
    }

    // MARK: Route: the action and the tunnels in priority order

    @ViewBuilder private var route: some View {
        Section {
            Picker("Matching Traffic Goes", selection: $policy.kind) {
                Text("Through a Tunnel").tag(Action.tunnel)
                Text("Directly").tag(Action.direct)
                Text("Nowhere (Blocked)").tag(Action.block)
            }
            if policy.kind == .tunnel {
                if model.config.tunnels.isEmpty {
                    Text("Import a tunnel on the Tunnels page first.")
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(policy.tunnels.enumerated()), id: \.element) { index, id in
                    HStack {
                        Text("\(index + 1).")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 22, alignment: .trailing)
                        Text(model.tunnelName(id))
                        if index == 0 {
                            Text("First Choice")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Move Up", systemImage: "chevron.up") { move(index, by: -1) }
                            .disabled(index == 0)
                        Button("Move Down", systemImage: "chevron.down") { move(index, by: 1) }
                            .disabled(index == policy.tunnels.count - 1)
                        Button("Remove", systemImage: "minus.circle", role: .destructive) {
                            policy.tunnels.remove(at: index)
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
                let unused = model.config.tunnels.filter { !policy.tunnels.contains($0.id) }
                if !unused.isEmpty {
                    Menu("Add Tunnel") {
                        ForEach(unused) { t in
                            Button(t.name) { policy.tunnels.append(t.id) }
                        }
                    }
                    .fixedSize()
                }
                Toggle("Kill Switch", isOn: Binding(
                    get: { policy.killSwitch ?? false },
                    set: { policy.killSwitch = $0 }))
            }
        } header: {
            Text("Route")
        } footer: {
            if policy.kind == .tunnel {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tunnels are tried from the top: the next one is used when the one above it does not work.")
                    Text(policy.killSwitch == true
                        ? "Kill switch on: when no tunnel works, this traffic is blocked. It never goes out without a tunnel, IPv6 and name lookups included."
                        : "Kill switch off: when no tunnel works, this traffic goes out directly, without a tunnel.")
                    if model.config.mode == Mode.connected {
                        Text("On a saved router's network, that router's sheet on the Routers page says which of its policies carries this one.")
                    }
                }
            }
        }
    }

    private func move(_ index: Int, by step: Int) {
        let to = index + step
        guard policy.tunnels.indices.contains(to) else { return }
        policy.tunnels.swapAt(index, to)
    }

    // MARK: Rules: apps, apps left out, sites, networks, addresses

    @ViewBuilder private var rulesSection: some View {
        let parsed = lines
        Section {
            TextEditor(text: $rules)
                .font(.body.monospaced())
                .frame(minHeight: 140)
                .autocorrectionDisabled()
                .accessibilityLabel("Rules")
            RulesPreview(lines: parsed)
            HStack {
                Text(PolicyRules.summary(parsed))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Add App…") { choosingApp = true }
                Button("Add Running Process…") { choosingProcess = true }
            }
            let apps = PolicyRules.appRules(in: rules)
            Toggle(isOn: Binding(
                get: { AppRules.allHaveChildren(apps) },
                set: { rules = PolicyRules.replacingAppRules(in: rules, with: AppRules.setChildren(apps, $0)) })) {
                Text("Include Programs These Apps Start")
                Text("For example the commands run in a terminal, or the tools an editor runs.")
            }
            .disabled(apps.isEmpty)
        } header: {
            Text("Rules")
        } footer: {
            Text("One rule per line. app: an app this policy covers (a path, name:Google Chrome* with wildcards, name:~chrome, name:/regex/, pid:4321), !app: an app it leaves out, example.com a site and its subdomains (.example.com only the subdomains, as on the router), asn:13335 a network, cidr:203.0.113.0/24 or a bare address a range, # a comment. Apps only: everything those apps do. Apps and sites: only those sites in those apps.")
        }
    }

    // MARK: Leak protection, as on the router

    @ViewBuilder private var leakSection: some View {
        Section {
            TextField("DNS Server", text: Binding(get: { leak.dnsServer ?? "" }, set: { leak.dnsServer = $0.isEmpty ? nil : $0 }),
                      prompt: Text("The tunnel's own"))
            Toggle(isOn: flag(\.blockDoT)) {
                Text("Block DNS over TLS")
                Text("Port 853, also DNS over QUIC.")
            }
            Toggle(isOn: flag(\.blockDoH)) {
                Text("Block Known DNS over HTTPS")
                Text("Google, Cloudflare, Quad9 and other public resolvers, as on the router.")
            }
            Toggle(isOn: flag(\.blockQUIC)) {
                Text("Block QUIC")
                Text("UDP 443. Browsers fall back to ordinary HTTPS.")
            }
            Picker("IPv6", selection: Binding(get: { leak.ipv6 ?? "" }, set: { leak.ipv6 = $0.isEmpty ? nil : $0 })) {
                Text("Through the Tunnel").tag("")
                Text("Block").tag("block")
            }
        } header: {
            Text("Leak Protection")
        } footer: {
            Text("These cover this policy's apps (every app when the policy names none), like the router's leak protection covers a policy's devices. Name lookups of this policy's sites always go through the tunnel, to the DNS server above or the one the tunnel's server announces.")
        }
    }

    private func flag(_ key: WritableKeyPath<Leak, Bool?>) -> Binding<Bool> {
        Binding(get: { leak[keyPath: key] ?? false }, set: { leak[keyPath: key] = $0 ? true : nil })
    }

    private func save() {
        var p = policy
        p.name = p.name.trimmingCharacters(in: .whitespaces)
        let parsed = lines
        guard PolicyRules.apply(parsed, to: &p) else {
            complaint = PolicyRules.problems(parsed).first
            return
        }
        p.leak = leak.isEmpty ? nil : leak
        if p.kind != .tunnel {
            p.tunnels = []
            p.killSwitch = nil
            p.leak = nil
        }
        var c = model.config
        if let i = c.policies.firstIndex(where: { $0.id == p.id }) {
            c.policies[i] = p
        } else {
            c.policies.append(p)
        }
        saving = true
        Task {
            complaint = await model.save(c)
            saving = false
            if complaint == nil { dismiss() }
        }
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
