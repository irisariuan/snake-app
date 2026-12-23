import SwiftUI
import SnakeKit

/// Settings for every policy, edited in place like System Settings: a
/// change is saved a moment after the last edit (so typing a DNS server
/// does not send every letter), or at once when the page is left.
/// Tunnels, kill switch and leak protection are what folders and
/// policies inherit; encrypted DNS covers the Mac.
struct AllAppsPage: View {
    @Environment(AppModel.self) private var model
    /// The page's copy while a change waits to be saved; nil otherwise.
    /// Only the page's own settings are read from it (withDefaults).
    @State private var held: ClientConfig?
    /// What is typed about the DNS server: saved once it is a whole setting.
    @State private var dnsDraft = DNSDraft()
    /// The model keeps the same copy, so a quit within the 0.8 s can
    /// still save it (AppModel.saveShownAndWait).
    private var draft: ClientConfig? {
        get { held }
        nonmutating set {
            held = newValue
            model.holdDefaults(newValue)
        }
    }
    /// The newest copy handed to a save that has not answered yet. In
    /// the model: a page shown again sees what the one before handed over.
    private var sending: ClientConfig? { model.defaultsSending }

    var body: some View {
        Group {
            if model.status == nil {
                HelperMissing()
            } else {
                Form {
                    Section {
                        TunnelListEditor(tunnels: setting(\.tunnels, empty: []), missing: global(\.missing), inherited: [])
                        TriPicker(title: tr("Kill Switch"), value: global(\.killSwitch), inherited: nil)
                    } header: {
                        Text("Tunnels")
                    } footer: {
                        Text("For policies that choose no tunnels of their own. With the kill switch on, their traffic is blocked while none of these tunnels works.")
                    }
                    Section {
                        LeakEditor(leak: setting(\.leak, empty: Leak()), inherited: nil, draft: $dnsDraft)
                    } header: {
                        Text("Leak Protection")
                    } footer: {
                        Text("For policies and folders that set none of their own. A policy's own setting wins over its folder's, and a folder's over these.")
                    }
                    Section {
                        Picker("Other Lookups Go", selection: Binding(
                            get: { current.otherDNS ?? "" },
                            set: { var c = current; c.otherDNS = $0.isEmpty ? nil : $0; draft = c })) {
                            Text("Directly").tag("")
                            ForEach(current.tunnels, id: \.id) { t in
                                Text("Through \(t.label)").tag(t.id)
                            }
                        }
                    } header: {
                        Text("DNS Lookups")
                    } footer: {
                        Text("A lookup follows the policy of the app that asked and the name it asked for\(model.computer == nil ? tr(" (macOS tells which app a lookup is for, also when the system looks it up on the app's behalf)") : ""). Lookups no policy takes, and those the system makes for itself, go where you choose here, except where a saved router carries the traffic. If that tunnel cannot answer, they go directly.")
                    }
                    Section {
                        dnsPicker(tr("DNS over TLS"), \.dotMode)
                        dnsPicker(tr("Known DNS over HTTPS"), \.dohMode)
                        Toggle(isOn: config(\.canaryOn)) {
                            Text("Ask Firefox and iCloud Private Relay to Use Plain DNS")
                            Text("Answers \(EncryptedDNS.canaryNames.joined(separator: ", ")) with \"no such name\".")
                        }
                        let known = model.status?.knows("sniff_sni") ?? true
                        Toggle(isOn: config(\.readsServerNames)) {
                            Text("Recognise Sites by Server Name")
                            Text(known ? tr("For apps that use their own encrypted DNS: Snake reads the site's name where a secure connection begins (port 443). Sites that hide their name (ECH) are not recognised.")
                                 : tr("The Snake that runs the policies is older and would not keep this. Update it first."))
                        }
                        .disabled(!known)
                    } header: {
                        Text("Encrypted DNS")
                    } footer: {
                        Text("Blocked, apps fall back to plain DNS, which Snake answers itself through the tunnel a name's policy picks. Set by Each Policy uses the leak protection of the policy that covers the app. A choice made in a policy or folder wins over these.")
                    }
                }
                .formStyle(.grouped)
            }
        }
        .navigationTitle(model.title(.allApps))
        .task(id: draft) {
            // Saves 0.8 s after the last change; a refusal shows in the
            // app's alert and the page goes back to the saved settings.
            guard let d = draft else { return }
            try? await Task.sleep(for: .milliseconds(800))
            // Cancelled by a newer change, which saves in its turn, or
            // because the page went away, which saves in onDisappear.
            guard !Task.isCancelled else { return }
            // Taken by a restart's save meanwhile (AppModel.saveWaiting),
            // which tells a refusal itself.
            guard model.defaultsDraft != nil else {
                held = nil
                return
            }
            let turn = model.handDefaults(d)
            let written = model.defaultsWrites
            let complaint = await Self.save(d, model)
            // The page's copy, unless the model let go of it meanwhile
            // (an older page's refusal or a restart took it): the page
            // hears of that in its next update, after this runs.
            let now = model.defaultsDraft == nil ? nil : draft
            // A refusal takes a newer edit with it (DefaultPage.after).
            let end = DefaultPage.after(sent: d, complaint: complaint, draft: now, sending: sending)
            model.defaultsAnswered(turn)
            if draft != end.draft { draft = end.draft }
            var text = end.alert
            // Left and shown again meanwhile: the edit made on the new
            // page goes too (this page's own edit went just above).
            if complaint != nil, let newer = model.undoDefaults(since: written) {
                text = DefaultPage.after(sent: d, complaint: complaint, draft: newer, sending: nil).alert
            }
            if let text { Self.tell(text, model) }
        }
        .onChange(of: model.defaultsUndone) {
            // An older page's refused save took this page's edit with it
            // (the model let go of its copy already).
            held = nil
        }
        .onDisappear {
            // Left before the 0.8 s were over: saved now, where the
            // change was dropped without a word before.
            guard let d = draft else { return }
            // Only the page's copy goes: the model keeps its copy until
            // the save below has answered, for a quit right now.
            held = nil
            // Taken by a restart's save already.
            guard model.defaultsDraft != nil else { return }
            // Handed to a save already: that save's task tells a refusal.
            guard d != sending else {
                model.holdDefaults(nil)
                return
            }
            let model = self.model
            let written = model.defaultsWrites
            // In line from here: a refusal before it counts it already,
            // so it is not also told as an edit made since.
            let turn = model.handDefaults(d)
            Task {
                let complaint = await Self.save(d, model)
                // Answered before the check below: the refused copy is
                // not in line any more, so an equal edit made since goes.
                model.defaultsAnswered(turn)
                // The page is back and was edited meanwhile, on top of
                // this copy: a refusal takes that edit with it, as it
                // does on a page that stays (DefaultPage.newerOnTop).
                let newer = complaint == nil ? nil : model.undoDefaults(since: written)
                // Unless the page is back and was edited meanwhile.
                if model.defaultsWrites == written { model.holdDefaults(nil) }
                if let text = DefaultPage.after(sent: d, complaint: complaint, draft: newer, sending: nil).alert {
                    Self.tell(text, model)
                }
            }
        }
    }

    /// Saves the page's settings on top of the configuration as it is
    /// now, so a change made elsewhere meanwhile is kept. Returns the
    /// helper's complaint, nil when saved (or nothing to save).
    @MainActor
    private static func save(_ page: ClientConfig, _ model: AppModel) async -> String? {
        let new = model.config.withDefaults(of: page)
        guard new != model.config else { return nil }
        return await model.save(new)
    }

    @MainActor
    private static func tell(_ complaint: String, _ model: AppModel) {
        model.alert = complaint
    }

    private var current: ClientConfig { draft.map { model.config.withDefaults(of: $0) } ?? model.config }

    private func config<V>(_ path: WritableKeyPath<ClientConfig, V>) -> Binding<V> {
        Binding(get: { current[keyPath: path] },
                set: { var c = current; c[keyPath: path] = $0; draft = c })
    }

    private func global<V>(_ path: WritableKeyPath<PolicySettings, V>) -> Binding<V> {
        Binding(get: { (current.global ?? PolicySettings())[keyPath: path] },
                set: {
                    var c = current
                    var g = c.global ?? PolicySettings()
                    g[keyPath: path] = $0
                    c.global = g.isEmpty ? nil : g
                    draft = c
                })
    }

    /// An optional setting shown as a plain value: empty means unset.
    private func setting<V: Equatable>(_ path: WritableKeyPath<PolicySettings, V?>, empty: V) -> Binding<V> {
        let inner = global(path)
        return Binding(get: { inner.wrappedValue ?? empty },
                       set: { inner.wrappedValue = $0 == empty ? nil : $0 })
    }

    private func dnsPicker(_ title: String, _ path: WritableKeyPath<ClientConfig, EncryptedDNS.Mode>) -> some View {
        Picker(title, selection: config(path)) {
            Text("Set by Each Policy").tag(EncryptedDNS.Mode.policy)
            Text("Block for All Apps").tag(EncryptedDNS.Mode.always)
            Text("Allow for All Apps").tag(EncryptedDNS.Mode.never)
        }
    }
}
