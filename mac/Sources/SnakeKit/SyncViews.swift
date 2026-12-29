#if canImport(SwiftUI)
import SwiftUI

// What the Mac and the iPhone show of the sync through iCloud.

/// The switch, and what came of the last sync.
public struct PolicySyncSections: View {
    private let sync: PolicySync
    private let config: ClientConfig
    private let apply: (ClientConfig) -> Void
    @State private var leaving = false
    @State private var startingOver = false
    @State private var startingAnew = false

    /// - Parameter apply: shows new settings at once and saves them.
    public init(sync: PolicySync, config: ClientConfig, apply: @escaping (ClientConfig) -> Void) {
        self.sync = sync
        self.apply = apply
        self.config = config
    }

    public var body: some View {
        Section {
            Toggle("Sync Policies with iCloud", isOn: Binding(
                get: { sync.isOn },
                set: { on in
                    if on { Task { await sync.turnOn() } } else { sync.turnOff() }
                }))
            if sync.isOn {
                LabeledContent("Last Sync") {
                    if sync.busy {
                        ProgressView().controlSize(.small)
                    } else if let last = sync.last {
                        Text(last, format: .dateTime.month().day().hour().minute())
                    } else {
                        Text("Never")
                    }
                }
                Button("Sync Now") { Task { await sync.syncNow() } }
                    .disabled(sync.busy)
            }
            if let problem = sync.problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                if sync.isLocked {
                    Button("Start Over in iCloud…") { startingAnew = true }
                        .disabled(sync.busy)
                        .confirmationDialog("Replace what Snake keeps in iCloud?", isPresented: $startingAnew, titleVisibility: .visible) {
                            Button("Start Over", role: .destructive) { Task { await sync.startOver() } }
                        } message: {
                            Text("What this device has goes to iCloud in its place. Your other devices add what they have when they sync next.")
                        }
                }
            }
            if let problem = sync.storageProblem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                if sync.storagesLocked {
                    Button("Start Over in iCloud…") { startingOver = true }
                        .disabled(sync.busy)
                        .confirmationDialog("Replace what extensions stored in iCloud?", isPresented: $startingOver, titleVisibility: .visible) {
                            Button("Start Over", role: .destructive) { Task { await sync.startStoragesOver() } }
                        } message: {
                            Text("What this device has goes to iCloud in its place. Your other devices add what they have when they sync next.")
                        }
                }
            }
        } footer: {
            Text("Keeps policies, exits, folders, rule lists, extensions, profiles and the settings for encrypted DNS the same on your Mac, iPhone and iPad. Each device asks before it runs an extension. What extensions store in iCloud goes along too, on devices where you allowed that. Which profile runs, and which one is the default, is up to each device. Saved routers stay on this device. Rules for apps work on the Mac only. In iCloud all this is locked with a key that only your devices have, in iCloud Keychain, so that has to be on.")
        }
        if sync.isOn {
            SwitchesSection(sync: sync)
            DNSSection(sync: sync, config: config)
            Section {
                Toggle("Accept MITM Rules from My Other Devices", isOn: Binding(get: { sync.acceptsMITM }, set: { sync.setAcceptsMITM($0) }))
            } footer: {
                Text("Off: new MITM rules from another device wait for your yes in the MITM tab of the policy, and the ones you agreed to before go on. On: they are used here at once, also those that let Snake read and change more of your traffic. So whoever can change policies on one of your devices can do that here too. A policy whose rules wait already still needs your yes first. This switch counts for this device only.")
            }
            Section {
                Toggle("Sync Tunnels Saved in iCloud", isOn: Binding(
                    get: { sync.withTunnels },
                    set: { on in
                        if on { Task { await sync.addTunnels() } } else { leaving = true }
                    }))
                    .confirmationDialog("Remove the tunnels from iCloud too?", isPresented: $leaving, titleVisibility: .visible) {
                        Button("Remove from iCloud", role: .destructive) { Task { await sync.leaveTunnels(removing: true) } }
                        Button("Keep in iCloud") { Task { await sync.leaveTunnels(removing: false) } }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Every device keeps the tunnels it has. Removing them from iCloud ends this on your other devices as well.")
                    }
                if let problem = sync.tunnelProblem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            } footer: {
                Text("Brings the tunnels that are saved in iCloud to this device, with their keys, user names and passwords. In iCloud they are locked with a key that only your devices have, in iCloud Keychain. Most servers let a key be used by one device at a time: two devices that use the same tunnel at once can cut each other off. A device that has its own tunnel of the same name keeps it.")
            }
            if sync.withTunnels, !config.tunnels.isEmpty {
                Section {
                    ForEach(config.tunnels) { t in SavedToggle(sync: sync, tunnel: t.id, title: t.label) }
                } header: {
                    Text("Save in iCloud")
                } footer: {
                    Text("A tunnel that is not saved in iCloud stays on this device. Your other devices see only its name, and only in exits that sync all tunnels. One that you switch off is taken out of iCloud, and every device keeps what it has.")
                }
            }
        }
        let missing = config.missingTunnels
        if sync.isOn, !missing.isEmpty {
            Section {
                ForEach(missing, id: \.id) { m in
                    LabeledContent(m.name ?? "") {
                        Menu("Choose a Tunnel") {
                            ForEach(config.tunnels) { t in
                                Button(t.label) { apply(sync.use(t.id, for: m, in: config)) }
                            }
                        }
                        .fixedSize()
                        .disabled(config.tunnels.isEmpty)
                    }
                }
            } header: {
                Text("Tunnels Not on This Device")
            } footer: {
                sync.withTunnels
                    ? Text("Your policies use these tunnels of your other devices. Save one in iCloud on the device that has it, or choose one of this device to use in its place. Until then, traffic with no other tunnel is blocked and never goes out directly.")
                    : Text("Your policies use these tunnels of your other devices. Switch on “Sync Tunnels Saved in iCloud” to bring those that are saved there, or choose one of this device to use in its place. Until then, traffic with no other tunnel is blocked and never goes out directly.")
            }
        }
        if !sync.notes.isEmpty {
            Section {
                ForEach(sync.notes) { n in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n.what.text)
                        Text(n.date, format: .dateTime.month().day().hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Button("Clear") { sync.clearNotes() }
            } header: {
                Text("Sync Notes")
            }
        }
    }
}

