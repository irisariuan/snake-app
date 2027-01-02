#if canImport(SwiftUI)
import SwiftUI

// A rule made from a request, rules tried on one, and what rules changed:
// the same on the Mac and the iPhone.

/// What was changed of a message, part by part: sections of a form.
struct ChangesSections: View {
    let changes: [MessageChange]

    var body: some View {
        ForEach(Array(changes.enumerated()), id: \.offset) { _, c in
            Section {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(c.lines.enumerated()), id: \.offset) { ChangedLine(line: $1) }
                }
                .textSelection(.enabled)
            } header: {
                Text(tr("Changed: \(c.title)"))
            } footer: {
                if c.cut == true { Text("Only the start of the body is known, so more of it may have changed.") }
            }
        }
    }
}

/// Red with − is what came, green with + what was passed on.
private struct ChangedLine: View {
    let line: MessageChange.Line
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch line.kind {
        case "skip":
            note((line.n ?? 0) == 1 ? tr("1 line is the same") : tr("\(line.n ?? 0) lines are the same"))
        case "more":
            note(tr("There are more changes than can be shown."))
        default:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: line.kind == "old" ? "−" : line.kind == "new" ? "+" : " ")
                    .foregroundStyle(tint ?? .secondary)
                    .accessibilityLabel(line.kind == "old" ? tr("Before") : line.kind == "new" ? tr("After") : "")
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout.monospaced())
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((tint ?? .clear).opacity(0.1))
        }
    }

    private func note(_ s: String) -> some View {
        Text(s).font(.caption).foregroundStyle(.secondary).padding(.vertical, 4)
    }

    private var tint: Color? { line.kind == "old" ? .red : line.kind == "new" ? .green : nil }

    private var text: AttributedString {
        var all = AttributedString()
        for p in line.pieces {
            var piece = AttributedString(p.text)
            if p.changed == true, let tint { piece.backgroundColor = tint.opacity(scheme == .dark ? 0.45 : 0.3) }
            all += piece
        }
        return all
    }
}

/// What rules would have done with a request: sections of a form. `texts` are
/// the lines they were tried as, and `content` the content rules.
struct TrialSections: View {
    let trial: RuleTrial
    let texts: [String]
    let content: [ContentRule]
    /// Only this line is spoken of (nil: all that are about the request).
    var only: Int?

    private struct Said: Identifiable {
        let id: Int
        let text: String
        let line: RuleTrial.Line
    }

    private var said: [Said] {
        var out: [Said] = []
        for (i, l) in trial.lines.enumerated() where i < texts.count && (only == nil ? l.counts : only == i) { out.append(Said(id: i, text: texts[i], line: l)) }
        if only == nil {
            for (i, l) in trial.content.enumerated() where i < content.count && l.counts { out.append(Said(id: texts.count + i, text: content[i].title, line: l)) }
        }
        return out
    }

    var body: some View {
        Section {
            Label(trial.outcome, systemImage: trial.blocked != nil ? "nosign" : trial.faked == true || !trial.changes.isEmpty ? "pencil" : "equal.circle")
                .foregroundStyle(trial.blocked != nil ? .red : .primary)
            ForEach(said) { s in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: String(s.text.prefix(200)).escapingControls).font(.callout.monospaced()).lineLimit(2)
                    Text(s.line.words).font(.caption).foregroundStyle(s.line.isWrong ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                }
            }
        } header: {
            Text("Test")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(trial.notes, id: \.self) { Text($0) }
                Text("This is worked out here from what was kept. Nothing is sent.")
            }
        }
        ChangesSections(changes: trial.changes)
    }
}

/// Opens the form for a new rule. A row of a form.
struct NewRuleButton: View {
    let host: any FollowHost
    let exchange: Exchange
    /// The policy that took the connection (nil: none, or not known any more).
    let policy: Int?
    let enabled: Bool
    @State private var open = false
    @State private var saved: SavedRule?

