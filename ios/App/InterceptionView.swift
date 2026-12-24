import Network
import SnakeMobile
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// HTTPS interception on this device: the sites, the certificate, the
/// content rules and the live traffic.
struct InterceptionView: View {
    @Environment(AppModel.self) private var model
    @State private var state = InterceptionState()
    @State private var editingRule: ContentRuleDraft?
    @State private var editingSites: SitesDraft?
    @State private var renewing = false
    @State private var showLive = false
    @State private var shownForTest = false
    /// Hands the certificate to Safari.
    @State private var handover: ProfileHandover?

    private struct SitesDraft: Identifiable {
        let id = UUID()
        let text: String
    }

    private var known: Bool { model.status?.knows("mitm") ?? true }
    private var settings: Interception { model.config.intercepts }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { settings.isOn }, set: { on in change(tr("Switching HTTPS interception")) { $0.isOn = on } })) {
                    Text("Intercept HTTPS")
                    Text(known ? tr("Snake opens the secure connections to the sites you list, so that you can look into them and change them.")
                         : tr("The Snake that runs the policies is older and would not keep this. Update it first."))
                }
                if let problem = state.status?.problem ?? state.problem, known {
                    Label(said(problem).sentence, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            } footer: {
                Text("Between the app and Snake the connection is secured with a certificate that only this \(deviceName) has, and between Snake and the site with the site’s own. Snake checks that one against the certificates that iOS trusts, and does less than Safari: it does not look up whether it was revoked. With iCloud Private Relay on, Snake does not see Safari’s connections.")
            }
            if let a = state.authority { certificate(a) }
            InterceptionSettings(config: settings, knowsRules: model.status?.knows("mitm_rules") ?? true, change: change, editSites: editSites, editRule: { editingRule = $0 },
                                 live: Button("Live Traffic") { showLive = true })
            LeftAloneSection(state: state) {
                Task { if let why = await state.askAgain(model.helper) { model.alert = why.sentence } }
            }
        }
        .disabled(!known)
        .navigationTitle("HTTPS Interception")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showLive) {
            LiveTrafficView(helper: model.helper, nothing: settings.isOn ? nil : tr("HTTPS interception is off.")) { AnyView($0.holdsNotices()) }
                .navigationTitle("Live Traffic")
                .navigationBarTitleDisplayMode(.inline)
        }
        .polling { if known, model.status != nil { await state.read(model.helper, here: !model.demo) } }
        .sheet(item: $editingRule) { ContentRuleSheet(draft: $0) }
        .sheet(item: $editingSites) { InterceptedSitesSheet(text: $0.text) }
        .confirmationDialog("Make a new certificate?", isPresented: $renewing, titleVisibility: .visible) {
            Button("Make a New Certificate") {
                Task { if let why = await state.renew(model.helper) { model.alert = why.sentence } }
            }
        } message: {
            Text("The one there is stops working at once: remove its profile in Settings, then install the new one.")
        }
        .task {
            // SNAKE_OPEN=interception-… opens a sheet or the live view (for pictures).
            guard !shownForTest, let rule = settings.rules.first else { return }
            shownForTest = true
            let open = ProcessInfo.processInfo.environment["SNAKE_OPEN"]
            guard open?.hasPrefix("interception-") == true else { return }
            try? await Task.sleep(for: .seconds(1))
            switch open {
            case "interception-rule": editingRule = ContentRuleDraft(rule, old: rule)
            case "interception-sites": editSites()
            default: showLive = true
            }
        }
    }

    private func certificate(_ a: Authority) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 2) {
                switch state.trusted {
                case true?: Label("iOS trusts the certificate", systemImage: "checkmark.seal")
                case false?: Label("iOS does not trust the certificate yet", systemImage: "exclamationmark.triangle")
                case nil: Text("Certificate")
                }
                Text(a.info.subject).font(.caption).foregroundStyle(.secondary)
            }
            if state.trusted != true {
                Button("1. Download the Profile in Safari") { download(a) }
                    .disabled(model.demo)
                Text("If another browser opens than Safari, share the profile to yourself by email instead, and open it in Mail.")
                Text("2. Open Settings, tap Profile Downloaded and then Install, within 8 minutes.")
                Text("3. In Settings, open General > About > Certificate Trust Settings and switch \(a.info.subject) on.")
            }
            ShareLink(item: ProfileFile(text: a.profile), preview: SharePreview(a.info.subject)) {
                Label("Share the Profile", systemImage: "square.and.arrow.up")
            }
            LabeledContent("Valid Until") { Text(a.info.notAfter, format: .dateTime.year().month().day()) }
            Button("New Certificate…") { renewing = true }
                .disabled(state.renewing)
        } header: {
            Text("Certificate")
        } footer: {
            Text("Apps refuse intercepted sites until iOS trusts the certificate. Its key never leaves this \(deviceName). To stop trusting it, remove the profile in Settings > General > VPN & Device Management.")
        }
    }

    private func change(_ what: String, _ edit: (inout Interception) -> Void) {
        var c = model.config
        edit(&c.intercepts)
        model.apply(c, what: what)
    }

    private func editSites() { editingSites = SitesDraft(text: settings.list.joined(separator: "\n")) }

    private func download(_ a: Authority) {
        let h = ProfileHandover(a.profile)
        handover = h
        Task {
            guard let url = await h.start(), await UIApplication.shared.open(url) else {
                h.stop()
                model.alert = tr("Safari could not be opened. Share the profile instead, for example to yourself by email, and open it there.")
                return
            }
        }
    }
}

