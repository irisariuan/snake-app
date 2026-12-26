import SnakeMobile
import SwiftUI

/// The routers and computers this device uses, each once with all that it is
/// to this device (as mac/Sources/Snake/DevicesPage.swift).
struct DevicesView: View {
    @Environment(AppModel.self) private var app
    @State private var path = NavigationPath()
    @State private var sheet: DeviceSheet?
    @State private var ending: DeviceEnd?
    @State private var search = ""
    @State private var shownForTest = false

    var body: some View {
        let cards = app.cards, shown = cards.filter { $0.matches(search) }
        return NavigationStack(path: $path) {
            List {
                Section {
                    if cards.isEmpty {
                        if app.computers.list != nil {
                            Text("No router or computer yet.").foregroundStyle(.secondary)
                        } else if app.computers.problem == nil {
                            ProgressView()
                        }
                    } else if shown.isEmpty {
                        Text("Nothing matches “\(search)”.").foregroundStyle(.secondary)
                    }
                    ForEach(shown) { card in row(card) }
                    if let why = app.computers.problem { ServerWarning(text: why.sentence) }
                    Button("Pair a Device", systemImage: "plus") { sheet = .add }
                        .disabled(app.computers.list == nil)
                } header: {
                    Text("Routers and Computers")
                } footer: {
                    Text("Each device is here once. Open it to choose what it does for this \(deviceName): exits through it, a tunnel to it, managing it.")
                }
                if search.isEmpty { network }
            }
            .navigationTitle("Devices")
            .searchable(text: $search, prompt: "Name, group or tag")
            .navigationDestination(for: String.self) { DeviceView(id: $0) }
            .navigationDestination(for: ComputerPlace.self) { ComputerPlaceView(place: $0) }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Look Again", systemImage: "arrow.clockwise") { app.checkHome() }
                        .disabled(!app.ready || !app.config.watchesRouters)
                }
            }
        }
        .polling {
            await app.computers.refresh()
            openForTest()
        }
        // A computer says who it is only when it is asked.
        .task(id: app.computers.list?.map(\.id)) {
            for c in app.computers.list ?? [] where c.system == nil && !Task.isCancelled { _ = try? await app.helper.remote(c.id)?.status() }
        }
        .sheet(item: $sheet) { DeviceSheetView(sheet: $0) }
        .endsDevice($ending)
    }

    private func row(_ card: DeviceCard) -> some View {
        NavigationLink(value: card.id) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: card.name)
                    Text(verbatim: card.line(app.status, app.config)).font(.caption).foregroundStyle(.secondary)
                    if let labels = card.labels { Text(verbatim: labels).font(.caption).foregroundStyle(.secondary) }
                }
            } icon: {
                Image(systemName: card.isHere(app.status) ? card.symbol + ".fill" : card.symbol)
            }
        }
        .swipeActions {
            // Not .destructive: the row stays until the question is answered.
            if let end = card.ends.last { Button(end.short) { ending = end }.tint(.red) }
            if let edit = card.edits.first { Button("Edit") { sheet = edit } }
        }
        .contextMenu {
            ForEach(card.edits) { e in Button(e.title, systemImage: "pencil") { sheet = e } }
            ForEach(card.ends) { e in Button(e.action, systemImage: "trash", role: .destructive) { ending = e } }
        }
    }

    /// This network while no saved router is on it, or how to look for one.
    @ViewBuilder private var network: some View {
        if app.ready, !app.config.watchesRouters {
            if ExitsNote.shows(app) {
                // Without exits, looking for a router would change where the
                // policies go at home.
                Section { ExitsNote(host: app) }
            } else {
                Section {
                    Button("Look for a Router") {
                        var c = app.config
                        c.mode = Mode.connected
                        app.apply(c, what: tr("Looking for a router"), onSaved: { [app] in app.checkHome() })
                    }
                } footer: {
                    Text("On the network of a router with Snake, save it here. Policies can then go through it, also from elsewhere.")
                }
            }
        } else if app.ready, let home = app.status?.home {
            if !app.routing {
                Section {
                    Label("Snake is off. Switch it on to look for the router on this network.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
            // It has its card once it is saved.
            if home.state != HomeStatus.home, home.state != HomeStatus.off {
                RouterHome(home: home)
                RouterOffers(home: home)
            }
        }
    }

    /// SNAKE_OPEN=computers-… or router opens a page or sheet (for pictures).
    private func openForTest() {
        guard !shownForTest, let first = app.computers.list?.first else { return }
        shownForTest = true
        switch ProcessInfo.processInfo.environment["SNAKE_OPEN"] {
        case "computers-computer": path.append(DeviceCard.id(computer: first.id))
        case "computers-card":
            // The saved routers are read apart from the computers.
            guard let router = app.cards.first(where: { $0.router != nil }) else { shownForTest = false; return }
            path.append(router.id)
        case "computers-server", "computers-pair", "computers-client": path.append(ComputerPlace.server(first))
        case "computers-policies": path.append(ComputerPlace.page(first, .policies))
        case "computers-tunnels": path.append(ComputerPlace.page(first, .tunnels))
        case "computers-activity": path.append(ComputerPlace.page(first, .activity))
        case "computers-routers": path.append(ComputerPlace.page(first, .routers))
        case "computers-add": sheet = .add
        default: break
        }
    }
}

/// A sheet about a device.
private enum DeviceSheet: Identifiable {
    case add, router(RouterLink), computer(Computer), follow(RouterLink)

    var id: String {
        switch self {
        case .add: "add"
        case .router(let r): "router-\(r.key)"
        case .computer(let c): "computer-\(c.id)"
        case .follow(let r): "follow-\(r.key)"
        }
    }

    /// The menu's text, for the ones that edit.
    var title: String {
        if case .router = self { tr("Name, Group and Tunnel…") } else { tr("Name and Address…") }
    }
}

private struct DeviceSheetView: View {
    @Environment(AppModel.self) private var app
    let sheet: DeviceSheet

    var body: some View {
        switch sheet {
        case .add: SnakeyPairSheet(toManage: true)
        case .router(let r): NavigationStack { RouterDetail(key: r.key) }.holdsNotices()
        case .computer(let c): ComputerSheet(computer: c)
        case .follow(let r): FollowSheet(host: app, router: r).holdsNotices()
        }
    }
}

/// An end to a part of what a device is to this one.
private enum DeviceEnd: Identifiable {
    case router(RouterLink), computer(Computer)

    var id: String {
        switch self {
        case .router(let r): "router-\(r.key)"
        case .computer(let c): "computer-\(c.id)"
        }
    }

    var action: String {
        if case .router = self { tr("Forget This Router…") } else { tr("Stop Managing It…") }
    }

    var short: String {
        if case .router = self { tr("Forget") } else { tr("Remove") }
    }
}

private extension DeviceCard {
    var edits: [DeviceSheet] { [router.map { .router($0) }, computer.map { .computer($0) }].compactMap { $0 } }
    var ends: [DeviceEnd] { [router.map { .router($0) }, computer.map { .computer($0) }].compactMap { $0 } }
}

private extension View {
    /// Asks before a router is forgotten or a computer no longer managed.
    func endsDevice(_ end: Binding<DeviceEnd?>) -> some View { modifier(EndsDevice(end: end)) }
}

private struct EndsDevice: ViewModifier {
    @Environment(AppModel.self) private var app
    @Binding var end: DeviceEnd?

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: Binding(get: { end != nil }, set: { if !$0 { end = nil } }), titleVisibility: .visible, presenting: end) { e in
            switch e {
            case .router(let r):
                Button("Forget", role: .destructive) {
                    var c = app.config
                    c.moveOldRouter()
                    c.forgetRouter(key: r.key)
                    app.apply(c)
                }
            case .computer(let c):
                Button("Stop Managing", role: .destructive) { app.computers.remove(c) }
            }
        } message: { e in
            switch e {
            case .router(let r): Text(app.config.whatForgettingDoes(r))
            case .computer: Text("This \(deviceName) can no longer manage it, until you pair again. It also stays on that computer’s list of devices: remove it there too.")
            }
        }
    }

    private var title: String {
        switch end {
        case .router(let r)?: tr("Forget the router “\(r.title)”?")
        case .computer(let c)?: tr("Stop managing “\(c.name)”?")
        case nil: ""
        }
    }
}

