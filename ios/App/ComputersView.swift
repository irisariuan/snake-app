import SnakeMobile
import SwiftUI

/// Other computers with Snake that this device manages, on the same
/// network (as mac/Sources/Snake/ComputersPage.swift).
struct ComputersView: View {
    @Environment(AppModel.self) private var app
    @State private var sheet: Sheet?
    @State private var removing: Computer?
    @State private var opened: ComputerPlace?
    @State private var shownForTest = false

    private enum Sheet: Identifiable {
        case add
        case edit(Computer)

        var id: String {
            switch self {
            case .add: "add"
            case .edit(let c): "edit-\(c.id)"
            }
        }
    }

    var body: some View {
        let model = app.computers
        List {
            Section {
                if let list = model.list {
                    if list.isEmpty { Text("No computer yet.").foregroundStyle(.secondary) }
                    ForEach(list) { c in
                        NavigationLink(value: ComputerPlace.computer(c)) {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.name)
                                    Text(c.addr).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: "desktopcomputer")
                            }
                        }
                        .swipeActions {
                            Button("Remove", role: .destructive) { removing = c }
                            Button("Edit") { sheet = .edit(c) }
                        }
                        .contextMenu {
                            Button("Edit", systemImage: "pencil") { sheet = .edit(c) }
                            Button("Remove", systemImage: "trash", role: .destructive) { removing = c }
                        }
                    }
                } else if let why = model.problem {
                    ServerWarning(text: why.sentence)
                } else {
                    ProgressView()
                }
                Button("Add a Computer", systemImage: "plus") { sheet = .add }
                    .disabled(model.list == nil)
            } footer: {
                Text("Manage Snake on a Mac, a Windows PC or a Linux computer on the same network, as you manage a router. On the computer, open Computers in Snake first and switch on that other devices may manage it.")
            }
        }
        .navigationTitle("Computers")
        .navigationDestination(for: ComputerPlace.self) { ComputerPlaceView(place: $0) }
        .navigationDestination(item: $opened) { ComputerPlaceView(place: $0) }
        .polling {
            await model.refresh()
            openForTest()
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .add: SnakeyPairSheet(toManage: true)
            case .edit(let c): ComputerSheet(computer: c)
            }
        }
        .confirmationDialog(
            "Remove “\(removing?.name ?? "")”?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing
        ) { c in
            Button("Remove", role: .destructive) { model.remove(c) }
        } message: { _ in
            Text("This \(deviceName) can no longer manage it, until you pair again. It also stays on that computer’s list of devices: remove it there too.")
        }
    }

    /// SNAKE_OPEN=computers-… opens a page or sheet (for pictures).
    private func openForTest() {
        guard !shownForTest, let first = app.computers.list?.first else { return }
        shownForTest = true
        switch ProcessInfo.processInfo.environment["SNAKE_OPEN"] {
        case "computers-computer": opened = .computer(first)
        case "computers-server", "computers-pair", "computers-client": opened = .server(first)
        case "computers-add": sheet = .add
        default: break
        }
    }
}

/// A page about one computer.
enum ComputerPlace: Hashable {
    case computer(Computer), server(Computer)

    var computer: Computer {
        switch self {
        case .computer(let c), .server(let c): c
        }
    }

    // The name and address may change while the page is open.
    static func == (a: ComputerPlace, b: ComputerPlace) -> Bool {
        switch (a, b) {
        case (.computer(let x), .computer(let y)), (.server(let x), .server(let y)): x.id == y.id
        default: false
        }
    }

    func hash(into hasher: inout Hasher) { hasher.combine(computer.id) }
}

private struct ComputerPlaceView: View {
    @Environment(AppModel.self) private var app
    let place: ComputerPlace

    var body: some View {
        if let there = app.computers.model(of: place.computer) {
            Group {
                switch place {
                case .computer: ComputerView()
                case .server: ComputerServerView()
                }
            }
            .environment(there)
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

/// One computer: its state, its policies' switches, its tunnels and the
/// way to its server.
private struct ComputerView: View {
    @Environment(ComputerModel.self) private var model

    var body: some View {
        // Not a Group, which hands the polling to what it shows now.
        ZStack {
            if let s = model.status {
                List {
                    if let p = s.paused {
                        Section {
                            LabeledContent {
                                Button("Resume") { model.resume() }.buttonStyle(.borderedProminent)
                            } label: {
                                Label(p.text, systemImage: "pause.circle.fill")
                            }
                        } footer: {
                            Text("Every app there goes out directly, as if Snake were off; kill switches too.")
                        }
                    }
                    Section {
                        NavigationLink(value: ComputerPlace.server(model.computer)) {
                            Label("Server", systemImage: "server.rack")
                        }
                        LabeledContent("Version", value: s.version)
                    } footer: {
                        Text("Server: the devices that connect through \(model.here).")
                    }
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
                    if !s.tunnels.isEmpty {
                        Section {
                            ForEach(s.tunnels) { t in tunnel(t) }
                        } header: {
                            Text("Tunnels")
                        } footer: {
                            Text("Swipe a tunnel to restart it.")
                        }
                    }
                }
            } else {
                ComputerMissing()
            }
        }
        .navigationTitle(model.computer.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if model.status?.paused != nil {
                    Button("Resume", systemImage: "play.fill") { model.resume() }
                } else {
                    Menu("Pause", systemImage: "pause") {
                        Section("Everything There Goes Out Directly, Kill Switches Too") {
                            Button("For 5 Minutes") { model.pause(minutes: 5) }
                            Button("For 30 Minutes") { model.pause(minutes: 30) }
                            Button("For 1 Hour") { model.pause(minutes: 60) }
                            Button("Until I Resume") { model.pause(minutes: 0) }
                        }
                    }
                    .disabled(model.status == nil)
                }
            }
        }
        .polling { await model.refresh() }
    }

    private func tunnel(_ t: TunnelStatus) -> some View {
        LabeledContent(t.label, value: t.shortState)
            .swipeActions {
                if t.running {
                    Button("Restart", systemImage: "arrow.clockwise") { model.restartTunnel(t) }.tint(.blue)
                }
            }
            .contextMenu {
                Button("Restart", systemImage: "arrow.clockwise") { model.restartTunnel(t) }
                    .disabled(!t.running)
            }
    }
}

/// A computer's name on this device and its address.
private struct ComputerSheet: View {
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
