import SnakeKit
import SwiftUI

/// Every other device in one list: the routers and computers this Mac uses,
/// each once with all that it is to this Mac, and the devices that come to
/// this Mac.
struct DevicesPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.seenWindow) private var seen
    @State private var sheet: DeviceSheet?
    /// The sheet to open once the one on screen is gone ("Other Ways…").
    @State private var next: DeviceSheet?
    @State private var removing: Removing?
    @State private var search = ""
    @State private var shownForTest = false

    private enum Removing {
        case device(DeviceEnd), server(ServerDevice), client(VPNClient), controller(ControlView.Controller)

        var name: String {
            switch self {
            case .device(let end): end.name
            case .server(let d): d.name
            case .client(let c): c.name
            case .controller(let c): c.name
            }
        }
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.computerPath) {
            // Not a Group: the sheets stay when what it shows changes.
            ZStack {
                if model.status == nil {
                    HelperMissing()
                } else {
                    Form {
                        others
                        thisMac
                        visitors
                    }
                    .formStyle(.grouped)
                }
            }
            .navigationTitle("Devices")
            .searchable(text: $search, prompt: "Name, Group or Tag")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Look Again", systemImage: "arrow.clockwise") { model.checkHome() }
                        .help("Look for a Router on This Network")
                        .disabled(model.status == nil || !model.config.watchesRouters)
                }
            }
            .navigationDestination(for: ComputerPlace.self) { place in
                switch place {
                case .card(let id): DevicePage(id: id).id(place)
                case .here: ServerPage().id(place)
                case .syncHome: SyncHomePage().id(place)
                case .page(let id, let page): remote(id, page).id(place)
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await model.refreshComputers()
                // Its own page reads it too.
                if model.computerPath.last != .here(.server) { await model.refreshServer() }
                openForTest()
                await seen.pause(.seconds(2))
            }
        }
        // A computer says who it is only when it is asked: once while the page is open.
        .task(id: model.computers?.map(\.id)) {
            for c in model.computers ?? [] where c.system == nil && !Task.isCancelled { _ = try? await model.helper.remote(c.id)?.status() }
        }
        .sheet(item: $sheet, onDismiss: {
            sheet = next
            next = nil
        }) { DeviceSheetView(sheet: $0) { next = .invite } }
        .endsDevice(Binding(get: { if case .device(let end)? = removing { end } else { nil } }, set: { if $0 == nil { removing = nil } }))
        .confirmationDialog(
            "Remove “\(removing?.name ?? "")”?",
            isPresented: Binding(get: { if case .device? = removing { false } else { removing != nil } }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { r in
            Button("Remove", role: .destructive) {
                switch r {
                case .server(let d): model.removeServerDevice(d)
                case .client(let c): model.removeVPNClient(c)
                case .controller(let c): model.remove(c)
                case .device: break
                }
            }
        } message: { r in
            switch r {
            case .server: Text("It is disconnected and can no longer connect to \(model.here), until you pair it again.")
            case .client: Text("Its profile stops working for good. To let it in again, add it again and give it the new profile.")
            default: Text("It can no longer manage this Mac, until you pair it again.")
            }
        }
        .onChange(of: model.reopen, initial: true) {
            // "Edit Again" after a refused save.
            if case .router(let r)? = model.reopen?.draft {
                sheet = .router(r)
                model.reopen = nil
            }
        }
    }

    /// A page of another computer: the ones of this Mac, with its model.
    @ViewBuilder private func remote(_ id: String, _ page: Page) -> some View {
        if let there = model.model(of: id) {
            Group {
                switch page {
                case _ where page != .server && !there.configRead: ComputerMissing()
                case .policies: PoliciesPage(of: id)
                case .lists: RuleListsPage()
                case .diagnostics: DiagnosticsPage()
                case .profiles: ProfilesPage()
                case .allApps: AllAppsPage()
                case .tunnels: TunnelsPage()
                case .router: RouterPage()
                case .activity: ActivityPage()
                default: ServerPage()
                }
            }
            .environment(there)
            .keepsReading(there)
        }
    }

    /// SNAKE_TEST_EDIT=computers-… opens a page or sheet (for pictures).
    private func openForTest() {
        guard !shownForTest, model.computers != nil else { return }
        shownForTest = true
        switch ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] {
        case "computers-computer": model.computerPath = [.card(DeviceCard.id(computer: "studio"))]
        case "computers-card": model.computerPath = [.card(DeviceCard.id(router: model.config.routers.first?.key ?? ""))]
        case "computers-server": model.show(.server, of: "studio")
        case "computers-policies": model.show(.policies, of: "studio")
        case "computers-tunnels": model.show(.tunnels, of: "studio")
        case "computers-activity": model.show(.activity, of: "studio")
        case "computers-allApps": model.show(.allApps, of: "studio")
        case "computers-router": model.show(.router, of: "studio")
        case "computers-add": sheet = .add
        case "computers-pair": sheet = .manageThisMac
        case "computers-sync", "computers-sync-pair": model.computerPath = [.syncHome]
        // Opens the first saved router's sheet.
        case "router": sheet = model.config.routers.first.map { .router($0) }
        default: break
        }
    }

    // MARK: Routers and computers

    @ViewBuilder private var others: some View {
        let cards = model.cards, shown = cards.filter { $0.matches(search) }
        if !model.config.watchesRouters, ExitsNote.shows(model) {
            // Without exits, looking for a router would change where the
            // policies go at home.
            Section { ExitsNote(host: model) }
        }
        Section {
            if cards.isEmpty {
                if model.computers != nil {
                    Text("No router or computer yet.").foregroundStyle(.secondary)
                } else if model.computersProblem == nil {
                    ProgressView().controlSize(.small)
                }
            } else if shown.isEmpty {
                Text("Nothing matches “\(search)”.").foregroundStyle(.secondary)
            }
            ForEach(shown) { card in
                NavigationLink(value: ComputerPlace.card(card.id)) {
                    Label(card.name, systemImage: card.isHere(model.status) ? card.symbol + ".fill" : card.symbol)
                    Text(verbatim: card.line(model.status, model.config))
                    if let labels = card.labels { Text(verbatim: labels) }
                }
                .contextMenu {
                    ForEach(card.edits) { edit in Button(edit.title) { sheet = edit } }
                    ForEach(card.ends) { end in Button(end.action, role: .destructive) { removing = .device(end) } }
                }
            }
            if let why = model.computersProblem { ServerWarning(text: ServerView.sentence(why)) }
            HStack {
                Button("Pair a Device…") { sheet = .add }
                if !model.config.watchesRouters, !ExitsNote.shows(model) {
                    Button("Look for a Router") {
                        var c = model.config
                        c.mode = Mode.connected
                        model.apply(c, what: tr("Looking for a router"), onSaved: { [model] in model.checkHome() })
                    }
                }
            }
        } header: {
            Text("Routers and Computers")
        } footer: {
            Text("Each device is here once. Open it to choose what it does for this Mac: exits through it, a tunnel to it, managing it.")
        }
        // The router of this network has its card once it is saved.
        if model.config.watchesRouters, let home = model.status?.home, home.state != HomeStatus.home, home.state != HomeStatus.off {
            RouterHome(home: home) { sheet = .router($0) }
        }
    }

    // MARK: This Mac

    @ViewBuilder private var thisMac: some View {
        Section {
            NavigationLink(value: ComputerPlace.here(.server)) {
                LabeledContent {
                    Text(serverState)
                } label: {
                    Label("Snake Server", systemImage: Page.server.symbol)
                    Text("Other devices connect here, and go through this Mac’s policies")
                }
            }
            if model.showsSyncHome {
                NavigationLink(value: ComputerPlace.syncHome) {
                    Label("Sync for Windows and Android", systemImage: "arrow.triangle.2.circlepath")
                    Text("Your Windows and Android devices can keep their policies the same through this Mac")
                }
            }
            if model.status?.stopped == true {
                LabeledContent("Snake is off, so no device can manage this Mac.") {
                    Button("Turn On") { model.turnOn() }
                }
            } else if let v = model.control {
                if let damaged = v.fileError {
                    ServerWarning(text: tr("The list of devices cannot be read, so nothing can be changed here: \(said(damaged))"))
                }
                Toggle(isOn: Binding(get: { model.control?.on ?? false }, set: { model.setControl($0) })) {
                    Label("Let Other Devices Manage This Mac", systemImage: "slider.horizontal.3")
                    Text("Only devices you pair here, and only on the same network")
                }
                .disabled(v.fileError != nil)
                if v.on, v.status.on, let error = v.status.error, !error.isEmpty {
                    ServerWarning(text: ServerView.sentence(error))
                }
            } else if let why = model.controlProblem {
                ServerWarning(text: ServerView.sentence(why))
            } else {
                ProgressView().controlSize(.small)
            }
        } header: {
            Text("This Mac")
        } footer: {
            Text("A device that manages this Mac can do almost everything you can do here: see your activity and your tunnels’ keys, and change every setting. It cannot stop the helper or choose who manages this Mac.")
        }
    }

    private var serverState: String {
        guard let v = model.server else { return "" }
        return v.config?.servesAny == true ? tr("On") : tr("Off")
    }

    /// The devices that come to this Mac, each once.
    @ViewBuilder private var visitors: some View {
        let all = DeviceVisitor.all(model.server?.config, model.control)
        let connects = model.server?.config?.on == true && model.server?.status.on == true
        let manages = model.control?.on == true && model.control?.status.running == true
        if connects || manages || !all.isEmpty {
            Section {
                if all.isEmpty { Text("No device yet.").foregroundStyle(.secondary) }
                ForEach(all) { d in
                    LabeledContent {
                        Menu("Change What It May Do", systemImage: "ellipsis.circle") { takingBack(d) }
                            .labelStyle(.iconOnly)
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                    } label: {
                        Label(d.name, systemImage: "laptopcomputer.and.iphone")
                        Text(verbatim: d.line(model.server))
                    }
                    .contextMenu { takingBack(d) }
                }
                Menu("Pair a Device") {
                    Button("To Connect Here…") { sheet = .connectHere }.disabled(!connects)
                    Button("To Manage This Mac…") { sheet = .manageThisMac }.disabled(!manages)
                }
                .fixedSize()
                .disabled(!connects && !manages)
            } header: {
                Text("Devices That Come to This Mac")
            }
        }
    }

    @ViewBuilder private func takingBack(_ d: DeviceVisitor) -> some View {
        if let s = d.server { Button("No Longer Let It Connect…", role: .destructive) { removing = .server(s) } }
        ForEach(d.client) { c in Button("Remove Its \(c.vpn.name) Profile…", role: .destructive) { removing = .client(c) } }
        if let c = d.controller { Button("No Longer Let It Manage This Mac…", role: .destructive) { removing = .controller(c) } }
    }
}

