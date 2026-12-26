import SnakeKit
import SwiftUI

// The parts of a computer that this Mac manages, on its page and on the pages
// of its own (DevicesPage.swift).

/// Shown in place of a computer's page while it cannot be reached.
struct ComputerMissing: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let why = model.problem {
            ContentUnavailableView {
                Label("Cannot Reach \(model.here)", systemImage: "desktopcomputer.trianglebadge.exclamationmark")
            } description: {
                Text(ServerView.sentence(why))
            }
        } else {
            ProgressView("Connecting to \(model.here)…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A computer's state, and links to its pages, which are the ones of this Mac.
/// The model in its environment is the computer's.
struct ComputerSections: View {
    @Environment(AppModel.self) private var model
    @State private var path: ShownPath?

    var body: some View {
        if let s = model.status {
            if let p = s.paused {
                Section {
                    LabeledContent {
                        Button("Resume") { model.resume() }
                    } label: {
                        Label(p.text, systemImage: "pause.circle")
                        Text("Every app there goes out directly, as if Snake were off; kill switches too.")
                    }
                }
            }
            Section {
                if let id = model.computer?.id {
                    ForEach(Self.pages.filter { model.fullAccess || ($0.page == .server && !s.isRouter) }, id: \.page) { p in
                        NavigationLink(value: ComputerPlace.page(id, p.page)) {
                            Label(p.page.title, systemImage: p.page.symbol)
                            Text(p.about)
                        }
                    }
                }
                LabeledContent("Helper Version", value: s.version)
                    // On one row: a group would show it once for each of its sections.
                    .sheet(item: $path) { model.pathSheet($0) }
            } footer: {
                if s.isRouter {
                    Text(s.stopped == true ? tr("Snake is off on \(model.here).") : tr("This is a router. Everything else is set on its own page."))
                } else if !model.fullAccess {
                    Text("Update Snake there to change its policies and tunnels and see its activity from this Mac.")
                }
            }
            if !model.fullAccess { switches }
            if !s.tunnels.isEmpty {
                Section("Tunnels") {
                    ForEach(s.tunnels) { t in
                        TunnelStatusRow(status: t)
                            .contextMenu {
                                if !s.isRouter {
                                    Button("Restart") { model.restartTunnel(t.id) }
                                    Button("Check Now") { model.checkTunnel(t.id) }.disabled(!t.running)
                                    Button("Show Path…") { path = ShownPath(tunnel: t.id, name: t.label) }.disabled(!t.running)
                                }
                            }
                    }
                }
            }
        } else if let why = model.problem {
            Section { ServerWarning(text: tr("Cannot reach \(model.here). \(ServerView.sentence(why))")) }
        } else {
            Section { ProgressView("Connecting to \(model.here)…").controlSize(.small) }
        }
    }

    /// All an older Snake lets another computer do with its policies.
    private var switches: some View {
        Section("Policies") {
            if let list = model.policySwitches {
                if list.isEmpty { Text("No policies.").foregroundStyle(.secondary) }
                ForEach(list) { p in
                    Toggle(isOn: Binding(get: { p.on }, set: { model.setPolicySwitch(p, on: $0) })) {
                        Text(p.name)
                        Text(p.detail)
                    }
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    private static let pages: [(page: Page, about: String)] = [
        (.policies, tr("Which apps and sites go through which tunnel")),
        (.lists, tr("Lists of sites that policies share")),
        (.profiles, tr("Sets of policies, by network")),
        (.allApps, tr("Settings for every policy")),
        (.tunnels, tr("Add, change and remove its exits and tunnels")),
        (.router, tr("Working with my router")),
        (.server, tr("Devices that connect through it")),
        (.activity, tr("The connections of its apps")),
        (.diagnostics, tr("Look up names in DNS, and read Snake’s log there")),
    ]
}

/// Pauses the routing of the computer in its environment, and ends a pause.
struct ComputerPause: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.status?.paused != nil {
            Button("Resume", systemImage: "play.circle") { model.resume() }
                .help("Resume Routing There")
        } else if model.status?.isRouter != true {
            Menu("Pause", systemImage: "pause.circle") { PauseChoices().environment(model) }
                .help("Pause Routing There")
                .disabled(model.status == nil)
        }
    }
}

/// A computer's name on this Mac and its address.
struct ComputerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var computer: Computer

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $computer.name)
                    TextField("Address", text: $computer.addr, prompt: Text("192.168.1.20:7446"))
                } footer: {
                    Text("The name is only for this Mac. Change the address when the computer got another one on the network. Its name there, such as studio.local, keeps working.")
                }
            }
            .formStyle(.grouped)
            .autocorrectionDisabled()
            .navigationTitle("Edit Computer")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.change(trimmed)
                        dismiss()
                    }
                    .disabled(trimmed.name.isEmpty || trimmed.addr.isEmpty)
                }
            }
        }
        .frame(minWidth: 460, minHeight: 260)
    }

    private var trimmed: Computer {
        var c = computer
        c.name = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
        c.addr = c.addr.trimmingCharacters(in: .whitespacesAndNewlines)
        return c
    }
}
