import SnakeMobile
import SwiftUI

// The parts of a computer that this device manages, on its page and on the
// pages of its own (DevicesView.swift; as mac/Sources/Snake/ComputersPage.swift).

/// A page about one computer.
enum ComputerPlace: Hashable {
    case server(Computer), page(Computer, ComputerPage)

    var computer: Computer {
        switch self {
        case .server(let c), .page(let c, _): c
        }
    }

    // The name and address may change while the page is open.
    static func == (a: ComputerPlace, b: ComputerPlace) -> Bool {
        switch (a, b) {
        case (.server(let x), .server(let y)): x.id == y.id
        case (.page(let x, let p), .page(let y, let q)): x.id == y.id && p == q
        default: false
        }
    }

    func hash(into hasher: inout Hasher) { hasher.combine(computer.id) }
}

/// The pages this device has for itself too.
enum ComputerPage: CaseIterable {
    case policies, lists, profiles, tunnels, routers, standard, activity, diagnostics

    var title: String {
        switch self {
        case .policies: tr("Policies")
        case .lists: tr("Rule Lists")
        case .profiles: tr("Profiles")
        case .tunnels: tr("Exits")
        case .routers: tr("Routers")
        case .standard: tr("Default")
        case .activity: tr("Activity")
        case .diagnostics: tr("Diagnostics")
        }
    }

    var symbol: String {
        switch self {
        case .policies: "arrow.triangle.branch"
        case .lists: "list.bullet.clipboard"
        case .profiles: "rectangle.stack"
        case .tunnels: "arrow.up.forward.square"
        case .routers: "wifi.router"
        case .standard: "square.grid.2x2"
        case .activity: "list.bullet.rectangle"
        case .diagnostics: "stethoscope"
        }
    }
}

struct ComputerPlaceView: View {
    @Environment(AppModel.self) private var app
    let place: ComputerPlace

    var body: some View {
        if let there = app.computers.model(of: place.computer) {
            Group {
                switch place {
                case .server: ComputerServerView()
                case .page(let c, let page):
                    Group {
                        switch page {
                        case .policies: PoliciesView(of: c.id)
                        case .lists: RuleListsView()
                        case .profiles: ProfilesView()
                        case .tunnels: TunnelsView()
                        case .routers: RouterView()
                        case .standard: GlobalSettingsView()
                        case .activity: ActivityView()
                        case .diagnostics: DiagnosticsView()
                        }
                    }
                    .navigationBarTitleDisplayMode(.inline)
                    .environment(there.pages)
                }
            }
            .environment(there)
        } else {
            ContentUnavailableView("Not on the List Any More", systemImage: "desktopcomputer")
        }
    }
}

/// Shown in place of a computer's page while it cannot be reached.
struct ComputerMissing: View {
    @Environment(ComputerModel.self) private var model

    var body: some View {
        if let why = model.problem {
            ContentUnavailableView {
                Label("Cannot Reach \(model.here)", systemImage: "desktopcomputer.trianglebadge.exclamationmark")
            } description: {
                Text(why.sentence)
            }
        } else {
            ProgressView("Connecting to \(model.here)…")
        }
    }
}

/// A computer's state, its tunnels and the way to its pages.
struct ComputerSections: View {
    @Environment(ComputerModel.self) private var model
    @State private var path: ShownPath?

