import SnakeMobile
import SwiftUI
import UniformTypeIdentifiers

/// Exits, and the tunnels they are made of.
struct TunnelsView: View {
    @Environment(AppModel.self) private var model
    @State private var editingExit: ExitDraft?
    @State private var deletingExit: Exit?
    @State private var asked: KeepHereQuestion?
    @State private var importing = false
    @State private var pasting = false
    @State private var inviting = false
    @State private var pairing = false
    @State private var wantsInvite = false
    /// The tunnel an invite just made; its editor opens once the invite's sheet is gone.
    @State private var invited: Tunnel?
    @State private var editing: Tunnel?
    @State private var path: ShownPath?
    @State private var deleting: Tunnel?

    var body: some View {
        // Not a Group: an open sheet would go when what it shows changes.
        ZStack {
            if !model.ready {
                CoreMissing()
            } else if model.config.tunnels.isEmpty, model.config.exits.isEmpty {
                ContentUnavailableView {
                    Label("No Tunnels", systemImage: "lock.shield")
                } description: {
                    Text("Import a WireGuard (.conf) or OpenVPN (.ovpn) file, or pair with a Snakey server by entering the icons it shows. Its keys stay on \(model.here).")
                } actions: {
                    Button("Import a File") { importing = true }
                    Button("Paste a Configuration") { pasting = true }
                    Button("Pair with a Snakey Server") { pairing = true }
                }
            } else {
                List {
                    if ExitsNote.shows(model) {
                        Section("Exits") { ExitsNote(host: model) }
                    } else {
                        Section {
                            ForEach(model.config.exits) { exit in
                                Button { editingExit = ExitDraft(exit) } label: { ExitRow(exit, host: model) }
                                    .buttonStyle(.plain)
                                    .swipeActions { Button("Delete") { deletingExit = exit }.tint(.red) }
                                    .contextMenu {
                                        Button("Show Path", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { path = ShownPath(exit) }
                                        Button("Edit", systemImage: "pencil") { editingExit = ExitDraft(exit) }
                                        KeepHereButton(host: model, item: exit.synced, name: exit.name, asked: $asked)
                                        Button("Delete", systemImage: "trash", role: .destructive) { deletingExit = exit }
                                    }
                            }
                            ForEach([Exit.direct, Exit.block]) { ExitRow($0, host: model) }
                        } header: {
                            Text("Exits")
                        } footer: {
                            Text("An exit is a way out that policies share: tunnels or a router, with a kill switch and protection against leaks. Tap one to change it.")
                        }
                    }
                    Section {
                        ForEach(model.config.tunnels) { tunnel in
                            TunnelRow(tunnel: tunnel, status: model.status?.tunnels.first { $0.id == tunnel.id }) {
                                editing = tunnel
                            }
                            .swipeActions {
                                Button("Delete", role: .destructive) { deleting = tunnel }
                            }
                            .swipeActions(edge: .leading) {
                                if model.canRestart(tunnel.id) {
                                    Button("Restart", systemImage: "arrow.clockwise") { model.restartTunnel(tunnel.id) }
                                        .tint(.blue)
                                }
                            }
                            .contextMenu {
                                Button("Restart", systemImage: "arrow.clockwise") { model.restartTunnel(tunnel.id) }
                                    .disabled(!model.canRestart(tunnel.id))
                                Button("Check Now", systemImage: "stethoscope") { model.checkTunnel(tunnel.id) }
                                    .disabled(!model.canRestart(tunnel.id))
                                Button("Show Path", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { path = ShownPath(tunnel: tunnel.id, name: tunnel.label) }
                                    .disabled(!model.canRestart(tunnel.id))
                                Button("Edit", systemImage: "pencil") { editing = tunnel }
                                Button("Delete", systemImage: "trash", role: .destructive) { deleting = tunnel }
                            }
                        }
                    } header: {
                        Text("Tunnels")
                    } footer: {
                        Text("A tunnel connects when a policy that is switched on uses it and Snake is on.")
                    }
                }
            }
        }
        .navigationTitle(model.title(tr("Exits")))
        .reads(.settings, of: model)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Add", systemImage: "plus") {
                    Button("New Exit", systemImage: "arrow.up.forward.square") { editingExit = ExitDraft(model.config.newExit(), isNew: true) }
                        .disabled(ExitsNote.shows(model))
                    Divider()
                    Button("Import a File", systemImage: "doc") { importing = true }
                    Button("Paste a Configuration", systemImage: "doc.on.clipboard") { pasting = true }
                    Button("Pair with a Snakey Server", systemImage: "square.grid.3x3") { pairing = true }
                    Button("Paste a Snakey Invite", systemImage: "link") { inviting = true }
                }
                .disabled(!model.ready)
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
        .asksToKeepHere($asked, host: model)
        .editsExits(model, editing: $editingExit, deleting: $deletingExit) { AnyView($0.holdsNotices()) }
        .sheet(item: $path) { model.pathSheet($0) }
        .sheet(isPresented: $inviting, onDismiss: {
            editing = invited
            invited = nil
        }) {
            SnakeyInviteSheet { added in invited = added }
        }
        .sheet(isPresented: $pairing, onDismiss: {
            editing = invited
            invited = nil
            // "Other Ways" closed it to open the invite sheet.
            if wantsInvite {
                wantsInvite = false
                inviting = true
            }
        }) {
            // SNAKE_OPEN=pair-icons: the sheet connects at once (pictures).
            SnakeyPairSheet(connectAtOnce: ProcessInfo.processInfo.environment["SNAKE_OPEN"] == "pair-icons" ? "192.168.50.1:7445" : nil, added: { added in invited = added }, otherWay: { wantsInvite = true })
        }
        .task {
            // SNAKE_OPEN=pair opens the pairing sheet, pair-icons the
            // pairing sheet showing its icons (for pictures).
            let open = ProcessInfo.processInfo.environment["SNAKE_OPEN"]
            guard open == "pair" || open == "pair-icons" else { return }
            try? await Task.sleep(for: .seconds(1.5))
            pairing = true
        }
        .task {
            // SNAKE_OPEN=exit opens the first exit, exit-router the first
            // that goes through a router (for pictures).
            let open = ProcessInfo.processInfo.environment["SNAKE_OPEN"]
            guard open == "exit" || open == "exit-router" else { return }
            try? await Task.sleep(for: .seconds(1.5))
            editingExit = model.config.exits.first { open == "exit" || $0.kind == .router }.map { ExitDraft($0) }
        }
        .task {
            // SNAKE_OPEN=snakey opens the first snakey tunnel (for pictures).
            guard ProcessInfo.processInfo.environment["SNAKE_OPEN"] == "snakey" else { return }
            try? await Task.sleep(for: .seconds(1.5))
            editing = model.config.tunnels.first { $0.isSnakey }
        }
        .task {
            // SNAKE_OPEN=restart restarts the first tunnel (for a picture).
            guard ProcessInfo.processInfo.environment["SNAKE_OPEN"] == "restart" else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if let t = model.config.tunnels.first { model.restartTunnel(t.id) }
        }
        .confirmationDialog(
            deletingTitle,
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { tunnel in
            // A tunnel a policy still uses stays: the policy would be
            // left without its tunnel. With the sync, taking it out of the
            // policy would take it out on the other devices too.
            if model.synced || !model.config.isKept(tunnel.id) {
                Button("Delete", role: .destructive) {
                    var c = model.config
                    if model.synced { model.sync?.delete(tunnel, from: &c) } else { c.removeTunnel(id: tunnel.id) }
                    model.apply(c, what: tr("Deleting “\(tunnel.label)”"))
                }
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { tunnel in
            let (kept, byName) = model.config.policies(keeping: tunnel.id)
            let through = model.config.policies(through: tunnel.id)
            let users = model.synced ? through : kept
            // Policies that reach a router through it, and have no other way.
            let via = model.synced ? kept.filter { !through.contains($0) } : []
            if let text = model.config.exitsText(deleting: tunnel.id, deletes: model.synced, here: model.here) {
                Text(model.synced ? keysGo(tunnel) + " " + text : text)
            } else if !via.isEmpty {
                let blocked = tr("Traffic of \(via.map { "“\($0)”" }.formatted(.list(type: .and))) via a saved router is blocked on \(model.here) until you choose another way.")
                Text((users.isEmpty ? keysGo(tunnel) : stillUsed(tunnel, by: users)) + " " + blocked)
            } else if users.isEmpty {
                Text(keysGo(tunnel))
            } else if model.synced {
                Text(stillUsed(tunnel, by: users))
            } else {
                let names = users.map { "“\($0)”" }.formatted(.list(type: .and))
                let which = users.count == 1 ? tr("that policy") : tr("those policies")
                let says = byName
                    ? tr("This tunnel is still in use by \(names). Take it out of \(which) first.")
                    : tr("This tunnel is still in use by \(names), also through a saved router, a folder or the Default page. Choose another way for \(which) first.")
                let followed = model.config.follows(using: tunnel.id) ? " " + tr("For a policy that follows a router, choose another tunnel on that router's page.") : ""
                Text(says + followed)
            }
        }
    }

    /// Of a tunnel deleted here that nothing uses.
    private func keysGo(_ tunnel: Tunnel) -> String {
        model.sync?.isSaved(tunnel.id) == true
            ? tr("Its keys are removed from \(model.here) and from iCloud. Your other devices keep theirs.")
            : tr("Its keys are removed from \(model.here).")
    }

    /// Of a tunnel deleted here that policies use.
    private func stillUsed(_ tunnel: Tunnel, by users: [String]) -> String {
        let names = users.map { "“\($0)”" }.formatted(.list(type: .and))
        guard model.sync?.isSaved(tunnel.id) == true else {
            return tr("Its keys are removed from \(model.here). There, the traffic of \(names) is blocked when they have no other tunnel.")
        }
        return tr("Its keys are removed from \(model.here) and from iCloud. \(names) will still use it on your other devices. On \(model.here), their traffic is blocked when they have no other tunnel.")
    }

    private var deletingTitle: String {
        guard let t = deleting else { return "" }
        return model.synced || !model.config.isKept(t.id)
            ? tr("Delete the tunnel “\(t.label)”?")
            : tr("Could Not Delete “\(t.label)”")
    }

    private func add(_ urls: [URL]) {
        var c = model.config
        var last: Tunnel?
        for url in urls {
            // Apple: a picked file is only readable between these two calls.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                model.alert = tr("\(url.lastPathComponent) could not be read as text.")
                continue
            }
            last = c.addTunnel(fileName: url.lastPathComponent, text: text)
        }
        guard let last else { return }
        finish(c, last)
    }

    private func add(name: String, text: String) {
        var c = model.config
        let t = c.addTunnel(name: name, text: text)
        finish(c, t)
    }

    private func finish(_ c: ClientConfig, _ last: Tunnel) {
        model.apply(c, what: tr("Adding “\(last.label)”"))
        if last.missesSignIn { editing = last }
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
                    Text(tunnel.label).foregroundStyle(.primary)
                    HStack(spacing: 4) {
                        if let snake = named { snake.icon(size: 12) }
                        Text(detail)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if model.routing, let status, let health = model.healthText(status) {
                        Text(health).font(.caption).foregroundStyle(status.health?.down == true && !model.checking.contains(status.id) ? .red : .secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Toggle(tunnel.label, isOn: Binding(
                get: { tunnel.enabled },
                set: { on in
                    var c = model.config
                    if let i = c.tunnels.firstIndex(where: { $0.id == tunnel.id }) {
                        c.tunnels[i].enabled = on
                        model.apply(c, what: on ? tr("Switching on “\(tunnel.label)”") : tr("Switching off “\(tunnel.label)”"))
                    }
                }))
            .labelsHidden()
        }
    }

    /// The snakey protocol the detail line names ("Mamba, off" or
    /// "Connected over Mamba"), whose icon goes in front of it.
    private var named: SnakeyProtocol? {
        guard tunnel.isSnakey else { return nil }
        let text = detail
        return SnakeyProtocol.allCases.first { text.hasPrefix($0.name) || text.contains(tr("Connected over \($0.name)")) }
    }

    private var detail: String {
        // The type is in the label already ("Name (Type)").
        var kind = ""
        if tunnel.isSnakey, let p = tunnel.snakeyProtocol { kind = p.name }
        if tunnel.missesSignIn { return tr("Needs a user name and password") }
        if tunnel.isOpenVPN, model.status?.openvpn == false {
            return tr("Not supported by this build yet")
        }
        if tunnel.isSnakey, model.status?.snakey == false {
            return tr("This build of the core cannot run it")
        }
        func line(_ parts: String...) -> String {
            let all = ([kind] + parts).filter { !$0.isEmpty }.joined(separator: ", ")
            return all.prefix(1).uppercased() + all.dropFirst()
        }
        guard model.routing, let status else { return line(tr("off")) }
        // "Connected over Mamba" names the protocol already.
        if status.protocol != nil { kind = "" }
        if status.running {
            return line(status.shortState, tr("\(status.rx.byteText) in"), tr("\(status.tx.byteText) out"))
        }
        if model.config.policies(using: tunnel.id).isEmpty { return line(tr("not used by a policy")) }
        return line(status.shortState)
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
    @State private var leaving = false
    /// What the editor opened with.
    private let first: Tunnel
    /// "Edit Again": what it opened with was not saved either.
    private let refused: Bool
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?

    init(tunnel: Tunnel, refused: Bool = false) {
        self.refused = refused
        first = tunnel
        _tunnel = State(initialValue: tunnel)
        _username = State(initialValue: tunnel.username ?? "")
        _password = State(initialValue: tunnel.password ?? "")
    }

    @State private var path: ShownPath?

    /// Something was changed and not saved: closing asks first.
    private var changed: Bool {
        refused || tunnel != first || username != (first.username ?? "") || password != (first.password ?? "")
    }

    private var fastHopText: String {
        knowsFastHop ? Tunnel.fastHopNote : tr("Fast Hop: the Snake that runs this tunnel is older and would not keep this. Update it first.")
    }

    private var knowsFastHop: Bool { model.status?.knows("path") ?? true }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $tunnel.name)
                    LabeledContent("Kind", value: tunnel.kindName)
                } footer: {
                    if nameTaken {
                        Text("Another \(tunnel.kindName) tunnel is already called “\(tunnel.name.trimmingCharacters(in: .whitespaces))”. Choose another name.")
                            .foregroundStyle(.red)
                    }
                }
                if let sync = model.sync { TunnelSyncSection(sync: sync, tunnel: tunnel.id) }
                if let device = tunnel.snakeyDevice {
                    Section {
                        if !device.name.isEmpty {
                            LabeledContent("Device Name", value: device.name)
                        }
                        if let code = tunnel.snakeyDeviceCode {
                            LabeledContent("Device Code") {
                                Text(code)
                                    .font(.footnote.monospaced())
                                    .lineLimit(3)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                                    .multilineTextAlignment(.trailing)
                            }
                            Button("Copy Device Code", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = code
                            }
                        }
                        LabeledContent("Pin") {
                            Text(device.pin)
                                .font(.footnote.monospaced())
                                .textSelection(.enabled)
                                .multilineTextAlignment(.trailing)
                        }
                        if let mambaKey = tunnel.snakeyMambaKey {
                            LabeledContent("Mamba Key") {
                                Text(mambaKey)
                                    .font(.footnote.monospaced())
                                    .textSelection(.enabled)
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                    } header: {
                        Text(model.computer?.name ?? tr("This Device"))
                    } footer: {
                        Text("The server lets in only devices its owner allowed, so give the owner this device code. On a server with the snakey program, they run “snakey device add” and paste the code when it asks. On a Snake router, or a computer with Snake, they add the device by its code. Until then this tunnel keeps trying by itself.")
                    }
                    let offered = tunnel.snakeyProtocols
                    if !offered.isEmpty {
                        Section {
                            Picker("Protocol", selection: Binding(
                                get: { tunnel.snakeyProtocol },
                                set: { tunnel.setSnakeyProtocol($0) })) {
                                Text("Automatic").tag(SnakeyProtocol?.none)
                                ForEach(offered, id: \.self) { p in
                                    ProtocolLabel(snake: p, text: "\(p.name) (\(p.summary))").tag(SnakeyProtocol?.some(p))
                                }
                            }
                            if let bbr = tunnel.snakeyUsesBBR, tunnel.snakeyProtocol ?? .quic == .quic {
                                Toggle("Pace Uploads with BBR", isOn: Binding(
                                    get: { bbr },
                                    set: { tunnel.setSnakeyBBR($0) }))
                            }
                            if let pt = tunnel.snakeyPassthrough, [SnakeyProtocol?.none, .mamba, .krait, .cobra].contains(tunnel.snakeyProtocol) {
                                Toggle("Passthrough", isOn: Binding(
                                    get: { pt },
                                    set: { tunnel.setSnakeyPassthrough($0) }))
                            }
                            Toggle("Fast Hop", isOn: Binding(
                                get: { tunnel.fastHop == true },
                                set: { tunnel.fastHop = $0 ? true : nil }))
                                .disabled(!knowsFastHop)
                            Button("Show Path") { path = ShownPath(tunnel: tunnel.id, name: tunnel.label) }
                                .disabled(model.status?.tunnels.contains { $0.id == tunnel.id && $0.running } != true)
                        } header: {
                            Text("Connection")
                        } footer: {
                            Text(tr("Automatic tries \(offered.map(\.name).joined(separator: tr(", then "))) and uses the first that answers. Pick one to use only that one: Mamba is the lightest, Krait reaches a server with no open port, Viper looks like ordinary HTTP/3, Cobra and Boa get through networks that block UDP (Cobra is faster, Boa works through a CDN). Only the protocols this server offers are listed. BBR: off by default; try it on a slow or lossy upload link. It changes only what \(model.here) sends over Viper.") + (tunnel.snakeyPassthrough == nil ? "" : " " + Tunnel.passthroughNote(model.computer == nil ? deviceName : tr("computer"))) + " " + fastHopText)
                        }
                    }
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
                            ? tr("This profile asks for a user name and password.")
                            : tr("Only needed when the server asks for them."))
                    }
                }
                if !tunnel.isSnakey {
                    Section {
                        DisclosureGroup("VPN Profile") {
                            TextEditor(text: $tunnel.conf)
                                .font(.footnote.monospaced())
                                .frame(minHeight: 180)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityLabel("VPN Profile")
                        }
                    } footer: {
                        Text("The tunnel's configuration as imported. It holds this tunnel's keys. The core checks it when you save.")
                    }
                }
                Section {
                    let users = model.config.policies(using: tunnel.id)
                    Text(users.isEmpty ? tr("No policy uses this tunnel yet.") : users.joined(separator: ", "))
                        .foregroundStyle(users.isEmpty ? .secondary : .primary)
                } header: {
                    Text("Used by")
                }
                if model.canRestart(tunnel.id) {
                    Section {
                        Button("Restart Tunnel", systemImage: "arrow.clockwise") { model.restartTunnel(tunnel.id) }
                            .disabled(model.status?.tunnels.first { $0.id == tunnel.id }?.isRestarting == true)
                    } footer: {
                        Text("Reconnects with the saved settings. Connections through it pause for a moment; with the kill switch on, they wait instead of leaking.")
                    }
                }
                if let complaint {
                    Section("Could Not Save") {
                        Label(complaint.sentence, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .sheet(item: $path) { model.pathSheet($0) }
            .asksToDiscard(changed, asking: $leaving) { dismiss() }
            .navigationTitle("Tunnel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if changed { leaving = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(saving || tunnel.name.trimmingCharacters(in: .whitespaces).isEmpty || nameTaken)
                }
            }
        }
        .onAppear { if base == nil { base = model.editorBase() } }
        .holdsNotices()
    }

    private var nameTaken: Bool {
        model.config.tunnelNameTaken(tunnel.name, type: tunnel.type, except: tunnel.id)
    }

    private func save() {
        var t = tunnel
        t.name = t.name.trimmingCharacters(in: .whitespaces)
        t.username = username.isEmpty ? nil : username
        t.password = password.isEmpty ? nil : password
        if !t.isSnakey { t.conf = TunnelProfile.tidied(t.conf) }
        if let changed = model.changedElsewhere(&base, { c in
            var part = ClientConfig()
            part.tunnels = c.tunnels.filter { $0.id == t.id }
            return part
        }) {
            complaint = changed
            return
        }
        var c = model.config
        if let i = c.tunnels.firstIndex(where: { $0.id == t.id }) {
            c.tunnels[i] = t
        } else {
            c.tunnels.append(t)
        }
        // Shown at once; a refusal is undone with an alert that offers
        // to edit it again.
        model.apply(c, what: tr("Saving “\(t.label)”"), draft: .tunnel(t), base: base)
        dismiss()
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
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || !TunnelProfile.looksRight(text))
                }
            }
        }
        .holdsNotices()
    }
}

