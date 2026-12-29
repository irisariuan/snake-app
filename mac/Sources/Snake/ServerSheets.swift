import AppKit
import CoreImage.CIFilterBuiltins
import SnakeKit
import SwiftUI

/// The server's address, protocols, ports and networks.
struct ServerSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var settings: ServerSettings

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Address", text: $settings.host, prompt: Text("home.example.org or 203.0.113.7"))
                } header: {
                    Text("For Devices Away from Home")
                } footer: {
                    Text("The name or public address devices reach \(model.here) at, without a port. Leave it empty when they only connect on your own network, or from outside only over Krait: a device you pair then uses the address of \(model.here) there.")
                }
                Section {
                    ProtocolSwitch(snake: .mamba, on: $settings.mamba)
                    if settings.mamba { TextField("Mamba Port (UDP)", text: $settings.mambaPort) }
                    if model.server?.status.krait != nil {
                        ProtocolSwitch(snake: .krait, on: $settings.krait)
                        if settings.krait {
                            TextField("Meeting Point", text: $settings.kraitMeet, prompt: Text("https://meet.example.org"))
                            TextField("STUN Servers", text: $settings.kraitSTUN, prompt: Text("Default"))
                        }
                    }
                    ProtocolSwitch(snake: .quic, on: $settings.viper)
                    ProtocolSwitch(snake: .ws, on: $settings.boa)
                    if settings.viper || settings.boa {
                        TextField(settings.boa ? (settings.viper ? tr("Viper (UDP) and Boa (TCP) Port") : tr("Boa Port (TCP)")) : tr("Viper Port (UDP)"),
                                  text: $settings.port)
                    }
                    ProtocolSwitch(snake: .cobra, on: $settings.cobra)
                    if settings.cobra { TextField("Cobra Port (TCP)", text: $settings.cobraPort) }
                } header: {
                    Text("Snakey Protocols")
                } footer: {
                    if settings.krait {
                        Text("Krait needs no port open on your router. The meeting point is a small server on the internet that introduces devices to \(model.here); it carries no traffic and cannot read any. Some mobile networks allow no direct path: a device there uses the other protocols.")
                    }
                }
                Section {
                    TextField("Networks", text: $settings.routes, prompt: Text("Everything"))
                    TextField("Tunnel Network", text: $settings.address, prompt: Text(ServerConfig.defaultAddress))
                    TextField("Packet Size (MTU)", text: $settings.mtu, prompt: Text("Default"))
                    Toggle("Pace Viper with BBR", isOn: $settings.bbr)
                    Toggle("Passthrough", isOn: $settings.passthrough)
                } header: {
                    Text("Snakey Traffic")
                } footer: {
                    Text(tr("Networks: what devices send through \(model.here). Empty: everything. Or some networks, separated by commas, such as 192.168.1.0/24.\n\n") + Tunnel.passthroughNote(model.computer == nil ? tr("Mac") : tr("computer")))
                }
                Section("Gateway") {
                    TextField("Network Interface", text: $settings.gatewayInterface, prompt: Text("Automatic"))
                }
                Section {
                    Picker("Connects Over", selection: $settings.openVPNTCP) {
                        Text("UDP").tag(false)
                        Text("TCP").tag(true)
                    }
                    TextField("Port", text: $settings.openVPNPort)
                    TextField("Devices’ Network", text: $settings.openVPNNetwork, prompt: Text(ServerOpenVPN.defaultNetwork))
                } header: {
                    Text("OpenVPN Server")
                } footer: {
                    if !model.serverConfig.openVPN.clients.isEmpty {
                        Text("The port and UDP or TCP are written into each device’s profile. After a change here, the profiles handed out before stop working: remove those devices and add them again. The network can change only while there are no devices.")
                    }
                }
                if model.server?.wireGuard != nil {
                    Section {
                        TextField("Port (UDP)", text: $settings.wireGuardPort)
                        TextField("Devices’ Network", text: $settings.wireGuardNetwork, prompt: Text(ServerWireGuard.defaultNetwork))
                    } header: {
                        Text("WireGuard Server")
                    } footer: {
                        if !model.serverConfig.wireGuard.clients.isEmpty {
                            Text("The port is written into each device’s profile. After a change here, the profiles handed out before stop working: remove those devices and add them again. The network can change only while there are no devices.")
                        }
                    }
                }
                if let problem = settings.problem {
                    Section { ServerWarning(text: problem) }
                }
            }
            .formStyle(.grouped)
            .autocorrectionDisabled()
            .navigationTitle("Server Settings")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(settings.problem != nil)
                }
            }
        }
        .frame(minWidth: 520, minHeight: 560)
    }

    private func save() {
        let s = settings
        model.changeServer(tr("Saving the server’s settings"), draft: .server(s)) { s.apply(to: &$0) }
        dismiss()
    }
}