/// A sheet about a device, on the list and on the device's page.
enum DeviceSheet: Identifiable {
    case add, manageThisMac, connectHere, invite
    case router(RouterLink), computer(Computer), follow(RouterLink)

    var id: String {
        switch self {
        case .add: "add"
        case .manageThisMac: "manage"
        case .connectHere: "connect"
        case .invite: "invite"
        case .router(let r): "router-\(r.key)"
        case .computer(let c): "computer-\(c.id)"
        case .follow(let r): "follow-\(r.key)"
        }
    }

    /// The menu's text, for the ones that edit.
    var title: String {
        switch self {
        case .router: tr("Name, Group and Tunnel…")
        default: tr("Name and Address…")
        }
    }

}

private struct DeviceSheetView: View {
    @Environment(AppModel.self) private var model
    let sheet: DeviceSheet
    /// "Other Ways…" to let a device connect here.
    var otherWay: () -> Void = {}

    var body: some View {
        switch sheet {
        case .add: SnakeyPairSheet(toManage: true)
        case .manageThisMac: ServerPairSheet(to: .manage)
        case .connectHere: ServerPairSheet(otherWay: otherWay)
        case .invite: ServerInviteSheet()
        case .router(let r): RouterEditor(router: r)
        case .computer(let c): ComputerSheet(computer: c)
        case .follow(let r): FollowSheet(host: model, router: r)
        }
    }
}