/// Whether this device syncs the settings for encrypted DNS. Of anything else,
/// each thing has its own choice (KeepHereSection).
private struct DNSSection: View {
    let sync: PolicySync
    let config: ClientConfig
    @State private var asking = false
    @State private var problem: String?

    var body: some View {
        Section {
            Toggle("Sync the Encrypted DNS Settings", isOn: Binding(
                get: { sync.withDNS || asking },
                set: { on in
                    problem = nil
                    if on, sync.differsInDNS(config) { asking = true } else { sync.setSyncsDNS(on) }
                }))
                .confirmationDialog("Which encrypted DNS settings should all devices have?", isPresented: $asking, titleVisibility: .visible) {
                    Button("Use This Device’s Everywhere") { sync.setSyncsDNS(true) }
                    Button("Use the Ones in iCloud") { Task { problem = await sync.takeDNS() } }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("They are not the same here and in iCloud.")
                }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
        } footer: {
            Text("When this is off, this device has its own settings for encrypted DNS. To keep a policy, an exit, a list or something else only on this device, use “Sync” in its settings.")
        }
    }
}

/// Whether this device syncs which policies are on. Before it does so again,
/// it says what that changes here.
private struct SwitchesSection: View {
    let sync: PolicySync
    @State private var changes: [SwitchChange] = []
    @State private var looking = false
    @State private var failed = false

