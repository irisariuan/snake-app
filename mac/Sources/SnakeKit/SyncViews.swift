#if canImport(SwiftUI)
import SwiftUI

// What the Mac and the iPhone show of the sync through iCloud.

/// The switch, and what came of the last sync.
public struct PolicySyncSections: View {
    private let sync: PolicySync
    private let config: ClientConfig
    private let apply: (ClientConfig) -> Void
    @State private var leaving = false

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
            }
        } footer: {
            Text("Keeps policies, folders, rule lists and profiles the same on your Mac, iPhone and iPad, also which policies are on. Which profile runs is up to each device. Saved routers stay on this device. Rules for apps work on the Mac only.")
        }
        if sync.isOn || sync.tunnelProblem != nil {
            Section {
                if sync.isOn {
                    Toggle("Also Sync Tunnels and Their Keys", isOn: Binding(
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
                }
                if let problem = sync.tunnelProblem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            } footer: {
                Text("Puts the tunnels with their keys, user names and passwords in iCloud, locked with a key that only your devices have, in iCloud Keychain. Most servers let a key be used by one device at a time: two devices that use the same tunnel at once can cut each other off. A device that has its own tunnel of the same name keeps it.")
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
                Text("Your policies use these tunnels of your other devices. Add a tunnel with the same name here, or choose one of this device to use in its place. Until then, traffic with no other tunnel is blocked and never goes out directly.")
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
                Text("Changed on Two Devices")
            }
        }
    }
}

/// What a policy, folder or the Default page names and this device lacks.
public struct MissingRows: View {
    @Binding private var missing: [Missing]?
    private let here: String

    /// - Parameter here: the device inside a sentence ("this Mac").
    public init(_ missing: Binding<[Missing]?>, here: String) {
        _missing = missing
        self.here = here
    }

    public var body: some View {
        ForEach(missing ?? [], id: \.self) { m in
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
                    VStack(alignment: .leading) {
                        Text(m.name ?? "")
                        Text("A tunnel not on \(here)").font(.caption).foregroundStyle(.secondary)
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
