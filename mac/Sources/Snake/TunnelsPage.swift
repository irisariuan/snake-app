import AppKit
import SnakeKit
import SwiftUI
import UniformTypeIdentifiers

/// Exits, and the tunnels they are made of.
struct TunnelsPage: View {
    @Environment(AppModel.self) private var model
    @State private var editingExit: ExitDraft?
    @State private var deletingExit: Exit?
    @State private var asked: KeepHereQuestion?
    @State private var importing = false
    @State private var deleting: Tunnel?
    @State private var editing: Tunnel?
    /// It opened by "Edit Again", with what was not saved.
    @State private var refused = false
    @State private var path: ShownPath?
    @State private var inviting = false
    @State private var pasting = false
    @State private var pairing = false
    @State private var wantsInvite = false
    /// SNAKE_TEST_EDIT=pair-icons: the pairing sheet connects at once.
    @State private var pairAtOnce: String?
    @State private var testSheetShown = false
    /// The tunnel a sheet just made; its own sheet opens when that one is gone.
    @State private var invited: Tunnel?
    @State private var selected: String?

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

    private static func tag(_ e: Exit) -> String { "exit:" + e.id }
    private func exit(_ tag: String?) -> Exit? { model.config.exits.first { Self.tag($0) == tag } }
    private func tunnel(_ id: String?) -> Tunnel? { model.config.tunnels.first { $0.id == id } }

    @ViewBuilder private func actions(_ tunnel: Tunnel) -> some View {
        Button("Edit…") { editing = tunnel }
        // Only a tunnel that runs (a policy that is on uses it).
        Button("Restart") { model.restartTunnel(tunnel.id) }
            .disabled(model.status?.tunnels.contains { $0.id == tunnel.id } != true)
        Button("Check Now") { model.checkTunnel(tunnel.id) }
            .disabled(model.status?.tunnels.contains { $0.id == tunnel.id && $0.running } != true)
        Button("Show Path…") { path = ShownPath(tunnel: tunnel.id, name: tunnel.label) }
            .disabled(model.status?.tunnels.contains { $0.id == tunnel.id && $0.running } != true)
        Divider()
        Button("Delete…", role: .destructive) { deleting = tunnel }
    }