private struct ProtocolSwitch: View {
    let snake: SnakeyProtocol
    @Binding var on: Bool

    var body: some View {
        Toggle(isOn: $on) {
            ProtocolLabel(snake: snake)
            Text(snake.summary)
        }
    }
}

/// Shows five icons in colours and waits for the device they are entered on.
struct ServerPairSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// "Other Ways…": the invite sheet.
    var otherWay: () -> Void = {}
    /// What the device may do afterwards: connect through this Mac, manage
    /// it, sync through it, or have the key for what is synced.
    enum Purpose { case connect, manage, sync, key }
    var to = Purpose.connect

    @State private var pairing: ServerPairing?
    @State private var complaint: String?
    /// The person compares the icons of an older device instead.
    @State private var comparing = false
    /// The person's answer to those, until the helper's state has it too.
    @State private var matched = false
    @State private var round = 0

    var body: some View {
        NavigationStack {
            Form {
                if let complaint {
                    Section {
                        ServerWarning(text: complaint)
                        Button("Try Again") { again() }
                    }
                } else if let p = pairing {
                    switch p.state {
                    case .waiting:
                        if comparing, let older = p.older {
                            icons(p, older.icons, answered: matched)
                        } else {
                            waiting(p)
                        }
                    case .icons: icons(p, p.icons, answered: matched)
                    case .other: icons(p, p.icons, answered: true)
                    case .done:
                        Section {
                            if to == .key {
                                Label("“\(p.device?.escapingControls ?? tr("The device"))” has the key now and syncs your policies.", systemImage: "checkmark.circle")
                            } else if to == .sync {
                                Label("“\(p.device?.escapingControls ?? tr("The device"))” can sync through this Mac now. It still needs the key from a device that syncs already, unless it is the first one.", systemImage: "checkmark.circle")
                            } else {
                                Label("“\(p.device ?? tr("The device"))” can now \(to == .manage ? tr("manage") : tr("connect to")) \(model.here).", systemImage: "checkmark.circle")
                            }
                        }
                    case .failed, .canceled: EmptyView()
                    }
                } else {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Getting ready…")
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(to == .key ? tr("Hand Over the Key") : tr("Pair a Device"))
            .toolbar {
                if pairing?.state == .done {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    if to == .connect {
                        ToolbarItem(placement: .automatic) {
                            Button("Other Ways…") {
                                otherWay()
                                dismiss()
                            }
                            .help("Use an invite line instead")
                        }
                    }
                }
            }
        }
        .frame(minWidth: 560, minHeight: 600)
        // Cancelled when the sheet closes, and started afresh by Try Again.
        .task(id: round) { await wait() }
    }

    @ViewBuilder private func waiting(_ p: ServerPairing) -> some View {
        if !p.enter.isEmpty {
            Section {
                PairingIconRow(icons: p.enter, finding: true)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            } header: {
                Text("Enter These Icons on the Device")
            } footer: {
                if to == .key {
                    Text("With their colors, in this order. Only a device with the right icons gets the key. With it, that device can read and change your policies, so enter them only on a device of yours.")
                } else {
                    Text("With their colors, in this order. Only a device with the right icons is added; wrong ones end the wait, and new icons are needed.")
                }
            }
        }
        if let older = p.older {
            Section {
                Text("A device connected from \(older.from) that cannot take these icons, most likely an older version. You can compare its own icons instead.")
                Button("Compare Icons Instead") { comparing = true }
            }
        } else if comparing {
            Section {
                ServerWarning(text: tr("The older device left or said the icons differ. Nothing was shared with it. To compare with it again, start again."))
                Button("Start Again") { again() }
            }
        } else if p.olderAgain {
            Section {
                Text("A device with an older version connected, which asks for 7 icons. Update it, or stop there and connect again: then you can compare icons with it.")
            }
        } else if p.olderRefused {
            Section {
                Text("A device with an older version tried to connect. To compare icons with it, start again.")
                Button("Start Again") { again() }
            }
        }
        Section {
            HStack(alignment: .center, spacing: 20) {
                if let qr = p.qr { QRCode(text: qr, label: tr("QR code with the address of \(model.here)")) }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Waiting for a device…")
                    }
                    Text(there)
                    if p.nearby {
                        Text("On this network it finds \(model.here) by itself. A phone can scan the code too.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 8)
        }
        if !p.addresses.isEmpty {
            Section("Or Enter This Address There") {
                ForEach(p.addresses, id: \.self) { a in
                    Text(a).font(.callout.monospaced()).textSelection(.enabled)
                }
            }
        }
    }

    /// Where to begin on the other device.
    private var there: String {
        switch to {
        case .connect: tr("On the other device, open Snake, add a Snakey tunnel and choose to pair.")
        case .manage: tr("On the other device, open Snake, go to Devices (Computers in an older one) and pair a device there.")
        case .sync: tr("On the other device, open Sync in Snake and pair with a home device. Both must be on the same network.")
        case .key: tr("There, open Sync. If it is not paired with the home device yet, do that first. Then it offers to enter these icons.")
        }
    }

    @ViewBuilder private func icons(_ p: ServerPairing, _ shown: [PairJoin.Icon], answered: Bool) -> some View {
        Section {
            PairingIconRow(icons: shown)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            if answered {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("They match here. Waiting for the device’s side…")
                }
            } else {
                HStack {
                    Button("They Differ", role: .destructive) { answer(p, match: false) }
                    Spacer()
                    Button("They Match") { answer(p, match: true) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        } header: {
            Text("Do these match the device’s icons?")
        } footer: {
            Text("Compare all seven, in this order, with the device’s screen. If any differ, someone may be in between: choose They Differ and nothing is shared.")
        }
    }

    private func again() {
        complaint = nil
        pairing = nil
        matched = false
        comparing = false
        round += 1
    }

    /// Starts waiting and follows it until it is over or the sheet
    /// closes; then the helper stops waiting too, so the Mac is not left
    /// open to pairing.
    private func wait() async {
        let calls = calls
        // Not cancelled with the sheet: a wait that starts as it closes
        // must be stopped again, which needs its id.
        let started = await Task { () -> Result<ServerPairing, Error> in
            do { return .success(try await calls.start()) } catch { return .failure(error) }
        }.value
        guard case .success(let first) = started else {
            if case .failure(let error) = started, !Task.isCancelled { stop(error.localizedDescription) }
            return
        }
        var over = false
        // Looks in a row that did not reach another computer.
        var misses = 0
        if !Task.isCancelled { pairing = first }
        while !Task.isCancelled, !over, complaint == nil {
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled || complaint != nil { break }
            do {
                let p = try await calls.status()
                misses = 0
                if Task.isCancelled || complaint != nil { break }
                guard p.id == first.id else {
                    over = true
                    stop(tr("Pairing was started somewhere else."))
                    break
                }
                pairing = p
                over = p.state.isOver
                if p.state == .done {
                    switch to {
                    case .connect: await model.refreshServer()
                    case .manage: await model.refreshControl()
                    case .sync: await model.refreshSyncHome()
                    case .key: await model.sync?.link?.refresh()
                    }
                }
                if p.state == .failed || p.state == .canceled {
                    stop(p.error.map(said) ?? tr("Pairing was stopped."))
                }
            } catch {
                if Task.isCancelled { break }
                misses += 1
                if model.computer != nil, misses <= 3 { continue }
                stop(error.localizedDescription)
            }
        }
        if !over {
            Task { try? await calls.cancel(first.id) }
        }
    }

    private struct Calls: Sendable {
        let start, status: @Sendable () async throws -> ServerPairing
        let answer: @Sendable (String, Bool) async throws -> ServerPairing
        let cancel: @Sendable (String) async throws -> Void
    }

    private var calls: Calls {
        let h = model.helper
        return switch to {
        case .connect:
            Calls(start: { try await h.serverPairStart(name: "") }, status: { try await h.serverPairStatus() },
                  answer: { try await h.serverPairAnswer(id: $0, match: $1) }, cancel: { try await h.serverPairCancel(id: $0) })
        case .manage:
            Calls(start: { try await h.controlPairStart() }, status: { try await h.controlPairStatus() },
                  answer: { try await h.controlPairAnswer(id: $0, match: $1) }, cancel: { try await h.controlPairCancel(id: $0) })
        case .sync:
            // Its icons are always entered, so there is nothing to answer.
            Calls(start: { try await h.syncHomePairStart() }, status: { try await h.syncHomePairStatus() },
                  answer: { _, _ in try await h.syncHomePairStatus() }, cancel: { try await h.syncHomePairCancel(id: $0) })
        case .key:
            Calls(start: { try await h.homeKeyGiveStart() }, status: { try await h.homeKeyGiveStatus() },
                  answer: { _, _ in try await h.homeKeyGiveStatus() }, cancel: { try await h.homeKeyGiveCancel(id: $0) })
        }
    }

    private func stop(_ why: String) {
        guard complaint == nil else { return }
        complaint = tr("Not paired. ") + ServerView.sentence(why)
    }

    private func answer(_ p: ServerPairing, match: Bool) {
        let calls = calls, mine = round
        if match {
            // At once; the helper's state follows.
            matched = true
        } else {
            stop(tr("The icons differed, so nothing was shared."))
        }
        Task {
            do {
                _ = try await calls.answer(p.id, match)
            } catch {
                // It may have arrived there all the same: the next look
                // says so, and until then it can be given again.
                if match, round == mine { matched = false }
            }
        }
    }
}

/// A QR code. A view of its own, so it is drawn once and not at every
/// look at the pairing's state.
private struct QRCode: View {
    let text: String
    let label: String
    var size: CGFloat = 180

    var body: some View {
        if let picture {
            // One pixel per module, drawn larger without smoothing.
            Image(decorative: picture, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: size, height: size)
                .padding(8)
                // A code is read dark on light, also in dark mode.
                .background(.white, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityElement()
                .accessibilityLabel(label)
        }
    }

    private var picture: CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

/// Without icons: this Mac's invite goes to the device, and the device's
/// code comes back.
struct ServerInviteSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var name = ""
    @State private var working = false
    @State private var complaint: String?
    /// Off once the sheet is closed: a refused save then becomes an alert.
    @State private var shown = SheetShown()

    private var device: ServerDevice? { Snakey.device(in: code) }
    private var chosenName: String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? device?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" : n
    }
    private var problem: String? {
        guard !working, let device else { return nil }
        if model.serverConfig.devices.contains(where: { $0.pin == device.pin }) { return tr("This device is on the list already.") }
        if model.serverConfig.nameTaken(chosenName) { return tr("Another device has this name. Choose another one.") }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let invite = model.server?.status.invite, !invite.isEmpty {
                        Text(invite)
                            .font(.caption.monospaced())
                            .lineLimit(3)
                            .truncationMode(.middle)
                        Button("Copy Invite", systemImage: "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(invite, forType: .string)
                        }
                    } else {
                        Text(model.serverConfig.host.isEmpty && !model.serverConfig.krait
                            ? tr("An invite holds the address of \(model.here). Enter it in Server Settings first.")
                            : ServerView.sentence(model.server?.status.inviteError.map(said) ?? tr("The server is not running yet.")))
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("1. Give the Device This Invite")
                } footer: {
                    Text("Send it privately: whoever has it can see that a server answers here, but only a device you add below can connect.")
                }
                Section {
                    TextField("Device Code", text: $code, prompt: Text("snakey-device:…"), axis: .vertical)
                        .lineLimit(2...5)
                        .font(.callout.monospaced())
                    Button("Paste", systemImage: "doc.on.clipboard") {
                        code = NSPasteboard.general.string(forType: .string) ?? code
                    }
                    TextField("Name", text: $name, prompt: Text(device.map { $0.name.isEmpty ? tr("Phone") : $0.name } ?? tr("Phone")))
                } header: {
                    Text("2. Add the Device")
                } footer: {
                    Text("The device shows its code, or its pin (sha256:…), after it took the invite. With a pin alone it cannot use Mamba, Krait or Cobra.")
                }
                if let text = complaint ?? problem {
                    Section { ServerWarning(text: text) }
                }
            }
            .formStyle(.grouped)
            .autocorrectionDisabled()
            .navigationTitle("Add a Device by Code")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }
                        .disabled(working || device == nil || chosenName.isEmpty || problem != nil)
                }
            }
        }
        .frame(minWidth: 520, minHeight: 500)
        .onDisappear { shown.isShown = false }
    }

    private func add() {
        guard var d = device else { return }
        d.name = chosenName
        let added = d
        working = true
        complaint = nil
        Task {
            if let why = await model.saveServer(tr("Adding “\(added.name)”"), shown: shown, {
                if !$0.devices.contains(where: { $0.pin == added.pin }) { $0.devices.append(added) }
            }) {
                // Only here: a sheet that closes still shows itself.
                working = false
                complaint = why
                return
            }
            dismiss()
        }
    }
}