/// A button's title with a note below it.
private struct TwoLines: View {
    let title: Text, note: Text

    init(_ title: Text, _ note: Text) { (self.title, self.note) = (title, note) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            title
            // Color: plain .secondary is a pale tint inside a button.
            note.font(.caption).foregroundStyle(Color.secondary)
        }
        .multilineTextAlignment(.leading)
    }
}

/// One router or computer: what it does for this device, and its own pages
/// when this device manages it.
private struct DeviceView: View {
    @Environment(AppModel.self) private var app
    let id: String
    @State private var sheet: DeviceSheet?
    @State private var ending: DeviceEnd?
    /// What it was found by the last time: a part of it can go.
    @State private var ids: [String] = []

    var body: some View {
        let found = app.cards.card([id] + ids)
        // Not a Group, which hands the polling to what it shows now.
        ZStack {
            if let card = found {
                let there = card.computer.flatMap { app.computers.model(of: $0) }
                List {
                    use(card, there)
                    if let there { ComputerSections().environment(there) }
                    if card.isHere(app.status), let home = app.status?.home {
                        RouterHome(home: home)
                        RouterOffers(home: home)
                    }
                    Section {
                        ForEach(card.ends) { end in Button(end.action, role: .destructive) { ending = end } }
                    }
                }
                .navigationTitle(card.name)
                .toolbar {
                    if let there { ToolbarItem(placement: .primaryAction) { ComputerPause().environment(there) } }
                    ToolbarItem(placement: .primaryAction) {
                        Menu("Edit", systemImage: "pencil") { ForEach(card.edits) { e in Button(e.title) { sheet = e } } }
                    }
                }
            } else if app.computers.list == nil {
                if let why = app.computers.problem { ServerWarning(text: why.sentence).padding() } else { ProgressView() }
            } else {
                ContentUnavailableView("Not on the List Any More", systemImage: "questionmark.circle")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: found?.ids, initial: true) { if let new = found?.ids { ids = new } }
        .polling {
            if let c = app.cards.card([id] + ids)?.computer { await app.computers.model(of: c)?.refresh() }
        }
        .sheet(item: $sheet) { DeviceSheetView(sheet: $0) }
        .endsDevice($ending)
    }

    /// What it does for this device: each use is there or can be added.
    @ViewBuilder private func use(_ card: DeviceCard, _ there: ComputerModel?) -> some View {
        Section {
            LabeledContent("Kind", value: card.kind)
            if let c = card.computer { LabeledContent("Address", value: c.addr) }
            if let r = card.router, !card.isHere(app.status), let fingerprint = RouterLink.fingerprint(of: r.key) {
                LabeledContent("Key Fingerprint") { Text(fingerprint).monospaced() }
            }
        }
        Section {
            if let r = card.router {
                let exits = app.config.exits.filter { $0.router == r.key }
                ForEach(exits) { ExitRow($0, host: app) }
                if exits.isEmpty { Text("No exit goes through it yet. Choose this router in a policy, or add an exit for it.").foregroundStyle(.secondary) }
                follow(r)
            } else if card.isRouter, let c = card.computer, let key = c.routerKey, app.config.savedRouter(key: key) == nil {
                if ExitsNote.shows(app) { ExitsNote(host: app) } else { Button { useInExits(c, key) } label: {
                    TwoLines(Text("Use It in Exits"), Text("Policies can then go through its tunnels"))
                } }
            }
            ForEach(card.tunnels) { t in
                LabeledContent(t.label, value: app.status?.tunnels.first { $0.id == t.id }?.shortState ?? tr("Off"))
            }
            // An older Snake does not say which tunnel ends at it.
            if card.tunnels.isEmpty, let c = card.computer, c.system != nil, let there, !card.isRouter, there.pages.fullAccess, there.status != nil {
                if app.computers.joining.contains(c.id) { ProgressView() } else {
                    Button { app.useAsTunnel(c, there) } label: {
                        TwoLines(Text("Use It as a Tunnel"), Text("Connections go out from there, through its Snake Server"))
                    }
                }
            }
            // Exits away from its network use only the tunnel chosen for it.
            if let r = card.router, !app.config.tunnels.contains(where: { $0.id == r.tunnel }) {
                Button { sheet = .router(r) } label: {
                    TwoLines(Text("Choose a Tunnel…"), Text("Without one, exits go through it only on its own network"))
                }
            }
            if card.computer == nil {
                Button { sheet = .add } label: {
                    TwoLines(Text("Pair to Manage…"), Text("Its policies and state are then here too"))
                }
            }
        } header: {
            Text("For This \(deviceName)")
        } footer: {
            if card.computer == nil, card.isRouter {
                Text("To manage a router, first turn on the experiment “Manage the router from the Snake Apps” on its Snake page.")
            }
        }
    }

    private func follow(_ r: RouterLink) -> some View {
        let f = app.status?.following(r.key), knows = app.status?.knows("follow_router") ?? true
        return LabeledContent {
            Button(f == nil ? tr("Follow…") : tr("Show…")) { sheet = .follow(r) }.disabled(!knows)
        } label: {
            Text("Follow Its Policies")
            Text(!knows ? tr("The Snake that runs the policies is older and cannot follow a router. Update it first.")
                : f?.text ?? tr("They become a profile here and change when they change there"))
        }
    }

    /// Its key came from the router itself, which was paired by icons: there
    /// is no fingerprint to compare.
    private func useInExits(_ c: Computer, _ key: String) {
        var new = app.config
        new.moveOldRouter()
        new.use(router: key, of: c)
        app.apply(new, what: tr("Saving the router"), onSaved: { [app] in app.checkHome() })
    }
}

extension AppModel {
    /// The routers and computers this device uses, each once.
    var cards: [DeviceCard] {
        var c = config
        c.moveOldRouter()
        return DeviceCard.all(c, computers.list ?? [])
    }