    var body: some View {
        Section {
            Toggle("Sync Which Policies Are On", isOn: Binding(
                get: { sync.withSwitches || looking || !changes.isEmpty },
                set: { on in
                    (changes, failed) = ([], false)
                    if on { look() } else { Task { await sync.keepSwitches() } }
                }))
                .disabled(looking)
            if !changes.isEmpty {
                Text("On this device, iCloud changes these:")
                ForEach(changes) { c in
                    LabeledContent {
                        c.on ? Text("Turns On") : Text("Turns Off")
                    } label: {
                        Text(verbatim: c.name)
                        if c.isFolder { Text("Folder") }
                        if let p = c.profile { Text("In the profile “\(p)”") }
                    }
                }
                Button("Use These") {
                    take(changes)
                }
                .disabled(looking)
                Button("Cancel", role: .cancel) { changes = [] }
                    .disabled(looking)
            }
            if failed {
                Label("The switches from iCloud could not all be used. Try again later.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        } footer: {
            Text("When this is off, this device has its own switches for policies and folders, also in profiles. A policy that is new from another device is switched off here, and one that you make here is switched off on your other devices.")
        }
    }

    private func look() {
        looking = true
        Task {
            var new = await sync.switchesToTake()
            if new?.isEmpty == true { new = await sync.takeSwitches([]) }
            (changes, failed, looking) = (new ?? [], new == nil, false)
        }
    }

    /// Shows the list again when iCloud has changed since.
    private func take(_ shown: [SwitchChange]) {
        looking = true
        Task {
            let new = await sync.takeSwitches(shown)
            (changes, failed, looking) = (new ?? [], new == nil, false)
        }
    }
}

private struct SavedToggle: View {
    let sync: PolicySync
    let tunnel: String
    let title: String

    var body: some View {
        Toggle(title, isOn: Binding(
            get: { sync.isSaved(tunnel) },
            set: { on in Task { await sync.setSaved(tunnel, on) } }))
    }
}

/// On a tunnel's page: whether it is saved in iCloud.
public struct TunnelSyncSection: View {
    private let sync: PolicySync
    private let tunnel: String

    public init(sync: PolicySync, tunnel: String) {
        self.sync = sync
        self.tunnel = tunnel
    }

    public var body: some View {
        if sync.isOn {
            Section {
                SavedToggle(sync: sync, tunnel: tunnel, title: tr("Save in iCloud"))
                if sync.isSaved(tunnel), let problem = sync.tunnelProblem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            } footer: {
                if sync.withTunnels {
                    Text("Applies at once. Your other devices get the tunnel with its key, user name and password. Switched off, it is taken out of iCloud, and every device keeps what it has.")
                } else {
                    Text("Applies at once. Your other devices can get the tunnel with its key, user name and password, and this device gets the tunnels that are saved in iCloud.")
                }
            }
        }
    }
}

/// In the editor of an exit (or, with a helper from before exits, a policy):
/// which of its tunnels the devices share.
public struct SharedTunnelsSection: View {
    private let sync: PolicySync
    private let uid: String
    private let isExit: Bool
    private let tunnels: [Tunnel]
    @State private var asking: [Tunnel] = []

    /// - Parameters:
    ///   - policy: its uid.
    ///   - tunnels: this device's tunnels that the saved policy uses.
    public init(sync: PolicySync, policy: String, tunnels: [Tunnel]) {
        self.sync = sync
        (uid, isExit) = (policy, false)
        self.tunnels = tunnels
    }

    /// - Parameters:
    ///   - exit: its uid.
    ///   - tunnels: this device's tunnels that the saved exit uses.
    public init(sync: PolicySync, exit: String, tunnels: [Tunnel]) {
        self.sync = sync
        (uid, isExit) = (exit, true)
        self.tunnels = tunnels
    }

    public var body: some View {
        if sync.isOn {
            let shared = sync.tunnelsShared(of: uid), local = tunnels.filter { !sync.isInICloud($0.id) }
            Section {
                Picker("Tunnels to Sync", selection: Binding(
                    get: { shared },
                    set: { new in
                        if new == .all, shared != .all, !local.isEmpty { asking = local } else { choose(new) }
                    })) {
                    Text("None").tag(PolicyTunnels.own)
                    Text("Saved in iCloud").tag(PolicyTunnels.saved)
                    Text("All Tunnels").tag(PolicyTunnels.all)
                }
                .asksToSave($asking, sync: sync) { choose(.all, saving: $0) }
                if shared == .all, !local.isEmpty {
                    LabeledContent("Only on This Device") {
                        Text(verbatim: local.map(\.label).joined(separator: "\n"))
                    }
                    Button("Save in iCloud…") { asking = local }
                }
            } footer: {
                switch shared {
                case .own where isExit:
                    Text("Applies at once. Each device chooses its own tunnels here, and the rest of the exit is synced. When you choose another option, your other devices take over the tunnels of this device that it covers.")
                case .own:
                    Text("Applies at once. Each device chooses its own tunnels here, and the rest of the policy is synced. When you choose another option, your other devices take over the tunnels of this device that it covers.")
                case .saved:
                    Text("Applies at once. Your devices use the same tunnels here, of those saved in iCloud. A tunnel that is only on one device stays there, and the others do not see it. When you choose All Tunnels, your other devices take over the list of this device.")
                case .all where isExit:
                    Text("Applies at once. Your devices have the same list of tunnels here. One that you remove from this exit is removed on every device. A device that lacks a tunnel shows it under “Tunnels Not on This Device”.")
                case .all:
                    Text("Applies at once. Your devices have the same list of tunnels here. One that you remove from this policy is removed on every device. A device that lacks a tunnel shows it under “Tunnels Not on This Device”.")
                }
            }
        }
    }

    private func choose(_ new: PolicyTunnels, saving: Set<String> = []) {
        Task { await sync.setTunnelsShared(of: uid, new, saving: saving) }
    }
}

extension View {
    /// Asks before tunnels of this device go to iCloud with their keys.
    /// - Parameters:
    ///   - tunnels: which ones; empty: nothing to ask.
    ///   - answer: with those to save (their ids): all or none. Not called
    ///     when the person cancels.
    public func asksToSave(_ tunnels: Binding<[Tunnel]>, sync: PolicySync?, answer: @escaping (Set<String>) -> Void) -> some View {
        confirmationDialog(tr("Save these tunnels in iCloud too?"), isPresented: Binding(
            get: { !tunnels.wrappedValue.isEmpty }, set: { if !$0 { tunnels.wrappedValue = [] } }),
                           titleVisibility: .visible, presenting: tunnels.wrappedValue) { list in
            Button("Save in iCloud") { answer(Set(list.map(\.id))) }
            Button("Keep Only on This Device") { answer([]) }
            Button("Cancel", role: .cancel) {}
        } message: { list in
            let why = sync?.withTunnels == true
                ? tr("They are only on this device. Saved in iCloud, your other devices can get them with their keys, user names and passwords. Otherwise your other devices see only their names.")
                : tr("They are only on this device. Saved in iCloud, your other devices can get them with their keys, user names and passwords, and this device gets the tunnels that are saved in iCloud. Otherwise your other devices see only their names.")
            Text(verbatim: list.map(\.label).joined(separator: "\n") + "\n\n" + why)
        }
    }
}

/// What a policy, folder or the Default page names and this device lacks.
public struct MissingRows: View {
    @Binding private var missing: [Missing]?
    private let here: String
    private let chosen: Bool

    /// - Parameters:
    ///   - here: the device inside a sentence ("this Mac").
    ///   - chosen: a tunnel of this device is there.
    public init(_ missing: Binding<[Missing]?>, here: String, chosen: Bool) {
        _missing = missing
        self.here = here
        self.chosen = chosen
    }

    public var body: some View {
        ForEach((missing ?? []).filter { !chosen || !$0.isElsewhere }, id: \.self) { m in
            HStack {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                switch m.kind {
                case Missing.choice:
                    Text("This policy names no way that \(here) can use, so its traffic is blocked. Choose a tunnel or another way.")
                case Missing.router:
                    VStack(alignment: .leading) {
                        Text(m.name ?? "")
                        Text("A router not saved on \(here)").font(.caption).foregroundStyle(.secondary)
                    }
                default:
                    if m.isElsewhere {
                        Text("No tunnel of \(here) is chosen here. Your other devices may use their own. Until you choose one, the traffic is blocked.")
                    } else {
                        VStack(alignment: .leading) {
                            Text(m.name ?? "")
                            Text("A tunnel not on \(here)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Remove", systemImage: "minus.circle", role: .destructive) {
                        let left = (missing ?? []).filter { $0 != m }
                        missing = left.isEmpty ? nil : left
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
            }
        }
    }
}
#endif