/// Gives a device of gateway mode a name, by its address.
struct GatewayDeviceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""
    @State private var working = false
    @State private var complaint: String?
    @State private var shown = SheetShown()

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text("Living Room TV"))
                    TextField("Address", text: $address, prompt: Text("192.168.1.31"))
                } footer: {
                    Text("The address the device has on this network; its network settings show it. Rules and the Activity page then use the name.")
                }
                if let text = complaint ?? (!working && model.serverConfig.nameTaken(name) ? tr("Another device has this name. Choose another one.") : nil) {
                    Section { ServerWarning(text: text) }
                }
            }
            .formStyle(.grouped)
            .autocorrectionDisabled()
            .navigationTitle("Name a Device")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }
                        .disabled(working || trimmed(name).isEmpty || trimmed(address).isEmpty || model.serverConfig.nameTaken(name))
                }
            }
        }
        .frame(minWidth: 440, minHeight: 260)
        .onDisappear { shown.isShown = false }
    }

    private func add() {
        let d = GatewayDevice(name: trimmed(name), address: trimmed(address))
        working = true
        complaint = nil
        Task {
            if let why = await model.saveServer(tr("Naming “\(d.name)”"), shown: shown, {
                $0.gateway.devices.removeAll { $0.address == d.address }
                $0.gateway.devices.append(d)
            }) {
                // Only here: a sheet that closes still shows itself.
                working = false
                complaint = why
                return
            }
            dismiss()
        }
    }
}

