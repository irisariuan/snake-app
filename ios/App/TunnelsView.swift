import SnakeMobile
import SwiftUI
import UniformTypeIdentifiers

struct TunnelsView: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false
    @State private var pasting = false
    @State private var editing: Tunnel?
    @State private var deleting: Tunnel?

    var body: some View {
        Group {
            if model.status == nil {
                CoreMissing()
            } else if model.config.tunnels.isEmpty {
                ContentUnavailableView {
                    Label("No Tunnels", systemImage: "lock.shield")
                } description: {
                    Text("Import a WireGuard (.conf) or OpenVPN (.ovpn) file. Its keys stay on this \(deviceName).")
                } actions: {
                    Button("Import a File") { importing = true }
                    Button("Paste a Configuration") { pasting = true }
                }
            } else {
                List {
                    Section {
                        ForEach(model.config.tunnels) { tunnel in
                            TunnelRow(tunnel: tunnel, status: model.status?.tunnels.first { $0.id == tunnel.id }) {
                                editing = tunnel
                            }
                            .swipeActions {
                                Button("Delete", role: .destructive) { deleting = tunnel }
                            }
                        }
                    } footer: {
                        Text("A tunnel connects when a policy that is switched on uses it and Snake is on.")
                    }
                }
            }
        }
        .navigationTitle("Tunnels")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Add Tunnel", systemImage: "plus") {
                    Button("Import a File", systemImage: "doc") { importing = true }
                    Button("Paste a Configuration", systemImage: "doc.on.clipboard") { pasting = true }
                }
                .disabled(model.status == nil)
            }
        }
        // Tunnel files have no registered type of their own, so any
        // file can be picked; the name's ending says which kind it is.
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .text], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): add(urls)
            case .failure(let error): model.alert = error.localizedDescription
            }
        }
        .sheet(isPresented: $pasting) { PasteSheet { name, text in add(name: name, text: text) } }
        .sheet(item: $editing) { tunnel in TunnelEditor(tunnel: tunnel) }
        .confirmationDialog(
            "Delete the tunnel “\(deleting?.name ?? "")”?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { tunnel in
            if model.config.policies(using: tunnel.id).isEmpty {
                Button("Delete", role: .destructive) {
                    var c = model.config
                    c.tunnels.removeAll { $0.id == tunnel.id }
                    model.apply(c)
                }
            }
        } message: { tunnel in
            let users = model.config.policies(using: tunnel.id)
            if users.isEmpty {
                Text("Its keys are removed from this \(deviceName).")
            } else {
                Text("It is used by: \(users.joined(separator: ", ")). Take it out of those policies first.")
            }
        }
    }

    private func add(_ urls: [URL]) {
        var c = model.config
        var last: Tunnel?
        for url in urls {
            // Apple: a picked file is only readable between these two calls.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                model.alert = "\(url.lastPathComponent) could not be read as text."
                continue
            }
            last = c.addTunnel(fileName: url.lastPathComponent, text: text)
        }
        guard let last else { return }
        finish(c, last)
    }

    private func add(name: String, text: String) {
        var c = model.config
        // An OpenVPN profile has a "remote" or "client" line; WireGuard has [Interface].
        let ovpn = !text.contains("[Interface]")
        let t = c.addTunnel(fileName: name + (ovpn ? ".ovpn" : ".conf"), text: text)
        finish(c, t)
    }

    private func finish(_ c: ClientConfig, _ last: Tunnel) {
        Task {
            if let complaint = await model.save(c) {
                model.alert = complaint
            } else if last.missesSignIn {
                editing = last
            }
        }
    }
}

struct TunnelRow: View {
    @Environment(AppModel.self) private var model
    let tunnel: Tunnel
    let status: TunnelStatus?
    let edit: () -> Void

    var body: some View {
        HStack {
            Button(action: edit) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tunnel.name).foregroundStyle(.primary)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Toggle("On", isOn: Binding(
                get: { tunnel.enabled },
                set: { on in
                    var c = model.config
                    if let i = c.tunnels.firstIndex(where: { $0.id == tunnel.id }) {
                        c.tunnels[i].enabled = on
                        model.apply(c)
                    }
                }))
            .labelsHidden()
        }
    }

    private var detail: String {
        let kind = tunnel.isOpenVPN ? "OpenVPN" : "WireGuard"
        if tunnel.missesSignIn { return "\(kind), needs a user name and password" }
        if tunnel.isOpenVPN, model.status?.openvpn == false {
            return "OpenVPN, not supported by this build yet"
        }
        guard model.routing, let status else { return kind }
        if status.running {
            return "\(kind), \(status.shortState), \(status.rx.byteText) in, \(status.tx.byteText) out"
        }
        if model.config.policies(using: tunnel.id).isEmpty { return "\(kind), not used by a policy" }
        return "\(kind), \(status.shortState)"
    }
}

struct TunnelEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var tunnel: Tunnel
    @State private var username: String
    @State private var password: String
    @State private var complaint: String?
    @State private var saving = false

    init(tunnel: Tunnel) {
        _tunnel = State(initialValue: tunnel)
        _username = State(initialValue: tunnel.username ?? "")
        _password = State(initialValue: tunnel.password ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $tunnel.name)
                    LabeledContent("Kind", value: tunnel.kindName)
                }
                if tunnel.isOpenVPN {
                    Section {
                        TextField("User Name", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.username)
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                    } header: {
                        Text("Sign-In")
                    } footer: {
                        Text(tunnel.asksForSignIn
                            ? "This profile asks for a user name and password."
                            : "Only needed when the server asks for them.")
                    }
                }
                if !tunnel.isSnakey {
                    Section {
                        TextEditor(text: $tunnel.conf)
                            .font(.footnote.monospaced())
                            .frame(minHeight: 180)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityLabel("Profile")
                    } header: {
                        Text("Profile")
                    } footer: {
                        Text("The tunnel's configuration as imported. It holds this tunnel's keys. The core checks it when you save.")
                    }
                }
                Section {
                    let users = model.config.policies(using: tunnel.id)
                    Text(users.isEmpty ? "No policy uses this tunnel yet." : users.joined(separator: ", "))
                        .foregroundStyle(users.isEmpty ? .secondary : .primary)
                } header: {
                    Text("Used by")
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Tunnel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(saving || tunnel.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        var t = tunnel
        t.name = t.name.trimmingCharacters(in: .whitespaces)
        t.username = username.isEmpty ? nil : username
        t.password = password.isEmpty ? nil : password
        if !t.isSnakey { t.conf = TunnelProfile.tidied(t.conf) }
        var c = model.config
        guard let i = c.tunnels.firstIndex(where: { $0.id == t.id }) else { return }
        c.tunnels[i] = t
        saving = true
        Task {
            complaint = await model.save(c)
            saving = false
            if complaint == nil { dismiss() }
        }
    }
}

/// Adding a tunnel from text: a configuration copied from a mail, a
/// note or a provider's web page.
struct PasteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var text = ""
    let add: (String, String) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                }
                Section {
                    TextEditor(text: $text)
                        .font(.footnote.monospaced())
                        .frame(minHeight: 220)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    PasteButton(payloadType: String.self) { strings in
                        if let first = strings.first { text = first }
                    }
                } header: {
                    Text("Configuration")
                } footer: {
                    Text("The text of a WireGuard .conf or an OpenVPN .ovpn file.")
                }
            }
            .navigationTitle("Paste a Configuration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        add(name.trimmingCharacters(in: .whitespaces), text)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty
                        || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
