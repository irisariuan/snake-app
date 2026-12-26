import SnakeKit
import SwiftUI

/// Other computers with Snake that this Mac manages, and the devices that
/// may manage this Mac. All on the same network.
struct ComputersPage: View {
    @Environment(AppModel.self) private var model
    @State private var sheet: Sheet?
    @State private var removing: Removing?
    @State private var shownForTest = false

    private enum Sheet: Identifiable {
        case add
        case edit(Computer)
        case pair

        var id: String {
            switch self {
            case .add: "add"
            case .edit(let c): "edit-\(c.id)"
            case .pair: "pair"
            }
        }
    }

    private enum Removing {
        case computer(Computer)
        case controller(ControlView.Controller)

        var name: String {
            switch self {
            case .computer(let c): c.name
            case .controller(let c): c.name
            }
        }
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.computerPath) {
            Group {
                if model.status == nil {
                    HelperMissing()
                } else {
                    Form {
                        others
                        thisMac
                    }
                    .formStyle(.grouped)
                }
            }
            .navigationTitle("Computers")
            .navigationDestination(for: ComputerPlace.self) { place in
                if let there = model.model(of: place.id) {
                    Group {
                        switch place {
                        case .computer: ComputerPage()
                        case .page(_, let page) where page != .server && !there.configRead: ComputerMissing()
                        case .page(let id, .policies): PoliciesPage(of: id)
                        case .page(_, .lists): RuleListsPage()
                        case .page(_, .diagnostics): DiagnosticsPage()
                        case .page(_, .profiles): ProfilesPage()
                        case .page(_, .allApps): AllAppsPage()
                        case .page(_, .tunnels): TunnelsPage()
                        case .page(_, .router): RouterPage()
                        case .page(_, .activity): ActivityPage()
                        case .page: ServerPage()
                        }
                    }
                    .environment(there)
                    .task {
                        while !Task.isCancelled {
                            await there.refresh()
                            try? await Task.sleep(for: .seconds(2))
                        }
                        there.forgetRecords()
                    }
                    // Another computer's page is another page: its task
                    // and its sheets are not this one's.
                    .id(place)
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await model.refreshComputers()
                openForTest()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .add: SnakeyPairSheet(toManage: true)
            case .edit(let c): ComputerSheet(computer: c)
            case .pair: ServerPairSheet(toManage: true)
            }
        }
        .confirmationDialog(
            "Remove “\(removing?.name ?? "")”?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { r in
            Button("Remove", role: .destructive) {
                switch r {
                case .computer(let c): model.remove(c)
                case .controller(let c): model.remove(c)
                }
            }
        } message: { r in
            switch r {
            case .computer: Text("This Mac can no longer manage it, until you pair again. This Mac also stays on its list of devices: remove it there too.")
            case .controller: Text("It can no longer manage this Mac, until you pair it again.")
            }
        }
    }

    /// SNAKE_TEST_EDIT=computers-… opens a page or sheet (for pictures).
    private func openForTest() {
        guard !shownForTest, model.computers != nil else { return }
        shownForTest = true
        switch ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] {
        case "computers-computer": model.computerPath = [.computer("studio")]
        case "computers-server": model.show(.server, of: "studio")
        case "computers-policies": model.show(.policies, of: "studio")
        case "computers-tunnels": model.show(.tunnels, of: "studio")
        case "computers-activity": model.show(.activity, of: "studio")
        case "computers-allApps": model.show(.allApps, of: "studio")
        case "computers-router": model.show(.router, of: "studio")
        case "computers-add": sheet = .add
        case "computers-pair": sheet = .pair
        default: break
        }
    }

    @ViewBuilder private var others: some View {
        Section {
            if let list = model.computers {
                if list.isEmpty { Text("No computer yet.").foregroundStyle(.secondary) }
                ForEach(list) { c in
                    NavigationLink(value: ComputerPlace.computer(c.id)) {
                        LabeledContent(c.name, value: c.addr)
                    }
                    .contextMenu {
                        Button("Edit…") { sheet = .edit(c) }
                        Button("Remove…", role: .destructive) { removing = .computer(c) }
                    }
                }
                Button("Add a Computer…") { sheet = .add }
            } else if let why = model.computersProblem {
                ServerWarning(text: ServerView.sentence(why))
            } else {
                ProgressView().controlSize(.small)
            }
        } header: {
            Text("Computers You Manage")
        } footer: {
            Text("Manage Snake on another Mac, a Windows PC or a Linux computer on the same network, as you manage a router. Control-click a computer to change or remove it.")
        }
    }

    @ViewBuilder private var thisMac: some View {
        Section {
            if model.status?.stopped == true {
                LabeledContent("Snake is off, so no device can manage this Mac.") {
                    Button("Turn On") { model.turnOn() }
                }
            } else if let v = model.control {
                if let damaged = v.fileError {
                    ServerWarning(text: tr("The list of devices cannot be read, so nothing can be changed here: \(said(damaged))"))
                }
                Toggle("Let Other Devices Manage This Mac", isOn: Binding(
                    get: { model.control?.on ?? false }, set: { model.setControl($0) }))
                    .disabled(v.fileError != nil)
                if v.on, v.status.on, let error = v.status.error, !error.isEmpty {
                    ServerWarning(text: ServerView.sentence(error))
                }
                ForEach(v.controllers) { c in
                    Label(c.name, systemImage: "laptopcomputer.and.iphone")
                        .contextMenu {
                            Button("Remove…", role: .destructive) { removing = .controller(c) }
                        }
                }
                if v.on {
                    // The helper pairs only once it listens.
                    Button("Pair a Device…") { sheet = .pair }
                        .disabled(!v.status.running)
                }
            } else if let why = model.controlProblem {
                ServerWarning(text: ServerView.sentence(why))
            } else {
                ProgressView().controlSize(.small)
            }
        } header: {
            Text("This Mac")
        } footer: {
            Text("Only devices you pair here, and only on the same network. They can do almost everything you can do here: see your activity and your tunnels’ keys, and change every setting. They cannot stop the helper or choose who manages this Mac. Control-click a device to remove it.")
        }
    }
}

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

/// One computer: its state, and its pages, which are the ones of this Mac.
/// The model in its environment is the computer's.
private struct ComputerPage: View {
    @Environment(AppModel.self) private var model
    @State private var path: ShownPath?

    var body: some View {
        Group {
            if let s = model.status {
                Form {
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
                }
                .formStyle(.grouped)
            } else {
                ComputerMissing()
            }
        }
        .navigationTitle(model.computer?.name ?? "")
        .sheet(item: $path) { model.pathSheet($0) }
        .toolbar {
            ToolbarItem {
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

/// A computer's name on this Mac and its address.
private struct ComputerSheet: View {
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
