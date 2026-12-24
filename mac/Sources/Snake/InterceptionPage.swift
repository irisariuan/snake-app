import SnakeKit
import SwiftUI

/// HTTPS interception on this Mac: the sites, the certificate, the content
/// rules and the live traffic.
struct InterceptionPage: View {
    @Environment(AppModel.self) private var model
    @State private var state = InterceptionState()
    @State private var editingRule: ContentRuleDraft?
    @State private var editingSites: SitesDraft?
    @State private var renewing = false
    /// macOS is asking for the password.
    @State private var asking = false
    @State private var path: [Place] = []
    @State private var shownForTest = false

    private enum Place: Hashable { case live }

    private struct SitesDraft: Identifiable {
        let id = UUID()
        let text: String
    }

    private var known: Bool { model.status?.knows("mitm") ?? true }
    private var settings: Interception { model.config.intercepts }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.status == nil {
                    HelperMissing()
                } else {
                    form
                }
            }
            .navigationTitle(model.title(.interception))
            .navigationDestination(for: Place.self) { _ in
                LiveTrafficView(helper: model.helper, nothing: settings.isOn ? nil : tr("HTTPS interception is off."))
                    .navigationTitle("Live Traffic")
            }
        }
        .task {
            while !Task.isCancelled {
                if known, model.status != nil { await state.read(model.helper, here: !model.demo) }
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .sheet(item: $editingRule) { ContentRuleSheet(draft: $0) }
        .sheet(item: $editingSites) { InterceptedSitesSheet(text: $0.text) }
        .confirmationDialog("Make a new certificate?", isPresented: $renewing) {
            Button("Make a New Certificate") { renew() }
        } message: {
            Text("The one there is stops working at once. macOS has to trust the new one before sites open again.")
        }
        .onChange(of: model.reopen, initial: true) {
            // "Edit Again" after a refused save.
            switch model.reopen?.draft {
            case .contentRule(let draft)?: editingRule = draft
            case .interceptedSites(let text)?: editingSites = SitesDraft(text: text)
            default: return
            }
            model.reopen = nil
        }
        .onChange(of: settings.rules.count, initial: true) {
            // SNAKE_TEST_EDIT=interception-… opens a sheet or the live view (for pictures).
            guard !shownForTest, let rule = settings.rules.first else { return }
            switch ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] {
            case "interception-rule": editingRule = ContentRuleDraft(rule, old: rule)
            case "interception-sites": editSites()
            case "interception-live", "interception-request", "interception-picture": path = [.live]
            default: return
            }
            shownForTest = true
        }
    }

    private var form: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { settings.isOn }, set: { on in change(tr("Switching HTTPS interception")) { $0.isOn = on } })) {
                    Text("Intercept HTTPS")
                    Text(known ? tr("Snake opens the secure connections to the sites you list, so that you can look into them and change them.")
                         : tr("The Snake that runs the policies is older and would not keep this. Update it first."))
                }
                if let problem = state.status?.problem ?? state.problem, known {
                    Label(said(problem), systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            } footer: {
                Text("Between the app and Snake the connection is secured with a certificate that only this Mac has, and between Snake and the site with the site’s own. Snake checks that one against the certificates that macOS trusts, and does less than a browser: it does not look up whether it was revoked.")
            }
            if let a = state.authority { certificate(a) }
            InterceptionSettings(config: settings, knowsRules: model.status?.knows("mitm_rules") ?? true, change: change, editSites: editSites, editRule: { editingRule = $0 },
                                 live: NavigationLink("Live Traffic", value: Place.live))
            LeftAloneSection(state: state) {
                Task { if let why = await state.askAgain(model.helper) { model.tell(why) } }
            }
        }
        .formStyle(.grouped)
        .disabled(!known)
    }

    private func certificate(_ a: Authority) -> some View {
        Section {
            LabeledContent {
                if state.trusted == true {
                    Button("Stop Trusting…") { stopTrusting(a) }
                } else {
                    Button("Trust…") { trust(a) }
                }
            } label: {
                switch state.trusted {
                case true?: Label("macOS trusts the certificate", systemImage: "checkmark.seal")
                case false?: Label("macOS does not trust the certificate yet", systemImage: "exclamationmark.triangle")
                case nil: Text("Certificate")
                }
                Text(a.info.subject)
            }
            .disabled(asking || state.renewing || model.demo)
            LabeledContent("Fingerprint") { Text(verbatim: a.info.fingerprint).font(.caption.monospaced()).textSelection(.enabled) }
            LabeledContent("Valid Until") { Text(a.info.notAfter, format: .dateTime.year().month().day()) }
            Button("New Certificate…") { renewing = true }
                .disabled(asking || state.renewing)
        } header: {
            Text("Certificate")
        } footer: {
            Text("Apps refuse intercepted sites until macOS trusts the certificate. Its key never leaves this Mac. Stop trusting it when you no longer use interception. Firefox reads what macOS trusts only when it starts: quit it and open it again. If it still refuses, choose Ask Again.")
        }
    }

    private func change(_ what: String, _ edit: (inout Interception) -> Void) {
        var c = model.config
        edit(&c.intercepts)
        model.apply(c, what: what)
    }

    private func editSites() { editingSites = SitesDraft(text: settings.list.joined(separator: "\n")) }

    private func trust(_ a: Authority) {
        asking = true
        Task {
            let why = await a.trust()
            asking = false
            if let why {
                if !why.isEmpty { model.tell(tr("The certificate is not trusted: \(why)")) }
                return
            }
            state.trustChanged(to: true)
            // Apps that refused it before are left alone otherwise.
            if let why = await state.askAgain(model.helper) { model.tell(why) }
        }
    }

    private func stopTrusting(_ a: Authority) {
        asking = true
        Task {
            let why = await a.distrust()
            asking = false
            if why == nil { state.trustChanged(to: false) } else if let why, !why.isEmpty { model.tell(tr("The certificate is still trusted: \(why)")) }
        }
    }

    private func renew() {
        let (old, trusted) = (state.authority, state.trusted == true)
        Task {
            if let why = await state.renew(model.helper) { return model.tell(why) }
            // The old one is of no use to anyone now.
            guard trusted, let old, !model.demo else { return }
            asking = true
            let why = await old.distrust()
            asking = false
            if let why, !why.isEmpty { model.tell(tr("The old certificate is still trusted: \(why)")) }
        }
    }
}