/// An end to a part of what a device is to this Mac.
enum DeviceEnd: Identifiable {
    case router(RouterLink), computer(Computer)

    var id: String {
        switch self {
        case .router(let r): "router-\(r.key)"
        case .computer(let c): "computer-\(c.id)"
        }
    }

    var name: String {
        switch self {
        case .router(let r): r.title
        case .computer(let c): c.name
        }
    }

    var action: String {
        switch self {
        case .router: tr("Forget This Router…")
        case .computer: tr("Stop Managing It…")
        }
    }
}

extension DeviceCard {
    var edits: [DeviceSheet] { [router.map { .router($0) }, computer.map { .computer($0) }].compactMap { $0 } }
    var ends: [DeviceEnd] { [router.map { .router($0) }, computer.map { .computer($0) }].compactMap { $0 } }
}

extension View {
    /// Asks before a router is forgotten or a computer no longer managed.
    func endsDevice(_ end: Binding<DeviceEnd?>, done: @escaping () -> Void = {}) -> some View { modifier(EndsDevice(end: end, done: done)) }

    /// Reads a computer's state while one of its pages is open.
    func keepsReading(_ there: AppModel) -> some View { modifier(KeepsReading(there: there)) }
}

private struct KeepsReading: ViewModifier {
    @Environment(\.seenWindow) private var seen
    let there: AppModel