    /// Makes a tunnel to the Snake Server of a computer this device manages:
    /// it was paired once, so nothing is paired again.
    func useAsTunnel(_ c: Computer, _ there: ComputerModel) {
        guard computers.joining.insert(c.id).inserted else { return }
        // It is saved there and here: iOS may not stop it in between.
        let time = BackgroundTime(for: "Make a tunnel to another computer")
        Task {
            if let why = await makeTunnel(c, there) { say("Snake", tr("There is no tunnel to “\(c.name)” yet. \(why.sentence)")) }
            computers.joining.remove(c.id)
            time.end()
        }
    }

    /// Returns why not.
    private func makeTunnel(_ c: Computer, _ there: ComputerModel) async -> String? {
        await there.refreshServer()
        guard let server = there.server else { return ServerView.sentence(there.serverProblem ?? tr("its Snake Server did not answer")) }
        guard let invite = server.status.invite, !invite.isEmpty else {
            return tr("Its Snake Server is off, or has no address for devices. Set that up on its Snake Server page first.")
        }
        do {
            let made = try await helper.importSnakey(invite: invite, deviceName: UIDevice.current.name)
            let device = there.serverConfig.newDevice(UIDevice.current.name, made)
            if let why = await there.saveServer(tr("Adding “\(device.name)”"), shown: SheetShown(), {
                // It may be made again on a list that has it (ServerEdits).
                if !$0.devices.contains(where: { $0.pin == device.pin }) { $0.devices.append(device) }
            }) {
                // Its answer may be what got lost.
                await there.refreshServer()
                guard there.serverProblem == nil, there.serverConfig.devices.contains(where: { $0.pin == device.pin }) else { return why }
            }
            var new = config
            let tunnel = new.addSnakey(name: c.name, made: made)
            if let why = await save(new) {
                await refresh()
                guard !config.tunnels.contains(where: { $0.id == tunnel.id }) else { return nil }
                there.removeServerDevice(device)
                return why
            }
            return nil
        } catch {
            return ServerView.sentence(error.localizedDescription)
        }
    }
}