    var body: some View {
        Group {
            if model.status == nil {
                HelperMissing()
            } else if model.config.tunnels.isEmpty, model.config.exits.isEmpty {
                ContentUnavailableView {
                    Label("No Tunnels", systemImage: "lock.shield")
                } description: {
                    Text("Import a WireGuard .conf file or an OpenVPN .ovpn file from your VPN provider or your own server, or pair with a Snakey server by entering the icons it shows. The keys stay on \(model.here).")
                } actions: {
                    Button("Import File…") { importing = true }
                    Button("Paste Configuration…") { pasting = true }
                    Button("Pair with Snakey Server…") { pairing = true }
                }
            } else {
                List(selection: $selected) {
                    if ExitsNote.shows(model) {
                        Section("Exits") { ExitsNote(host: model).underTopHeader() }
                    } else {
                        Section {
                            let top = model.config.exits.first?.id ?? Exit.direct.id
                            ForEach(model.config.exits) { ExitRow($0, host: model).tag(Self.tag($0)).underTopHeader($0.id == top) }
                            ForEach([Exit.direct, Exit.block]) { ExitRow($0, host: model).selectionDisabled().underTopHeader($0.id == top) }
                            Text("An exit is a way out that policies share: tunnels or a router, with a kill switch and protection against leaks. Double-click one to change it.")
                                .explainsList()
                        } header: {
                            Text("Exits")
                        }
                    }
                    Section {
                        ForEach(model.config.tunnels) { tunnel in
                            TunnelRow(tunnel: tunnel, status: model.status?.tunnels.first { $0.id == tunnel.id })
                        }
                        Text("A tunnel connects when a policy that is on uses it. Double-click a tunnel to rename it, to edit its profile, to set its user name and password, or to see the pin of a snakey device.")
                            .explainsList()
                    } header: {
                        Text("Tunnels")
                    }
                }
                // For the row clicked on; Return and Delete act on the marked one.
                .contextMenu(forSelectionType: String.self) { ids in
                    if let tunnel = tunnel(ids.first) { actions(tunnel) }
                    if let exit = exit(ids.first) {
                        Button("Edit…") { editingExit = ExitDraft(exit) }
                        Button("Show Path…") { path = ShownPath(exit) }
                        KeepHereButton(host: model, item: exit.synced, name: exit.name, asked: $asked)
                        Divider()
                        Button("Delete…", role: .destructive) { deletingExit = exit }
                    }
                } primaryAction: { ids in
                    editing = tunnel(ids.first)
                    editingExit = exit(ids.first).map { ExitDraft($0) }
                }
                .onKeyPress(.return, phases: .down) { _ in
                    if let tunnel = tunnel(selected) {
                        editing = tunnel
                    } else if let exit = exit(selected) {
                        editingExit = ExitDraft(exit)
                    } else {
                        return .ignored
                    }
                    return .handled
                }
                .onDeleteCommand {
                    deleting = tunnel(selected)
                    deletingExit = exit(selected)
                }
            }
        }
        .navigationTitle(model.title(.tunnels))
        // SNAKE_TEST_EDIT=<tunnel id> opens that tunnel's sheet, exit-<id>
        // that exit's (for pictures);
        // SNAKE_TEST_EDIT=invite opens the invite sheet, paste the sheet for
        // a pasted configuration; pair the pairing
        // sheet, pair-icons the pairing sheet showing its icons.
        .onChange(of: model.config.tunnels, initial: true) {
            guard !testSheetShown, let want = ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] else { return }
            if let exit = model.config.exits.first(where: { "exit-" + $0.id == want }) {
                testSheetShown = true
                editingExit = ExitDraft(exit)
            } else if want == "invite" {
                testSheetShown = true
                inviting = true
            } else if want == "paste" {
                testSheetShown = true
                pasting = true
            } else if want == "pair" || want == "pair-icons" {
                testSheetShown = true
                pairAtOnce = want == "pair-icons" ? "192.168.50.1:7445" : nil
                pairing = true
            } else if let tunnel = model.config.tunnels.first(where: { $0.id == want }) {
                testSheetShown = true
                editing = tunnel
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Add", systemImage: "plus") {
                    Button("New Exit…", systemImage: "arrow.up.forward.square") { editingExit = ExitDraft(model.config.newExit(), isNew: true) }
                        .disabled(ExitsNote.shows(model))
                    Divider()
                    Button("Import WireGuard or OpenVPN File…", systemImage: "square.and.arrow.down") { importing = true }
                    Button("Paste Configuration…", systemImage: "doc.on.clipboard") { pasting = true }
                    Button("Pair with Snakey Server…", systemImage: "square.grid.3x3") { pairing = true }
                    Button("Paste Snakey Invite…", systemImage: "link") { inviting = true }
                }
                .disabled(model.status == nil)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            var c = model.config
            var needsSignIn: Tunnel?
            var unreadable: [String] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                    unreadable.append(url.lastPathComponent)
                    continue
                }
                let added = c.addTunnel(fileName: url.lastPathComponent, text: text)
                if added.missesSignIn && needsSignIn == nil { needsSignIn = added }
            }
            // One unreadable file does not keep the others out.
            for name in unreadable { model.tell(tr("\(name) is not a text file.")) }
            guard unreadable.count < urls.count else { return }
            model.apply(c, what: tr("Adding the tunnel"))
            // An OpenVPN profile that asks for a sign-in: ask for it right away.
            editing = needsSignIn
        }
        .sheet(item: $editing, onDismiss: { refused = false }) { [refused] tunnel in
            TunnelEditor(tunnel: tunnel, refused: refused)
        }
        .asksToKeepHere($asked, host: model)
        .editsExits(model, editing: $editingExit, deleting: $deletingExit)
        .sheet(item: $path) { model.pathSheet($0) }
        .onChange(of: model.reopen, initial: true) {
            // "Edit Again" after a refused save.
            if case .tunnel(let t)? = model.reopen?.draft {
                refused = true
                editing = t
                model.reopen = nil
            }
            if case .exit(let e)? = model.reopen?.draft {
                editingExit = e
                model.reopen = nil
            }
        }
        .sheet(isPresented: $pasting, onDismiss: {
            // An OpenVPN profile that asks for a sign-in: ask for it next.
            editing = invited
            invited = nil
        }) {
            PasteSheet { added in if added.missesSignIn { invited = added } }
        }
        .sheet(isPresented: $inviting, onDismiss: {
            // The new tunnel's sheet opens next: it shows the pin the
            // server's owner needs.
            editing = invited
            invited = nil
        }) {
            SnakeyInviteSheet { added in invited = added }
        }
        .sheet(isPresented: $pairing, onDismiss: {
            // "Other Ways…" closed it to open the invite sheet.
            if wantsInvite {
                wantsInvite = false
                inviting = true
            }
        }) {
            SnakeyPairSheet(connectAtOnce: pairAtOnce, added: { _ in }, otherWay: { wantsInvite = true })
        }
        .confirmationDialog(
            deletingTitle,
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { tunnel in
            // A tunnel a policy still uses stays: the policy would be
            // left without its tunnel. With the sync, taking it out of the
            // policy would take it out on the other devices too.
            if model.synced || !model.config.isKept(tunnel.id) {
                Button("Delete", role: .destructive) {
                    var c = model.config
                    if model.synced { model.sync?.delete(tunnel, from: &c) } else { c.removeTunnel(id: tunnel.id) }
                    model.apply(c)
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
}

private extension View {
    /// The explanation below the rows of a list's section. It is a row of its
    /// own: a section's footer gets one line in a List on the Mac, whatever
    /// `fixedSize` says, and the rest is cut off (seen on macOS 26).
    func explainsList() -> some View {
        font(.caption).foregroundStyle(.secondary).selectionDisabled().listRowSeparator(.hidden, edges: .bottom)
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
                Text(tunnel.label)
                HStack(spacing: 4) {
                    // The protocol the line names ("connected over Mamba").
                    if let snake = connectedOver { snake.icon(size: 12) }
                    Text(state)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if tunnel.enabled, let status, let health = model.healthText(status) {
                    Text(health).font(.caption).foregroundStyle(status.health?.down == true && !model.checking.contains(status.id) ? .red : .secondary)
                }
            }
        }
        .toggleStyle(.switch)
    }


    /// The snakey protocol a connected tunnel uses, as the state line says it.
    private var connectedOver: SnakeyProtocol? {
        guard let name = status?.protocol, state.contains(tr(" over \(name)")) else { return nil }
        return SnakeyProtocol(name: name)
    }

    private var state: String {
        if tunnel.isOpenVPN && model.status?.openvpn == false {
            return tr("this helper was built without OpenVPN")
        }
        if tunnel.isSnakey && model.status?.snakey == false {
            return tr("this helper cannot run Snakey tunnels")
        }
        if tunnel.missesSignIn { return tr("needs a user name and password") }
        if !tunnel.enabled { return tr("off") }
        guard let status else { return tr("not used by a policy that is on") }
        if status.isRestarting { return tr("restarting…") }
        if let error = status.error, !error.isEmpty { return said(error) }
        if !status.running { return tr("stopped") }
        guard let seen = status.lastHandshake else { return tr("waiting for the server") }
        let over = status.protocol.map { tr(" over \($0)") } ?? ""
        return tr("connected\(over), last contact \(seen.formatted(.relative(presentation: .numeric)))")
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
    @State private var showsProfile: Bool
    @State private var leaving = false
    /// What the editor opened with.
    private let first: Tunnel
    /// "Edit Again": what it opened with was not saved either.
    private let refused: Bool
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?

    init(tunnel: Tunnel, refused: Bool = false) {
        self.refused = refused
        // SNAKE_TEST_PROFILE=1 starts with the profile open (for pictures).
        _showsProfile = State(initialValue: ProcessInfo.processInfo.environment["SNAKE_TEST_PROFILE"] == "1")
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
                                    .font(.callout.monospaced())
                                    .lineLimit(3)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                                    .multilineTextAlignment(.trailing)
                            }
                            Button("Copy Device Code", systemImage: "doc.on.doc") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(code, forType: .string)
                            }
                        }
                        LabeledContent("Pin") {
                            Text(device.pin)
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                                .multilineTextAlignment(.trailing)
                        }
                        if let mambaKey = tunnel.snakeyMambaKey {
                            LabeledContent("Mamba Key") {
                                Text(mambaKey)
                                    .font(.callout.monospaced())
                                    .textSelection(.enabled)
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                    } header: {
                        Text(model.computer == nil ? tr("This Device") : model.hereFirst)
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
                            Button("Show Path…") { path = ShownPath(tunnel: tunnel.id, name: tunnel.label) }
                                .disabled(model.status?.tunnels.contains { $0.id == tunnel.id && $0.running } != true)
                        } header: {
                            Text("Connection")
                        } footer: {
                            Text(tr("Automatic tries \(offered.map(\.name).joined(separator: tr(", then "))), and uses the first that answers. Pick one to use only that one: Mamba is the lightest, Krait reaches a server with no open port, Viper looks like ordinary HTTP/3, Cobra and Boa get through networks that block UDP (Cobra is faster, Boa works through a CDN). Only the protocols this server offers are listed.\n\nPace Uploads with BBR: off by default, because the connections inside the tunnel already control their own speed. Try it on a slow or lossy upload link. It changes only what \(model.here) sends over Viper.") + (tunnel.snakeyPassthrough == nil ? "" : "\n\n" + Tunnel.passthroughNote(model.computer == nil ? tr("Mac") : tr("computer"))) + "\n\n" + fastHopText)
                        }
                    }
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
                Section {
                    // A standard disclosure triangle (HIG "Disclosure
                    // controls": points inward when hidden, down when shown,
                    // with a descriptive label). The label is a plain,
                    // borderless button so a click on the title opens it
                    // too, not only a click on the small triangle.
                    DisclosureGroup(isExpanded: $showsProfile) {
                        TextEditor(text: $tunnel.conf)
                            .font(.callout.monospaced())
                            .autocorrectionDisabled()
                            .frame(minHeight: 220)
                            .accessibilityLabel("VPN Profile")
                    } label: {
                        Button {
                            withAnimation { showsProfile.toggle() }
                        } label: {
                            Text("VPN Profile")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text(profileNote)
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .sheet(item: $path) { model.pathSheet($0) }
            .asksToDiscard(changed, asking: $leaving) { dismiss() }
            .navigationTitle(tunnel.name.isEmpty ? tr("Tunnel") : tunnel.label)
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
        .frame(minWidth: 460, minHeight: showsProfile ? 560 : (tunnel.isOpenVPN ? 420 : (tunnel.isSnakey ? 620 : 280)))
    }

    private var nameTaken: Bool {
        model.config.tunnelNameTaken(tunnel.name, type: tunnel.type, except: tunnel.id)
    }

    private var profileNote: String {
        let what: String
        switch tunnel.type {
        case TunnelType.openVPN: what = tr("the text of the .ovpn file")
        case TunnelType.snakey: what = tr("what the helper made from the invite, with this device’s key")
        default: what = tr("the text of the WireGuard .conf file")
        }
        return tr("The profile is \(what). It holds this tunnel’s keys, so open it only where nobody else can see the screen. A change takes effect when you save: the tunnel then connects again with the new text, and its line in the list says what is wrong if the text cannot be used.")
    }

    private var signInNote: String {
        let kept = tr("The helper keeps them in its settings file, which only an administrator of \(model.here) can read.")
        if tunnel.asksForSignIn {
            return tr("This server asks for a user name and password. ") + kept
        }
        return tr("This profile does not ask for a user name and password, so these can stay empty. ") + kept
    }

    private func save() {
        var t = tunnel
        t.name = t.name.trimmingCharacters(in: .whitespaces)
        // Text boxes turn straight quotes into curly ones on some
        // settings; a profile has none of its own.
        t.conf = TunnelProfile.tidied(t.conf)
        if t.isOpenVPN {
            t.username = username.isEmpty ? nil : username
            t.password = password.isEmpty ? nil : password
        }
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
        model.apply(c, what: tr("Saving “\(t.name)”"), draft: .tunnel(t), base: base)
        dismiss()
    }
}

/// Adds a tunnel from text: a configuration copied from a mail, a note
/// or a provider's web page.
struct PasteSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// Called with the tunnel once it is saved.
    let added: (Tunnel) -> Void

    @State private var name = ""
    @State private var text = ""
    @State private var working = false
    @State private var complaint: String?
    /// Off once the sheet is closed: a refused save then becomes an alert.
    @State private var shown = SheetShown()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text("Tokyo"))
                }
                Section {
                    TextEditor(text: $text)
                        .font(.callout.monospaced())
                        .autocorrectionDisabled()
                        .frame(minHeight: 200)
                        .accessibilityLabel("Configuration")
                    Button("Paste", systemImage: "doc.on.clipboard") {
                        text = NSPasteboard.general.string(forType: .string) ?? text
                    }
                } header: {
                    Text("Configuration")
                } footer: {
                    Text("The text of a WireGuard .conf or an OpenVPN .ovpn file. It holds this tunnel’s keys, which stay on \(model.here).")
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Paste Configuration")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }
                        .disabled(working || name.trimmingCharacters(in: .whitespaces).isEmpty
                            || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .frame(minWidth: 480, minHeight: 460)
        .onDisappear { shown.isShown = false }
    }

    private func add() {
        guard Snakey.invite(in: text) == nil else {
            complaint = tr("This is a Snakey invite. Add it with Paste Snakey Invite in the Add Tunnel menu.")
            return
        }
        guard TunnelProfile.looksRight(text) else {
            complaint = tr("This is not the text of a WireGuard or OpenVPN file: it has neither an [Interface] section nor a remote line.")
            return
        }
        working = true
        complaint = nil
        Task {
            defer { working = false }
            var c = model.config
            let tunnel = c.addTunnel(name: name, text: text)
            if let refused = await model.save(c, sheet: tr("Adding the tunnel"), shown: shown) {
                complaint = refused
                return
            }
            // Closed meanwhile: nothing opens next.
            guard shown.isShown else { return }
            added(tunnel)
            dismiss()
        }
    }
}

/// Makes a snakey tunnel from the invite of a server.
struct SnakeyInviteSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// Called with the tunnel once it is saved.
    let added: (Tunnel) -> Void

    @State private var name = "Snakey"
    /// nil: its own name.
    @State private var typedDevice: String?
    @State private var invite = ""
    @State private var working = false
    @State private var complaint: String?
    /// Off once the sheet is closed: a refused save then becomes an alert.
    @State private var shown = SheetShown()
    private var device: String { typedDevice ?? model.deviceName }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Invite", text: $invite, axis: .vertical)
                        .lineLimit(3...6)
                        .font(.callout.monospaced())
                    Button("Paste", systemImage: "doc.on.clipboard") {
                        invite = NSPasteboard.general.string(forType: .string) ?? invite
                    }
                } footer: {
                    Text("The line that starts with “snakey-invite:”. The server’s owner gets it from “snakey device invite” on the server.")
                }
                Section {
                    TextField("Tunnel Name", text: $name)
                    TextField(model.computer == nil ? tr("This Device’s Name") : tr("Name of \(model.here)"), text: Binding(get: { device }, set: { typedDevice = $0 }))
                } footer: {
                    Text("The helper makes a new key for this device. The key stays on \(model.here); the server’s owner gets only its device code, which the next step shows.")
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Snakey Invite")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }
                        .disabled(working || Snakey.invite(in: invite) == nil || trimmed(name).isEmpty || trimmed(device).isEmpty)
                }
            }
        }
        .frame(minWidth: 480, minHeight: 400)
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
                var c = model.config
                let tunnel = c.addSnakey(name: trimmed(name), made: made)
                if let refused = await model.save(c, sheet: tr("Adding the tunnel"), shown: shown) {
                    complaint = refused
                    return
                }
                added(tunnel)
                dismiss()
            } catch {
                complaint = error.localizedDescription
            }
        }
    }
}