    func body(content: Content) -> some View {
        content.task {
            while !Task.isCancelled {
                await there.refresh()
                await seen.pause(.seconds(2))
            }
            there.forgetRecords()
        }
    }
}

private struct EndsDevice: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var end: DeviceEnd?
    let done: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: Binding(get: { end != nil }, set: { if !$0 { end = nil } }), presenting: end) { e in
            switch e {
            case .router(let r):
                Button("Forget", role: .destructive) {
                    var c = model.config
                    c.forgetRouter(key: r.key)
                    model.apply(c)
                    done()
                }
            case .computer(let c):
                Button("Stop Managing", role: .destructive) {
                    model.remove(c)
                    done()
                }
            }
        } message: { e in
            switch e {
            case .router(let r): Text(model.config.whatForgettingDoes(r))
            case .computer: Text("This Mac can no longer manage it, until you pair again. This Mac also stays on its list of devices: remove it there too.")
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

/// One router or computer: what it does for this Mac, and its own pages when
/// this Mac manages it.
struct DevicePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.seenWindow) private var seen
    let id: String
    @State private var sheet: DeviceSheet?
    @State private var ending: DeviceEnd?
    /// What it was found by the last time: a part of it can go.
    @State private var ids: [String] = []

    var body: some View {
        let found = model.cards.card([id] + ids)
        // ZStack: see DevicesPage.
        ZStack {
            if let card = found {
                let there = card.computer.flatMap { model.model(of: $0.id) }
                Form {
                    use(card, there)
                    if let there { ComputerSections().environment(there) }
                    if card.isHere(model.status), let home = model.status?.home { RouterHome(home: home) }
                    Section {
                        ForEach(card.ends) { end in Button(end.action, role: .destructive) { ending = end } }
                    }
                }
                .formStyle(.grouped)
                .navigationTitle(card.name)
                .toolbar {
                    if card.edits.count == 1 {
                        ToolbarItem { Button("Edit", systemImage: "pencil") { sheet = card.edits[0] } }
                    } else {
                        ToolbarItem { Menu("Edit", systemImage: "pencil") { ForEach(card.edits) { e in Button(e.title) { sheet = e } } } }
                    }
                    if let there { ToolbarItem { ComputerPause().environment(there) } }
                }
                .task(id: card.computer?.id) {
                    guard let there else { return }
                    while !Task.isCancelled {
                        await there.refresh()
                        await seen.pause(.seconds(2))
                    }
                }
            } else if model.computers == nil {
                if let why = model.computersProblem { ServerWarning(text: ServerView.sentence(why)).padding() } else { ProgressView() }
            } else {
                ContentUnavailableView("No Longer on the List", systemImage: "questionmark.circle", description: Text("This device was removed."))
            }
        }
        .onChange(of: found?.ids, initial: true) { if let new = found?.ids { ids = new } }
        .sheet(item: $sheet) { DeviceSheetView(sheet: $0) }
        .endsDevice($ending)
    }

    /// What it does for this Mac: each use is there or can be added.
    @ViewBuilder private func use(_ card: DeviceCard, _ there: AppModel?) -> some View {
        Section {
            LabeledContent("Kind", value: card.kind)
            if let c = card.computer { LabeledContent("Address") { Text(verbatim: c.addr).textSelection(.enabled) } }
            if let r = card.router, let fingerprint = RouterLink.fingerprint(of: r.key), !card.isHere(model.status) {
                LabeledContent("Key Fingerprint") { Text(fingerprint).monospaced() }
            }
        }
        Section {
            if let r = card.router {
                let exits = model.config.exits.filter { $0.router == r.key }
                ForEach(exits) { ExitRow($0, host: model) }
                if exits.isEmpty { Text("No exit goes through it yet. Choose this router in a policy, or add an exit for it.").foregroundStyle(.secondary) }
                follow(r)
            } else if card.isRouter, let c = card.computer, let key = c.routerKey, model.config.savedRouter(key: key) == nil {
                if ExitsNote.shows(model) { ExitsNote(host: model) } else { LabeledContent {
                    Button("Use It in Exits") { useInExits(c, key) }
                } label: {
                    Text("Exits Through It")
                    Text("Policies can then go through its tunnels")
                } }
            }
            ForEach(card.tunnels) { t in
                if let s = model.status?.tunnels.first(where: { $0.id == t.id }) { TunnelStatusRow(status: s) } else { LabeledContent(t.label, value: tr("Off")) }
            }
            // An older Snake does not say which tunnel ends at it.
            if card.tunnels.isEmpty, let c = card.computer, c.system != nil, let there, !card.isRouter, there.fullAccess, there.status != nil {
                LabeledContent {
                    if model.joining.contains(c.id) { ProgressView().controlSize(.small) } else { Button("Use It as a Tunnel") { model.useAsTunnel(c) } }
                } label: {
                    Text("Tunnel to It")
                    Text("Connections go out from there, through its Snake Server")
                }
            }
            // Exits away from its network use only the tunnel chosen for it.
            if let r = card.router, !model.config.tunnels.contains(where: { $0.id == r.tunnel }) {
                LabeledContent {
                    Button("Choose a Tunnel…") { sheet = .router(r) }
                } label: {
                    Text("Tunnel to It")
                    Text("Without one, exits go through it only on its own network")
                }
            }
            if card.computer == nil {
                LabeledContent {
                    Button("Pair to Manage…") { sheet = .add }
                } label: {
                    Text("Managed from This Mac")
                    Text("Its policies and state are then here too")
                }
            }
        } header: {
            Text("For This Mac")
        } footer: {
            if card.computer == nil, card.isRouter {
                Text("To manage a router, first turn on the experiment “Manage the router from the Snake Apps” on its Snake page.")
            }
        }
    }

    private func follow(_ r: RouterLink) -> some View {
        let f = model.status?.following(r.key), knows = model.status?.knows("follow_router") ?? true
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
        var new = model.config
        new.use(router: key, of: c)
        model.apply(new, what: tr("Saving the router"), onSaved: { [model] in model.checkHome() })
    }
}