/// Makes a snakey tunnel from the invite of a server: the core makes
/// this device's key, which never leaves it.
struct SnakeyInviteSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// Called with the tunnel once it is saved.
    let added: (Tunnel) -> Void

    @State private var name = "Snakey"
    /// nil: the device's own name.
    @State private var typedDevice: String?
    private var device: String { typedDevice ?? model.computer?.name ?? UIDevice.current.name }
    @State private var invite = ""
    @State private var working = false
    @State private var complaint: String?
    /// Off once the sheet is closed: a refusal then becomes an alert.
    @State private var shown = SheetShown()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Invite", text: $invite, axis: .vertical)
                        .lineLimit(3...6)
                        .font(.footnote.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    PasteButton(payloadType: String.self) { strings in
                        if let first = strings.first { invite = first }
                    }
                } footer: {
                    Text("The line that starts with “snakey-invite:”. The server’s owner gets it from “snakey device invite” on the server.")
                }
                Section {
                    TextField("Tunnel Name", text: $name)
                    TextField(model.computer == nil ? tr("This Device’s Name") : tr("Name of \(model.here)"), text: Binding(get: { device }, set: { typedDevice = $0 }))
                } footer: {
                    Text("Snake makes a new key for \(model.here). The key stays there; the server’s owner gets only its device code, which the next step shows.")
                }
                if let complaint {
                    Section("Could Not Add") {
                        Label(complaint.sentence, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Snakey Invite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { shown.isShown = false; dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }
                        .disabled(working || Snakey.invite(in: invite) == nil || trimmed(name).isEmpty || trimmed(device).isEmpty)
                }
            }
        }
        .holdsNotices()
        .onDisappear { shown.isShown = false }
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func add() {
        guard let line = Snakey.invite(in: invite) else { return }
        working = true
        Task {
            defer { working = false }
            do {
                let made = try await model.helper.importSnakey(invite: line, deviceName: trimmed(device))
                // Canceled before anything was changed.
                guard shown.isShown else { return }
                var c = model.config
                let tunnel = c.addSnakey(name: trimmed(name), made: made)
                if let refused = await model.save(c) {
                    complaint = refused
                    if !shown.isShown { model.say(tr("Could Not Save"), tr("Adding “\(tunnel.label)”: \(refused)")) }
                    return
                }
                // After Cancel it is in the list, and its editor does not open.
                if shown.isShown { added(tunnel) }
                dismiss()
            } catch {
                complaint = model.reason(error)
            }
        }
    }
}