/// The content rule editor with what it needs of the app.
private struct ContentRuleSheet: View {
    @Environment(AppModel.self) private var model
    let draft: ContentRuleDraft
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?

    var body: some View {
        ContentRuleEditor(draft: draft) { apps in
            Section {
                RuleEditor(text: apps, mode: .apps, label: tr("Apps"), placeholder: "app:/Applications/Safari.app")
            } header: {
                Text("Apps")
            } footer: {
                Text("One app per line, as in a policy. Empty: every app.")
            }
        } save: { typed in
            if let old = draft.old, let changed = model.changedElsewhere(&base, { c in
                var part = ClientConfig()
                part.intercepts.rules = c.intercepts.rules.filter { $0 == old }
                return part
            }) {
                return changed
            }
            var c = model.config
            c.intercepts.save(typed.rule, replacing: draft.old)
            model.apply(c, what: tr("Saving “\(typed.rule.title)”"), draft: .contentRule(typed), base: base)
            return nil
        }
        .onAppear { if base == nil { base = model.editorBase() } }
    }
}

private struct InterceptedSitesSheet: View {
    @Environment(AppModel.self) private var model
    let text: String
    @State private var base: ClientConfig?

    var body: some View {
        InterceptedSitesEditor(text: text) { rules in
            RuleEditor(text: rules, mode: .intercept, label: tr("Sites"), placeholder: "example.com")
        } save: { typed in
            if let changed = model.changedElsewhere(&base, { c in
                var part = ClientConfig()
                part.intercepts.domains = c.intercepts.list
                return part
            }) {
                return changed
            }
            var c = model.config
            c.intercepts.setList(typed)
            model.apply(c, what: tr("Saving the intercepted sites"), draft: .interceptedSites(typed), base: base)
            return nil
        }
        .onAppear { if base == nil { base = model.editorBase() } }
    }
}
