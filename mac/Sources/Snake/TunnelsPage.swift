import SnakeKit
import SwiftUI
import UniformTypeIdentifiers

struct TunnelsPage: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false
    @State private var deleting: Tunnel?

    var body: some View {
        Group {
            if model.status == nil {
                HelperMissing()
            } else if model.config.tunnels.isEmpty {
                ContentUnavailableView {
                    Label("No Tunnels", systemImage: "lock.shield")
                } description: {
                    Text("Import a WireGuard .conf file from your VPN provider or your own server. Its keys stay on this Mac.")
                } actions: {
                    Button("Import Tunnel…") { importing = true }
                }
            } else {
                List {
                    Section {
                        ForEach(model.config.tunnels) { tunnel in
                            TunnelRow(tunnel: tunnel, status: model.status?.tunnels.first { $0.id == tunnel.id })
                                .contextMenu {
                                    Button("Delete…", role: .destructive) { deleting = tunnel }
                                }
                        }
                    } footer: {
                        Text("A tunnel connects when a policy that is on uses it.")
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
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                    model.alert = "\(url.lastPathComponent) is not a text file."
                    return
                }
                _ = c.addTunnel(fileName: url.lastPathComponent, text: text)
            }
            model.apply(c)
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

    private var kind: String { tunnel.type == TunnelType.openVPN ? "OpenVPN" : "WireGuard" }

    private var state: String {
        if !tunnel.enabled { return "off" }
        guard let status else { return "not used by a policy that is on" }
        if let error = status.error, !error.isEmpty { return error }
        if !status.running { return "stopped" }
        guard let seen = status.lastHandshake else { return "waiting for the server" }
        return "connected, last contact \(seen.formatted(.relative(presentation: .numeric)))"
    }
}
