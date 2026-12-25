import SnakeKit
import SwiftUI

/// HTTPS interception on this Mac, in the settings: the switch, how it works
/// and the certificate. Which sites are opened and the content rules are in
/// the policies, and what goes through is on the Activity page. The window
/// reads the state.
struct InterceptionSettings: View {
    @Environment(AppModel.self) private var model
    let state: InterceptionState
    @State private var renewing = false
    /// macOS is asking for the password.
    @State private var asking = false

    private var known: Bool { model.status?.knows("mitm") ?? true }
    private var settings: Interception { model.config.intercepts }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { settings.isOn }, set: { on in change(tr("Switching HTTPS interception")) { $0.isOn = on } })) {
                Text("Intercept HTTPS")
                Text(known ? tr("Snake opens the secure connections to the sites in the MITM tabs of your policies, so that you can look into them and change them.")
                     : tr("The Snake that runs the policies is older and would not keep this. Update it first."))
            }
            if let problem = state.status?.problem ?? state.problem, known, model.status != nil {
                Label(said(problem), systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if settings.isOn { InterceptionOptions(config: settings, status: model.status, change: change) }
        } header: {
            Text("HTTPS Interception")
        } footer: {
            if settings.isOn {
                Text("Between the app and Snake the connection is secured with a certificate that only this Mac has, and between Snake and the site with the site’s own. Snake checks that one against the certificates that macOS trusts, and does less than a browser: it does not look up whether it was revoked.")
            }
        }
        .disabled(!known || model.status == nil)
        // Off, there is only something to do while macOS still trusts it.
        if let a = state.authority, settings.isOn || state.trusted == true || asking { certificate(a) }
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
                .confirmationDialog("Make a new certificate?", isPresented: $renewing) {
                    Button("Make a New Certificate") { renew() }
                } message: {
                    Text("The one there is stops working at once. macOS has to trust the new one before sites open again.")
                }
        } header: {
            Text("Certificate for HTTPS Interception")
        } footer: {
            Text("Apps refuse intercepted sites until macOS trusts the certificate. Its key never leaves this Mac. Stop trusting it when you no longer use interception. Firefox reads what macOS trusts only when it starts: quit it and open it again. If it still refuses, choose Ask Again under Not Intercepted in Activity.")
        }
    }

    private func change(_ what: String, _ edit: (inout Interception) -> Void) {
        var c = model.config
        edit(&c.intercepts)
        model.apply(c, what: what)
    }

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
