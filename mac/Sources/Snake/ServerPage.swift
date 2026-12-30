import AppKit
import SnakeKit
import SwiftUI

/// This Mac as a server for other devices, as a router is: a snakey
/// server, gateway mode for devices without an app, and an OpenVPN and a
/// WireGuard server. What the devices do goes through this Mac's policies.
struct ServerPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.seenWindow) private var seen
    @State private var sheet: Sheet?
    /// The sheet to open once the one on screen is gone ("Other Ways…").
    @State private var next: Sheet?
    @State private var removing: Removing?
    @State private var shownForTest = false

    enum Sheet: Identifiable {
        case settings(ServerSettings)
        case pair
        case invite
        case gatewayDevice
        case client(ServerVPN)

        var id: String {
            switch self {
            case .settings: "settings"
            case .pair: "pair"
            case .invite: "invite"
            case .gatewayDevice: "gateway-device"
            case .client(let vpn): "client-\(vpn.rawValue)"
            }
        }
    }

    enum Removing {
        case device(ServerDevice)
        case client(VPNClient)

        var name: String {
            switch self {
            case .device(let d): d.name
            case .client(let c): c.name
            }
        }
    }

    var body: some View {
        // Not a Group: that hands the sheets and the polling to whatever
        // it shows now, and an open sheet would go when that changes.
        ZStack {
            if model.status == nil {
                HelperMissing()
            } else if model.status?.stopped == true {
                ContentUnavailableView {
                    Label("Snake Is Off", systemImage: "power")
                } description: {
                    Text("\(model.hereFirst) serves other devices only while Snake routes.")
                } actions: {
                    // Only on the computer itself.
                    if model.computer == nil { Button("Turn On") { model.turnOn() } }
                }
            } else if let view = model.server {
                Form {
                    if let damaged = view.fileError {
                        Section {
                            ServerWarning(text: tr("The server’s settings file cannot be read, so nothing can be changed here: \(said(damaged))"))
                        }
                    }
                    snakey(view)
                    devices(view)
                    gateway(view)
                    openVPN(view)
                    if let status = view.wireGuard { wireGuard(status) }
                    serving(view)
                }
                .formStyle(.grouped)
                .disabled(view.fileError != nil)
            } else if let why = model.serverProblem {
                ContentUnavailableView {
                    Label("Snake Server Not Available", systemImage: "server.rack")
                } description: {
                    Text(ServerView.sentence(why))
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(model.title(.server))
        .task {
            while !Task.isCancelled {
                // This Mac's state is read all the time.
                await model.refreshServer()
                await seen.pause(.seconds(2))
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Server Settings", systemImage: "slider.horizontal.3") {
                    sheet = .settings(ServerSettings(model.serverConfig))
                }
                .help("Address, Protocols and Ports")
                .disabled(!ready)
            }
        }
        .sheet(item: $sheet, onDismiss: {
            sheet = next
            next = nil
        }) { s in
            switch s {
            case .settings(let settings): ServerSettingsSheet(settings: settings)
            case .pair: ServerPairSheet { next = .invite }
            case .invite: ServerInviteSheet()
            case .gatewayDevice: GatewayDeviceSheet()
            // A profile not saved yet comes first, also the other server's.
            case .client(let vpn): VPNClientSheet(vpn: model.newClient?.vpn ?? vpn, host: model.serverConfig.host)
            }
        }
        .confirmationDialog(
            "Remove “\(removing?.name ?? "")”?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { r in
            Button("Remove", role: .destructive) {
                switch r {
                case .device(let d): model.removeServerDevice(d)
                case .client(let c): model.removeVPNClient(c)
                }
            }
        } message: { r in
            switch r {
            case .device: Text("It is disconnected and can no longer connect to \(model.here), until you pair it again.")
            case .client: Text("Its profile stops working for good. To let it in again, add it again and give it the new profile.")
            }
        }
        .onChange(of: model.reopen, initial: true) {
            // "Edit Again" after a refused save.
            if case .server(let s)? = model.reopen?.draft {
                sheet = .settings(s)
                model.reopen = nil
            }
        }
        .onChange(of: model.server != nil, initial: true) {
            // A new client's profile whose sheet went with the window.
            if let new = model.newClient, sheet == nil { sheet = .client(new.vpn) }
            openForTest()
        }
    }

    /// Something can be changed now.
    private var ready: Bool {
        guard let v = model.server else { return false }
        return model.status != nil && model.status?.stopped != true && v.fileError == nil
    }

    /// SNAKE_TEST_EDIT=server-… opens a sheet (for pictures).
    private func openForTest() {
        guard !shownForTest, model.server != nil else { return }
        switch ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] {
        case "server-settings": sheet = .settings(ServerSettings(model.serverConfig))
        case "server-pair", "server-icons": sheet = .pair
        case "server-invite": sheet = .invite
        case "server-client": sheet = .client(.openVPN)
        case "server-wireguard":
            model.newClient = NewClient(vpn: .wireGuard, profile: DemoHelper.sampleProfile(.wireGuard, name: "Tablet", host: "home.example.org"))
            sheet = .client(.wireGuard)
        default: return
        }
        shownForTest = true
    }

    /// A switch of the setup.
    private func flag(_ key: WritableKeyPath<ServerConfig, Bool> & Sendable, _ name: String) -> Binding<Bool> {
        Binding(get: { model.serverConfig[keyPath: key] },
                set: { on in model.changeServer(tr("Turning \(name) \(on ? tr("on") : tr("off"))")) { $0[keyPath: key] = on } })
    }

    // MARK: The snakey server

    @ViewBuilder private func snakey(_ view: ServerView) -> some View {
        let c = model.serverConfig
        Section {
            Toggle("Let Devices Connect to \(model.hereFirst)", isOn: flag(\.on, tr("the Snakey server")))
            if c.on {
                ServerState(on: c.on, statusOn: view.status.on, running: view.status.running, error: view.status.error)
                LabeledContent("Address for Devices") {
                    if c.host.isEmpty {
                        Button("Set…") { sheet = .settings(ServerSettings(c)) }
                    } else {
                        Text(c.host).textSelection(.enabled)
                    }
                }
                ForEach(c.protocols) { p in
                    LabeledContent {
                        if let port = p.portText {
                            Text(port).monospacedDigit()
                        } else if view.status.running {
                            Text(view.status.kraitText)
                        }
                    } label: {
                        ProtocolLabel(snake: p.kind)
                    }
                }
                if c.krait, let room = view.status.kraitRoom, !room.isEmpty {
                    LabeledContent("Room at the Meeting Point") {
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(room, forType: .string)
                        }
                    }
                }
            }
        } header: {
            Text("Snakey Server")
        } footer: {
            Text(c.on
                ? "\(c.portsNote(here: model.here)) \(model.computer == nil ? tr("Quitting Snake stops the Snake Server.") : tr("The Snake Server runs while Snake routes there."))"
                : tr("Devices with Snake connect to \(model.here) from anywhere, and their connections go through its policies."))
        }
    }

    @ViewBuilder private func devices(_ view: ServerView) -> some View {
        let c = model.serverConfig
        if c.on || !c.devices.isEmpty {
            Section {
                if c.devices.isEmpty {
                    Text("No device yet.").foregroundStyle(.secondary)
                }
                ForEach(c.devices) { d in
                    LabeledContent {
                        Text(view.session(of: d)?.text ?? tr("Not Connected"))
                    } label: {
                        Label(d.name, systemImage: "laptopcomputer.and.iphone")
                        if !d.address.isEmpty { Text(d.address) }
                    }
                    .contextMenu {
                        Button("Remove…", role: .destructive) { removing = .device(d) }
                    }
                }
                HStack {
                    Button("Pair a Device…") { sheet = .pair }
                    Button("Other Ways…") { sheet = .invite }
                }
                // The helper pairs only while its server is on.
                .disabled(!c.on || !view.status.on)
            } header: {
                Text("Devices")
            } footer: {
                Text("To choose what one device does, add its name to a policy’s apps, such as “device:\(c.devices.first?.name ?? tr("Phone"))”. Control-click a device to remove it.")
            }
        }
    }

    // MARK: Gateway mode

    @ViewBuilder private func gateway(_ view: ServerView) -> some View {
        let c = model.serverConfig.gateway
        let s = view.gateway
        Section {
            Toggle("Be the Router for Devices Without an App", isOn: flag(\.gateway.on, tr("gateway mode")))
            if c.on {
                ServerState(on: c.on, statusOn: s.on, running: s.running, error: s.error)
                if s.on, let address = s.address, !address.isEmpty {
                    LabeledContent("Router (Gateway)") { Text(address).monospacedDigit().textSelection(.enabled) }
                }
                if s.on, let dns = s.dns, !dns.isEmpty {
                    LabeledContent("DNS Server") { Text(dns).monospacedDigit().textSelection(.enabled) }
                }
                ForEach(c.devices) { d in
                    LabeledContent(d.name) { Text(d.address).monospacedDigit() }
                        .contextMenu {
                            Button("Remove Name") {
                                model.changeServer(tr("Removing “\(d.name)”")) { $0.gateway.devices.removeAll { $0.address == d.address } }
                            }
                        }
                }
                Button("Name a Device…") { sheet = .gatewayDevice }
            }
        } header: {
            Text("Gateway")
        } footer: {
            Text(c.on
                ? tr("In the network settings of a TV or a games console, enter these two by hand. Any device on this network may use them. ")
                    + (c.interface.isEmpty
                        ? tr("On another network this pauses by itself.")
                        : tr("On another network this pauses only while “\(c.interface)” is the interface \(model.here) is online with."))
                : tr("For a TV or a games console: it uses \(model.here) as its router, and its connections go through the policies there."))
        }
    }

    // MARK: OpenVPN and WireGuard

    private func openVPN(_ view: ServerView) -> some View {
        let c = model.serverConfig.openVPN
        return vpnServer(.openVPN, on: c.on, port: c.portText, flag: flag(\.openVPN.on, tr("the OpenVPN server")), status: view.openVPN)
    }

    private func wireGuard(_ status: VPNServerStatus) -> some View {
        let c = model.serverConfig.wireGuard
        return vpnServer(.wireGuard, on: c.on, port: c.portText, flag: flag(\.wireGuard.on, tr("the WireGuard server")), status: status)
    }

    private func vpnServer(_ vpn: ServerVPN, on: Bool, port: String, flag: Binding<Bool>, status s: VPNServerStatus) -> some View {
        Section {
            Toggle("Let \(vpn.name) Apps Connect", isOn: flag)
            if on {
                ServerState(on: on, statusOn: s.on, running: s.running, error: s.error)
                LabeledContent("Port") { Text(port).monospacedDigit() }
            }
            ForEach(model.serverConfig.clients(of: vpn)) { client in
                LabeledContent {
                    Text(s.connected.contains { $0.name == client.name } ? tr("Connected") : tr("Not Connected"))
                } label: {
                    Label(client.name, systemImage: "lock.shield")
                    Text(client.address)
                }
                .contextMenu {
                    Button("Remove…", role: .destructive) { removing = .client(client) }
                }
            }
            if on {
                Button("Add a Device…") { sheet = .client(vpn) }
            }
        } header: {
            Text("\(vpn.name) Server")
        } footer: {
            Text(on
                ? tr("Each device gets a profile of its own for its \(vpn.name) app. From outside your home, forward \(port) to \(model.here) on your router. Control-click a device to remove it.")
                : tr("For devices that have \(vpn == .openVPN ? tr("an OpenVPN") : tr("a WireGuard")) app but not Snake."))
        }
    }

    // MARK: While serving

    @ViewBuilder private func serving(_ view: ServerView) -> some View {
        let c = model.serverConfig
        Section {
            Toggle("Keep \(model.hereFirst) Awake", isOn: Binding(
                get: { !model.serverConfig.allowSleep },
                set: { awake in
                    model.changeServer(tr("Turning “Keep \(model.hereFirst) Awake” \(awake ? tr("on") : tr("off"))")) { $0.allowSleep = !awake }
                }))
            if c.servesAny, !c.allowSleep, let why = view.serving.awakeError, !why.isEmpty {
                ServerWarning(text: tr("\(model.hereFirst) may fall asleep: \(said(why))"))
            }
            if let why = view.serving.firewallError, !why.isEmpty {
                ServerWarning(text: ServerView.sentence(why))
            }
        } header: {
            Text("While Serving")
        } footer: {
            Text("Devices cannot reach a computer that sleeps. The display still turns off, and closing the lid can still put \(model.here) to sleep.")
        }
    }
}

/// How a part of the server goes: its state, or what is wrong in red.
private struct ServerState: View {
    let on: Bool
    let statusOn: Bool
    let running: Bool
    let error: String?

    var body: some View {
        let text = ServerView.state(on: on, statusOn: statusOn, running: running, error: error)
        if statusOn, let error, !error.isEmpty {
            ServerWarning(text: text)
        } else {
            LabeledContent("State", value: text)
        }
    }
}

struct ServerWarning: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.red)
            .textSelection(.enabled)
    }
}