    var body: some View {
        if let s = model.status {
            if let p = s.paused {
                Section {
                    LabeledContent {
                        Button("Resume") { model.pages.resume() }.buttonStyle(.borderedProminent)
                    } label: {
                        Label(p.text, systemImage: "pause.circle.fill")
                    }
                } footer: {
                    Text("Every app there goes out directly, as if Snake were off; kill switches too.")
                }
            }
            Section {
                if model.pages.fullAccess {
                    ForEach(ComputerPage.allCases, id: \.self) { page in
                        NavigationLink(value: ComputerPlace.page(model.computer, page)) {
                            Label(page.title, systemImage: page.symbol)
                        }
                    }
                }
                if !s.isRouter {
                    NavigationLink(value: ComputerPlace.server(model.computer)) {
                        Label("Snake Server", systemImage: "server.rack")
                    }
                }
                LabeledContent("Version", value: s.version)
                    // On one row: a group would show it once for each of its sections.
                    .sheet(item: $path) { model.pages.pathSheet($0) }
            } footer: {
                if s.isRouter {
                    Text(s.stopped == true ? tr("Snake is off on \(model.here).") : tr("This is a router. Everything else is set on its own page."))
                } else {
                    Text(tr("Snake Server: the devices that connect through \(model.here).")
                        + (model.pages.fullAccess || s.stopped == true ? "" : tr(" Update Snake there to change its policies and tunnels and see its activity from this \(deviceName).")))
                }
            }
            if !model.pages.fullAccess && s.stopped != true {
                Section("Policies") {
                    if let list = model.policies {
                        if list.isEmpty { Text("No policies.").foregroundStyle(.secondary) }
                        ForEach(list) { p in
                            Toggle(isOn: Binding(get: { p.on }, set: { model.setPolicy(p, on: $0) })) {
                                Text(p.name)
                                Text(p.detail)
                            }
                        }
                    } else {
                        ProgressView()
                    }
                }
            }
            if !s.tunnels.isEmpty {
                Section {
                    ForEach(s.tunnels) { t in tunnel(t, acts: !s.isRouter) }
                } header: {
                    Text("Tunnels")
                } footer: {
                    if !s.isRouter { Text("Swipe a tunnel to restart it.") }
                }
            }
        } else if let why = model.problem {
            Section { ServerWarning(text: tr("Cannot reach \(model.here). \(why.sentence)")) }
        } else {
            Section { ProgressView("Connecting to \(model.here)…") }
        }
    }

    private func tunnel(_ t: TunnelStatus, acts: Bool) -> some View {
        LabeledContent {
            Text(t.shortState)
        } label: {
            Text(t.label)
            if let health = model.pages.healthText(t) { Text(health) }
        }
            .swipeActions {
                if t.running && acts {
                    Button("Restart", systemImage: "arrow.clockwise") { model.pages.restartTunnel(t.id) }.tint(.blue)
                }
            }
            .contextMenu {
                if acts {
                    Button("Restart", systemImage: "arrow.clockwise") { model.pages.restartTunnel(t.id) }
                        .disabled(!t.running)
                    Button("Check Now", systemImage: "stethoscope") { model.pages.checkTunnel(t.id) }
                        .disabled(!t.running)
                    Button("Show Path", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { path = ShownPath(tunnel: t.id, name: t.label) }
                        .disabled(!t.running)
                }
            }
    }
}

/// Pauses the routing of the computer in its environment, and ends a pause.
struct ComputerPause: View {
    @Environment(ComputerModel.self) private var model

    var body: some View {
        if model.status?.paused != nil {
            Button("Resume", systemImage: "play.fill") { model.pages.resume() }
        } else if model.status?.isRouter != true {
            Menu("Pause", systemImage: "pause") {
                Section("Everything There Goes Out Directly, Kill Switches Too") {
                    Button("For 5 Minutes") { model.pages.pause(minutes: 5) }
                    Button("For 30 Minutes") { model.pages.pause(minutes: 30) }
                    Button("For 1 Hour") { model.pages.pause(minutes: 60) }
                    Button("Until I Resume") { model.pages.pause(minutes: 0) }
                }
            }
            .disabled(model.status == nil)
        }
    }
}

/// A computer's name on this device and its address.
struct ComputerSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State var computer: Computer

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Name") {
                        TextField("Name", text: $computer.name).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Address") {
                        TextField("Address", text: $computer.addr, prompt: Text("192.168.1.20:7446"))
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                    }
                } footer: {
                    Text("The name is only for this \(deviceName). Change the address when the computer got another one on the network. Its name there, such as studio.local, keeps working.")
                }
            }
            .autocorrectionDisabled()
            .navigationTitle("Edit Computer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        app.computers.change(trimmed)
                        dismiss()
                    }
                    .disabled(trimmed.name.isEmpty || trimmed.addr.isEmpty)
                }
            }
        }
        .holdsNotices()
    }

    private var trimmed: Computer {
        var c = computer
        c.name = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
        c.addr = c.addr.trimmingCharacters(in: .whitespacesAndNewlines)
        return c
    }
}
