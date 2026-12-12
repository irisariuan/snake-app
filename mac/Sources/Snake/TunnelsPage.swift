import SnakeKit
import SwiftUI
import UniformTypeIdentifiers

struct TunnelsPage: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false
    @State private var deleting: Tunnel?
    @State private var editing: Tunnel?

    var body: some View {
        Group {
            if model.status == nil {
                HelperMissing()
            } else if model.config.tunnels.isEmpty {
                ContentUnavailableView {
                    Label("No Tunnels", systemImage: "lock.shield")
                } description: {
                    Text("Import a WireGuard .conf file or an OpenVPN .ovpn file from your VPN provider or your own server. Its keys stay on this Mac.")
                } actions: {
                    Button("Import Tunnel…") { importing = true }
                }
            } else {
                List {
                    Section {
                        ForEach(model.config.tunnels) { tunnel in
                            TunnelRow(tunnel: tunnel, status: model.status?.tunnels.first { $0.id == tunnel.id })
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { editing = tunnel }
                                .contextMenu {
                                    Button("Edit…") { editing = tunnel }
                                    Button("Delete…", role: .destructive) { deleting = tunnel }
                                }
                        }
                    } footer: {
                        Text("A tunnel connects when a policy that is on uses it. Double-click a tunnel to rename it or to set its user name and password.")
                    }
                }
            }
        }
        .navigationTitle("Tunnels")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Import Tunnel", systemImage: "square.and.arrow.down") { importing = true }
                    .disabled(model.status == nil)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            var c = model.config
            var needsSignIn: Tunnel?
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                    model.alert = "\(url.lastPathComponent) is not a text file."
                    return
                }
                let added = c.addTunnel(fileName: url.lastPathComponent, text: text)
                if added.missesSignIn && needsSignIn == nil { needsSignIn = added }
            }
            Task {
                if let complaint = await model.save(c) {
                    model.alert = complaint
                } else {
                    // An OpenVPN profile that asks for a sign-in: ask for it right away.
                    editing = needsSignIn
                }
            }
        }
        .sheet(item: $editing) { tunnel in
            TunnelEditor(tunnel: tunnel)
        }
        .confirmationDialog(
            "Delete the tunnel “\(deleting?.name ?? "")”?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { tunnel in
            Button("Delete", role: .destructive) {
                var c = model.config
                c.tunnels.removeAll { $0.id == tunnel.id }
                model.apply(c)
            }
        } message: { tunnel in
            let users = model.config.policies(using: tunnel.id)
            if users.isEmpty {
                Text("Its keys are removed from this Mac.")
            } else {
                Text("It is used by: \(users.joined(separator: ", ")). Take it out of those policies first.")
            }
        }
    }
}

struct TunnelRow: View {
    @Environment(AppModel.self) private var model
    let tunnel: Tunnel
    let status: TunnelStatus?

    var body: some View {
        Toggle(isOn: Binding(
            get: { tunnel.enabled },
            set: { on in
                var c = model.config
                if let i = c.tunnels.firstIndex(where: { $0.id == tunnel.id }) {
                    c.tunnels[i].enabled = on
                    model.apply(c)
                }
            })
        ) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tunnel.name)
                Text("\(kind), \(state)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.switch)
    }

    private var kind: String { tunnel.isOpenVPN ? "OpenVPN" : "WireGuard" }

    private var state: String {
        if tunnel.isOpenVPN && model.status?.openvpn == false {
            return "this helper was built without OpenVPN"
        }
        if tunnel.missesSignIn { return "needs a user name and password" }
        if !tunnel.enabled { return "off" }
        guard let status else { return "not used by a policy that is on" }
        if let error = status.error, !error.isEmpty { return error }
        if !status.running { return "stopped" }
        guard let seen = status.lastHandshake else { return "waiting for the server" }
        return "connected, last contact \(seen.formatted(.relative(presentation: .numeric)))"
    }
}

/// Name of a tunnel and, for OpenVPN, the sign-in its server asks for.
struct TunnelEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var tunnel: Tunnel
    @State private var username: String
    @State private var password: String
    @State private var saving = false
    @State private var complaint: String?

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
                    LabeledContent("Kind", value: tunnel.isOpenVPN ? "OpenVPN" : "WireGuard")
                }
                if tunnel.isOpenVPN {
                    Section {
                        TextField("User Name", text: $username)
                            .textContentType(.username)
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                    } header: {
                        Text("Sign-In")
                    } footer: {
                        Text(signInNote)
                    }
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(tunnel.name.isEmpty ? "Tunnel" : tunnel.name)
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
        .frame(minWidth: 460, minHeight: tunnel.isOpenVPN ? 360 : 220)
    }

    private var signInNote: String {
        let kept = "The helper keeps them in its settings file, which only an administrator of this Mac can read."
        if tunnel.asksForSignIn {
            return "This server asks for a user name and password. " + kept
        }
        return "This profile does not ask for a user name and password, so these can stay empty. " + kept
    }

    private func save() {
        var t = tunnel
        t.name = t.name.trimmingCharacters(in: .whitespaces)
        if t.isOpenVPN {
            t.username = username.isEmpty ? nil : username
            t.password = password.isEmpty ? nil : password
        }
        var c = model.config
        guard let i = c.tunnels.firstIndex(where: { $0.id == t.id }) else {
            dismiss()
            return
        }
        c.tunnels[i] = t
        saving = true
        Task {
            complaint = await model.save(c)
            saving = false
            if complaint == nil { dismiss() }
        }
    }
}