/// Adds a client of the OpenVPN or the WireGuard server and hands out its
/// profile, which exists only here: the helper does not keep the client's
/// key.
struct VPNClientSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let vpn: ServerVPN
    @State var host: String
    @State private var name = ""
    @State private var complaint: String?
    /// The code holds the device's key: shown only when asked for.
    @State private var codeShown = ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "server-wireguard"
    @State private var leaving = false
    @State private var finished = false
    @State private var shown = SheetShown()

    /// Kept by the model: closing the window must not lose it.
    private var made: VPNProfile? { model.newClient?.profile }
    private var saved: Bool { model.newClient?.saved == true }
    private var working: Bool { model.newClient != nil && made == nil }

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                if let made {
                    Section {
                        Label("“\(made.name)” was added.", systemImage: "checkmark.circle")
                        Button(saved ? tr("Save Again…") : tr("Save Profile…"), systemImage: "square.and.arrow.down") { save(made) }
                    } footer: {
                        Text("Open the file in the device’s \(vpn.name) app. It holds the device’s key, so move it privately and delete it afterwards. Snake does not keep a copy: save it now.")
                    }
                    // The WireGuard phone apps scan a .conf as it is.
                    if vpn == .wireGuard {
                        Section {
                            if codeShown {
                                QRCode(text: made.profile, label: tr("QR code with the profile of “\(made.name)”"), size: 260)
                                    .frame(maxWidth: .infinity)
                            } else {
                                Button("Show QR Code", systemImage: "qrcode") { codeShown = true }
                            }
                        } footer: {
                            Text("Or scan this in a phone’s WireGuard app. Whoever sees the code can connect as this device.")
                        }
                    }
                } else {
                    Section {
                        TextField("Name", text: $name, prompt: Text("Tablet"))
                        TextField(model.computer == nil ? tr("This Mac’s Address") : tr("Address of \(model.hereFirst)"), text: $host, prompt: Text("home.example.org or 203.0.113.7"))
                    } footer: {
                        Text("The name or address the device reaches \(model.here) at. It is written into the profile.")
                    }
                }
                if let text = complaint ?? problem {
                    Section { ServerWarning(text: text) }
                }
            }
            .formStyle(.grouped)
            .autocorrectionDisabled()
            .navigationTitle(vpn == .openVPN ? tr("Add an OpenVPN Device") : tr("Add a WireGuard Device"))
            .toolbar {
                if made == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        // The answer holds the only copy of the profile.
                        Button("Cancel") { dismiss() }.disabled(working)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") { add() }
                            .disabled(working || trimmed(name).isEmpty || trimmed(host).isEmpty || problem != nil)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { if saved { finish() } else { leaving = true } }
                    }
                }
            }
        }
        .frame(minWidth: 480, minHeight: codeShown ? 620 : 340)
        .interactiveDismissDisabled(working || (made != nil && !saved))
        .onDisappear {
            shown.isShown = false
            // An unsaved profile whose window closed stays: the page
            // then shows it again (see ServerPage).
            if saved || finished { model.newClient = nil }
        }
        .confirmationDialog("Close without saving the profile?", isPresented: $leaving) {
            Button("Close", role: .destructive) { finish() }
        } message: {
            Text((codeShown ? tr("Close it only if the device has scanned the code. ") : "") + tr("The profile cannot be shown again. You would have to remove the device and add it again."))
        }
    }

    private var problem: String? {
        guard !working, made == nil else { return nil }
        if model.serverConfig.nameTaken(name) { return tr("Another device has this name. Choose another one.") }
        return ServerSettings.hostProblem(host)
    }

    private func add() {
        let who = trimmed(name), at = trimmed(host)
        complaint = nil
        Task { complaint = await model.addVPNClient(vpn, name: who, host: at, shown: shown) }
    }

    private func finish() {
        // The model lets go once the sheet is off the screen.
        finished = true
        dismiss()
    }

    private func save(_ p: VPNProfile) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = p.fileName
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try p.write(to: url)
            model.newClient?.saved = true
            complaint = nil
        } catch {
            complaint = tr("Could not save the profile: \(error.localizedDescription)")
        }
    }
}