/// The certificate's profile as a file.
private struct ProfileFile: Transferable {
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: UTType(filenameExtension: "mobileconfig") ?? .xml) { Data($0.text.utf8) }
            .suggestedFileName("Snake.mobileconfig")
    }
}

/// Serves the profile to Safari, which hands it to Settings: an app cannot
/// install one ("download it from a website or an email message",
/// https://support.apple.com/en-us/102400). Only this device reaches it, at
/// an address nobody else knows, for a minute. There is no secret in it.
@MainActor
final class ProfileHandover {
    private let body: Data
    private let path = "/" + UUID().uuidString + "/Snake.mobileconfig"
    private var listener: NWListener?
    /// Safari comes to the front, so this app is in the background.
    private var time: BackgroundTime?

    init(_ profile: String) { body = Data(profile.utf8) }

    /// The address to open (nil: it cannot be served).
    func start() async -> URL? {
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        guard let l = try? NWListener(using: p) else { return nil }
        listener = l
        let answer = Self.answer(body)
        let asked = Data("GET \(path) ".utf8)
        l.newConnectionHandler = { c in
            c.start(queue: .main)
            c.receive(minimumIncompleteLength: asked.count, maximumLength: 16 << 10) { data, _, _, _ in
                guard data?.starts(with: asked) == true else { return c.cancel() }
                c.send(content: answer, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
            }
        }
        time = BackgroundTime(for: "Hand the certificate to Safari")
        let port: UInt16? = await withCheckedContinuation { done in
            let once = Once(done)
            l.stateUpdateHandler = { [weak l] s in
                switch s {
                case .ready: once.resume(l?.port?.rawValue)
                case .failed, .waiting, .cancelled: once.resume(nil)
                default: break
                }
            }
            l.start(queue: .main)
        }
        Task {
            try? await Task.sleep(for: .seconds(60))
            stop()
        }
        return port.flatMap { URL(string: "http://127.0.0.1:\($0)\(path)") }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        time?.end()
    }

    private static func answer(_ body: Data) -> Data {
        let head = [
            "HTTP/1.1 200 OK",
            "Content-Type:application/x-apple-aspen-config",
            "Content-Disposition:attachment;filename=Snake.mobileconfig",
            "Content-Length:\(body.count)",
            "Cache-Control:no-store",
            "Connection:close",
        ]
        return Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body
    }

    /// The listener may say more than once how it is; all on the main queue.
    private final class Once: @unchecked Sendable {
        private var done: CheckedContinuation<UInt16?, Never>?
        init(_ done: CheckedContinuation<UInt16?, Never>) { self.done = done }
        func resume(_ port: UInt16?) {
            done?.resume(returning: port)
            done = nil
        }
    }
}

/// The content rule editor with what it needs of the app.
struct ContentRuleSheet: View {
    @Environment(AppModel.self) private var model
    let draft: ContentRuleDraft
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?

    var body: some View {
        ContentRuleEditor(draft: draft) { _ in EmptyView() } save: { typed in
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
        .holdsNotices()
    }
}

struct InterceptedSitesSheet: View {
    @Environment(AppModel.self) private var model
    let text: String
    @State private var base: ClientConfig?

    var body: some View {
        InterceptedSitesEditor(text: text) { rules in
            RuleEditor(text: rules, mode: .intercept, label: tr("Sites"), placeholder: "example.com")
            if rules.wrappedValue.range(of: #"(?m)^\s*\w+\s*\[([^\]]*;)?\s*app\s*="#, options: [.regularExpression, .caseInsensitive]) != nil {
                Text(verbatim: "app=: " + tr("iOS does not tell Snake which app a connection is from."))
                    .font(.caption).foregroundStyle(.secondary)
            }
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
        .holdsNotices()
    }
}