    var body: some View {
        Button("New Rule…", systemImage: "wand.and.stars") { open = true }
            .disabled(!enabled) // not what it opened
            .sheet(isPresented: $open) {
                NewRuleEditor(host: host, exchange: exchange, policy: policy) { saved = $0 }
            }
            .onAppear {
                // For the automatic pictures.
                if ProcessInfo.processInfo.environment["SNAKE_TEST_NEW_RULE"] == "1" { open = true }
            }
        // Not any more when the helper refused it.
        if let saved, let p = host.config.policies.first(where: { $0.id == saved.policy }), saved.lines.allSatisfy(p.hasInTab) {
            Text(Hiss.isNewer(p.domains) ? tr("The rule is in “\(p.name)”.") : tr("The rule is in the MITM tab of “\(p.name)”.")).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// A rule that was just saved, and the policy it is in.
struct SavedRule {
    let policy: Int
    let lines: [String]
}

/// A rule made from a request, with what it would have done with it.
struct NewRuleEditor: View {
    @Environment(\.dismiss) private var dismiss
    let host: any FollowHost
    let exchange: Exchange
    let took: Int?
    let saved: (SavedRule) -> Void

    @State private var form = RuleForm()
    @State private var chosen: Int?
    @State private var made = MadeRule()
    /// Its line, in the version of the chosen policy.
    @State private var lines: [String] = []
    /// What `made` answers: until it is asked again after a change, it is not to be saved.
    @State private var madeFor: Question?
    @State private var trial: RuleTrial?
    /// The lines that were tried, and which of them is the new one.
    @State private var tried: (lines: [String], new: Int) = ([], 0)
    @State private var problem: String?
    /// The answer that the person wrote for a fake: line.
    @State private var answer: FakeResponse?
    @State private var editing: FakeDraft?

    init(host: any FollowHost, exchange: Exchange, policy: Int?, saved: @escaping (SavedRule) -> Void) {
        self.host = host
        self.exchange = exchange
        self.saved = saved
        let all = host.config.policies
        took = all.contains { $0.id == policy } ? policy : nil
        _chosen = State(initialValue: took ?? (all.count == 1 ? all[0].id : nil))
    }

    private var policy: Policy? { host.config.policies.first { $0.id == chosen } }

    private struct Question: Equatable {
        var form: RuleForm
        var chosen: Int?
        var answer: FakeResponse?
        var isHiss: Bool
    }

    private var question: Question { Question(form: form, chosen: chosen, answer: answer, isHiss: policy?.isHiss == true) }

    private func field(_ label: String, _ text: Binding<String>, _ prompt: String) -> some View {
        LabeledContent(label) {
            TextField(text: text, prompt: Text(verbatim: prompt)) { Text(verbatim: label) }
                .labelsHidden().multilineTextAlignment(.trailing).font(.body.monospaced()).asTyped()
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("What It Does", selection: $form.kind) {
                        ForEach(RuleForm.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                } footer: {
                    switch form.kind {
                    case .block: Text("The app gets an answer from Snake that says so, and the site gets nothing.")
                    case .change: Text("Something in what the app sends or the site answers becomes something else.")
                    case .fake: Text("Snake answers in place of the site. You begin with the site’s own answer, if it was kept.")
                    }
                }
                Section {
                    Text(verbatim: exchange.shownMethod + " " + String(exchange.address.prefix(500))).font(.callout.monospaced()).lineLimit(3)
                    Picker("Applies To", selection: $form.whole) {
                        Text("This Address").tag(false)
                        Text("The Whole Site").tag(true)
                    }
                    Toggle(tr("Only \(exchange.shownMethod) Requests"), isOn: Binding(get: { !form.method.isEmpty }, set: { form.method = $0 ? exchange.method : "" }))
                } header: {
                    Text("Which Requests")
                } footer: {
                    if made.wider == true, !form.whole { Text("A rule cannot name this address exactly, so it is also for others that begin the same.") }
                    else if !form.whole { Text("Also for the addresses below it, and whatever stands after the ? in it.") }
                }
                if form.kind == .change { change }
                if form.kind == .fake {
                    Section {
                        Button("Edit the Answer…") { if let f = fake { editing = FakeDraft(f) } }
                            .disabled(fake == nil)
                            .sheet(item: $editing) { d in
                                // Its line is made again here: the address may still change.
                                FakeResponseEditor(helper: host.helper, draft: d, conditions: false, onlyAnswer: true, apps: { _ in EmptyView() }) { answer = $1 }
                            }
                    } footer: {
                        if let f = fake { Text(verbatim: [String(f.status), f.type ?? ""].filter { !$0.isEmpty }.joined(separator: " · ").escapingControls) }
                    }
                }
                Section {
                    Picker("Save In", selection: $chosen) {
                        if chosen == nil { Text("Choose a Policy").tag(Int?.none) }
                        ForEach(host.config.policies) { p in Text(verbatim: p.name).tag(Int?.some(p.id)) }
                    }
                    if !lines.isEmpty {
                        Text(verbatim: String(lines.joined(separator: "\n").prefix(500)).escapingControls).font(.callout.monospaced()).lineLimit(6).textSelection(.enabled)
                    }
                    if let w = made.warning { Label(said(w), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                } header: {
                    Text("The Rule")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let p = policy, p.mitmHeld == true {
                            if Hiss.isNewer(p.domains) { Text("The MITM rules of this policy wait for your yes in its editor, and this one waits with them.") }
                            else { Text("The rules of this policy wait for your yes in its MITM tab, and this one waits with them.") }
                        }
                        if let chosen, chosen != took { Text("Another policy, or none, took the connection of this request. A rule counts only for the connections that its policy takes.") }
                    }
                }
                Complaint(made.error.map { said($0) } ?? problem)
                if let trial { TrialSections(trial: trial, texts: tried.lines, content: [], only: tried.new) }
            }
            .navigationTitle(tr("New Rule"))
            .asSheet()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(lines.isEmpty || policy == nil || madeFor != question) }
            }
        }
        .task(id: question) { await work(question) }
    }

    @ViewBuilder private var change: some View {
        Section {
            Picker("Look At", selection: $form.direction) {
                ForEach(ContentRule.Direction.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Change", selection: $form.what) {
                ForEach(RuleForm.What.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            switch form.what {
            case .text: field(tr("Text to Look For"), $form.find, "")
            case .header: field(tr("Name of the Header"), $form.name, "User-Agent")
            case .field: field(tr("Field"), $form.find, "user.name")
            }
            Toggle("Take It Out", isOn: $form.remove)
            if !form.remove { field(form.what == .header ? tr("New Value") : tr("Replace With"), $form.to, "") }
        } footer: {
            if form.what == .field { Text("Name a field in a field with a dot, as in user.name.") }
        }
    }

    /// The answer of a fake: line: the person's, for the address as it is chosen now.
    private var fake: FakeResponse? { made.fake.map(answered) }

    private func answered(_ from: FakeResponse) -> FakeResponse {
        guard var a = answer else { return from }
        (a.site, a.methods) = (from.site, from.methods)
        return a
    }

    private func work(_ asked: Question) async {
        // While the person types nothing is asked.
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        let incomplete = form.kind == .change && (form.what == .header ? form.name : form.find).isEmpty
        if incomplete {
            (made, lines, trial, problem) = (MadeRule(), [], nil, nil)
            return
        }
        do {
            var m = try await host.helper.makeRule(exchange.id, form)
            try Task.checkCancellation()
            if let from = m.fake {
                do { m.line = try await host.helper.line(of: answered(from)) } catch HelperError.refused(let why) { m.error = why }
            }
            let new = if let line = m.line { try await host.helper.tabLines(for: line, in: policy) } else { [String]() }
            try Task.checkCancellation()
            (made, lines, madeFor) = (m, new, asked)
            problem = nil
            guard let last = new.last else {
                trial = nil
                return
            }
            let own = policy?.adding(new, isFake: m.fake != nil) ?? new
            let all = own + host.config.listLines(policy?.mitmLists ?? [])
            do {
                let t = try await host.helper.tryRules(on: exchange.id, lines: all, content: policy?.content ?? [], of: host.status?.canTryStars == false ? nil : policy)
                try Task.checkCancellation()
                tried = (all, own.lastIndex { $0.trimmingCharacters(in: .whitespaces) == last.trimmingCharacters(in: .whitespaces) } ?? 0)
                trial = t
            } catch {
                // Without a test the rule can still be saved.
                guard !Task.isCancelled else { return }
                trial = nil
                problem = said(error.localizedDescription)
            }
        } catch {
            guard !Task.isCancelled else { return }
            (made, lines, trial) = (MadeRule(), [], nil)
            problem = said(error.localizedDescription)
        }
    }

    private func save() {
        guard !lines.isEmpty, let p = policy, madeFor == question else { return }
        let (new, isFake) = (lines, made.fake != nil)
        host.change(tr("Saving the rule")) { c in
            guard let i = c.policies.firstIndex(where: { $0.id == p.id }) else { return }
            c.policies[i].add(rule: new, isFake: isFake)
        }
        saved(SavedRule(policy: p.id, lines: new))
        dismiss()
    }
}

/// Tries all rules of a policy, as they stand in its MITM tab, on a request.
struct TryRulesButton: View {
    let host: any FollowHost
    /// The tab's text and the policy, saved or not.
    let text: String
    let policy: Policy
    @State private var open = false

    private var known: Bool { host.status?.canTryRules ?? true }

    var body: some View {
        Section {
            Button("Test on a Request…") { open = true }
                .disabled(!known)
                .sheet(isPresented: $open) { RuleTester(helper: host.helper, lines: (Hiss.isHiss(text: text) ? text.components(separatedBy: "\n") : Lines.split(text)) + host.config.listLines(policy.mitmLists), content: policy.content, policy: host.status?.canTryStars == false ? nil : policy) }
        } footer: {
            if known { Text("See what these rules would have done with a request that you already have in Activity. Nothing is sent.") }
            else { Text("The Snake that runs the policies is older and cannot test rules. Update it first.") }
        }
    }
}

private struct RuleTester: View {
    @Environment(\.dismiss) private var dismiss
    let helper: any HelperAPI
    let lines: [String]
    let content: [ContentRule]
    let policy: Policy?
    /// nil: not read yet.
    @State private var kept: [Exchange]?
    @State private var chosen: UInt64?
    @State private var trial: RuleTrial?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let kept, !kept.isEmpty {
                        Picker("Request", selection: $chosen) {
                            ForEach(kept) { e in
                                Text(verbatim: e.shownMethod + " " + String(e.place.prefix(80))).tag(UInt64?.some(e.id))
                            }
                        }
                    } else if kept != nil {
                        Text("There is no request to test with. Switch live traffic on in Activity and open a page of the site.").foregroundStyle(.secondary)
                    } else if problem == nil {
                        ProgressView()
                    }
                }
                Complaint(problem)
                if let trial { TrialSections(trial: trial, texts: lines, content: content) }
            }
            .navigationTitle(tr("Test Rules"))
            .asSheet()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task {
            do {
                let all = try await helper.liveTraffic(after: 0).events.filter { $0.hasContent == true && $0.again != true }
                kept = all.reversed()
                chosen = all.last?.id
            } catch { problem = said(error.localizedDescription) }
        }
        .task(id: chosen) {
            guard let chosen else { return }
            do {
                trial = try await helper.tryRules(on: chosen, lines: lines, content: content, of: policy)
                problem = nil
            } catch {
                guard !Task.isCancelled else { return }
                (trial, problem) = (nil, said(error.localizedDescription))
            }
        }
    }
}
#endif
