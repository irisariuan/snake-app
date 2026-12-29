import SnakeMobile
import SwiftUI
import UIKit

/// The computers this device manages (the Devices tab). The core
/// keeps the keys and makes the calls; each computer has a model of its
/// own on them.
@MainActor
@Observable
final class ComputersModel {
    private(set) var list: [Computer]?
    private(set) var problem: String?
    /// The ones a tunnel is being made to.
    var joining: Set<String> = []

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private let helper: any HelperAPI
    @ObservationIgnored private var remotes: [String: ComputerModel] = [:]
    @ObservationIgnored private lazy var line = EditLine<[Computer]>(
        show: { [weak self] in self?.show($0) }, read: { [helper] in try await helper.computers() })

    init(app: AppModel) {
        self.app = app
        helper = app.helper
    }

    func refresh() async {
        do {
            try await line.refresh()
            if problem != nil { problem = nil }
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Their models follow the list.
    private func show(_ new: [Computer]?) {
        if list != new { list = new }
        guard let new else { return }
        for c in new where remotes[c.id]?.computer != c { remotes[c.id]?.computer = c }
        // A removed computer's keys and activity are not kept.
        for (id, m) in remotes where !new.contains(where: { $0.id == id }) && !m.waiting && m.newClient == nil {
            remotes[id] = nil
        }
    }

    func model(of c: Computer) -> ComputerModel? {
        // A list that could not be read says nothing about it.
        if let list, !list.contains(where: { $0.id == c.id }) { return nil }
        if let m = remotes[c.id] { return m }
        guard let app, let there = helper.remote(c.id) else { return nil }
        let m = ComputerModel(c, helper: there, app: app)
        remotes[c.id] = m
        return m
    }

    /// Just paired: on the list at once.
    func added(_ c: Computer) {
        line.took((list ?? []).filter { $0.id != c.id } + [c])
    }

    func change(_ c: Computer) {
        line.add({ list in
            if let i = list.firstIndex(where: { $0.id == c.id }) { list[i] = c }
        }, send: { [helper] in try await helper.changeComputer(c.id, name: c.name, addr: c.addr) },
        refused: { [weak app] in app?.undone(tr("Changing “\(c.name)”"), $0, $1) })
        finishInBackground(line.last)
    }

    func remove(_ c: Computer) {
        line.add({ $0.removeAll { $0.id == c.id } },
                 send: { [helper] in try await helper.removeComputer(c.id) },
                 refused: { [weak app] in app?.undone(tr("Removing “\(c.name)”"), $0, $1) })
        finishInBackground(line.last)
    }
}

/// One of them: its server, and an older Snake's policies.
@MainActor
@Observable
final class ComputerModel {
    var computer: Computer {
        get { pages.computer! }
        set { pages.computer = newValue }
    }
    var status: HelperStatus? { pages.status }
    var problem: String? { pages.problem }
    private(set) var policies: [PolicySwitch]?
    private(set) var server: ServerView?
    private(set) var serverProblem: String?
    /// A client just added, whose profile exists nowhere else.
    var newClient: NewClient?

    /// Its state, settings and activity: the model behind the pages that
    /// this device has for itself too.
    let pages: AppModel
    @ObservationIgnored let helper: any HelperAPI
    @ObservationIgnored private weak var app: AppModel?
    /// Readings in a row that may fail before what is known goes off the
    /// screen.
    static let patience = 2

    @ObservationIgnored private lazy var policyLine = EditLine<[PolicySwitch]>(
        show: { [weak self] in if self?.policies != $0 { self?.policies = $0 } },
        read: { [helper] in try await helper.policies() }, patience: ComputerModel.patience)
    @ObservationIgnored private lazy var serverEdits = ServerEdits(
        show: { [weak self] in if self?.server != $0 { self?.server = $0 } },
        read: { [helper] in try await helper.server() },
        write: { [helper] in try await helper.setServer($0, revision: $1) },
        remove: { [helper] in try await helper.removeVPNClient($0, name: $1) },
        explain: { ComputerModel.reason($0) }, patience: ComputerModel.patience)

    init(_ computer: Computer, helper: any HelperAPI, app: AppModel) {
        self.helper = helper
        self.app = app
        pages = AppModel(helper: helper, vpn: app.vpn, demo: app.demo)
        pages.computer = computer
        pages.parent = app
    }

    /// The computer inside a sentence.
    var here: String { "“\(computer.name)”" }

    /// The words for a failure. The core's own "not running" would be read
    /// as the other computer's.
    static func reason(_ error: Error) -> String {
        if case HelperError.notRunning = error { return tr("Snake on this \(deviceName) did not answer.") }
        return error.localizedDescription
    }

    private func say(_ text: String, draft: EditDraft? = nil) {
        app?.say(tr("On \(here)"), text, draft: draft)
    }

    /// Reads its state, and for an older Snake there its policies' switches.
    func refresh() async {
        await pages.refresh(there: .state)
        if status == nil {
            policies = nil
        } else if !pages.fullAccess, problem == nil, !Task.isCancelled {
            try? await policyLine.refresh()
        }
    }

    func setPolicy(_ p: PolicySwitch, on: Bool) {
        policyLine.add({ list in
            if let i = list.firstIndex(where: { $0.id == p.id }) { list[i].on = on }
        }, send: { [helper] in try await helper.setPolicy(p.id, on: on) },
        refused: { [weak self] why, known in
            self?.say(AppModel.undoneText(tr("Turning “\(p.name)” \(on ? tr("on") : tr("off"))"), why, known))
        })
        finishInBackground(policyLine.last)
    }

    /// Changes it has not answered yet.
    var waiting: Bool { pages.waiting || policyLine.waiting > 0 || serverEdits.waiting > 0 }

    // MARK: Its server

    var serverConfig: ServerConfig { server?.config ?? ServerConfig() }

    func refreshServer() async {
        do {
            try await serverEdits.refresh()
            if serverProblem != nil { serverProblem = nil }
        } catch {
            // The status says so in a moment.
            serverProblem = HelperError.notRouting(error) ? nil : Self.reason(error)
        }
    }

    /// Shows a change of the server at once and saves it behind the
    /// scenes. Saved without starting gives no alert: the part that has
    /// the trouble says so on the page for as long as it lasts.
    func changeServer(_ what: String, draft: ServerSettings? = nil, _ edit: @escaping ServerEdits.Edit) {
        serverEdits.add(edit, done: { [weak self] in
            guard let self, let why = Self.complaint(what, $0) else { return }
            say(why, draft: draft.map { .server(self, $0) })
        })
        finishInBackground(serverEdits.last)
    }

    private static func complaint(_ what: String, _ outcome: ServerEdits.Outcome) -> String? {
        switch outcome {
        case .saved, .trouble: nil
        case .refused(let why): tr("\(what) was undone. \(ServerView.sentence(why))")
        case .unknown(let why): tr("\(what) may not have worked. \(ServerView.sentence(why))")
        }
    }

    /// For a sheet that stays open until the change is saved: returns the
    /// complaint, or nil. A sheet closed meanwhile gets an alert.
    func saveServer(_ what: String, shown: SheetShown, _ edit: @escaping ServerEdits.Edit) async -> String? {
        let outcome = await withCheckedContinuation { (answer: CheckedContinuation<ServerEdits.Outcome, Never>) in
            serverEdits.add(edit, done: { answer.resume(returning: $0) })
            finishInBackground(serverEdits.last)
        }
        guard let told = Self.complaint(what, outcome) else { return nil }
        if !shown.isShown { say(told) }
        if case .refused(let why) = outcome { return ServerView.sentence(why) }
        return told
    }

    func removeServerDevice(_ d: ServerDevice) {
        changeServer(tr("Removing “\(d.name)”")) { $0.devices.removeAll { $0.pin == d.pin } }
    }

    func removeVPNClient(_ client: VPNClient) {
        serverEdits.removeClient(client, done: { [weak self] in
            if let why = Self.complaint(tr("Removing “\(client.name)”"), $0) { self?.say(why) }
        })
        finishInBackground(serverEdits.last)
    }

    /// Adds a client of the OpenVPN or the WireGuard server. Its profile
    /// stays in `newClient` until the person is done with it: it exists
    /// nowhere else. Returns the complaint.
    func addVPNClient(_ vpn: ServerVPN, name: String, host: String, shown: SheetShown) async -> String? {
        let time = BackgroundTime(for: "Add a device")
        defer { time.end() }
        newClient = NewClient(vpn: vpn, profile: nil)
        func isThere(_ c: ServerConfig?) -> Bool {
            c?.clients(of: vpn).contains { $0.name.caseInsensitiveCompare(name) == .orderedSame } ?? false
        }
        let was = isThere(serverConfig)
        do {
            newClient?.profile = try await helper.addVPNClient(vpn, name: name, host: host)
        } catch {
            // Its answer may be what got lost, and the profile with it.
            let why = ServerView.sentence(Self.reason(error))
            let now = try? await helper.server()
            let told: String
            if was || (now != nil && !isThere(now?.config)) {
                told = tr("“\(name)” was not added. \(why)")
            } else if now != nil {
                told = tr("“\(name)” was added, but its profile did not arrive. Remove it and add it again. \(why)")
            } else {
                told = tr("“\(name)” may have been added, but its profile did not arrive. If it is on the list, remove it and add it again. \(why)")
            }
            newClient = nil
            if !shown.isShown { say(told) }
            return told
        }
        await refreshServer()
        return nil
    }
}

/// A change on its way to another computer takes a while: it goes on, for
/// as long as iOS allows, when the app is left.
@MainActor func finishInBackground(_ change: Task<Void, Never>?) {
    let time = BackgroundTime(for: "Change Snake on another computer")
    Task {
        await change?.value
        time.end()
    }
}

/// A VPN app's client being added (no profile yet), or its profile, until
/// the person is done with it.
struct NewClient {
    let vpn: ServerVPN
    var profile: VPNProfile?
    /// Saved to a file: nothing is lost any more.
    var saved = false
}

/// Whether a sheet is still on screen: its save's complaint becomes an
/// alert once it is not. A sheet keeps one in its state and sets it in
/// onDisappear.
@MainActor final class SheetShown {
    var isShown = true
}

extension AppModel {
    /// Where a page of it is: this device's own are tabs.
    func page(_ name: String) -> String { computer == nil ? tr("\(name) tab") : tr("\(name) page of \(here)") }

    /// Whether the editor of a refused save can open again: not once its
    /// computer was removed.
    func canEditAgain(_ notice: Notice) -> Bool {
        guard notice.draft != nil else { return false }
        var there = notice.there
        if case .server(let m, _) = notice.draft { there = m.pages }
        guard let id = there?.computer?.id, let list = computers.list else { return true }
        return list.contains { $0.id == id }
    }

    /// Why a call failed. With a computer it is this device's own Snake
    /// that may not answer, not the computer's.
    func reason(_ error: Error) -> String { computer == nil ? error.localizedDescription : ComputerModel.reason(error) }

    /// The device the model is about, inside a sentence.
    var here: String { computer.map { "“\($0.name)”" } ?? tr("this \(deviceName)") }
    /// The way of a policy's, an exit's or a tunnel's connections.
    func pathSheet(_ shown: ShownPath) -> PathSheet {
        PathSheet(shown, device: computer?.name ?? tr("This \(deviceName)"),
                  symbol: computer != nil ? "desktopcomputer" : deviceName == "iPad" ? "ipad" : "iphone") { [helper] in
            try await helper.path(of: $0)
        }
    }
    /// The title of one of its pages.
    func title(_ page: String) -> String { computer.map { tr("\(page) on \($0.name)") } ?? page }
    /// Its settings and activity can be reached: another computer's only
    /// with a newer Snake there, and while that routes.
    var fullAccess: Bool { computer == nil || status?.configRevision != nil }
    /// There is something to show and to change.
    var ready: Bool { status != nil && (computer == nil || fullAccess && configRead) }

    static func undoneText(_ what: String, _ why: Error, _ known: Bool) -> String {
        let reason = ComputerModel.reason(why).sentence
        return known ? tr("\(what) was undone. \(reason)") : tr("\(what) may not have worked. \(reason)")
    }

    func undone(_ what: String, _ why: Error, _ known: Bool) {
        say(tr("Could Not Save"), Self.undoneText(what, why, known))
    }
}

extension View {
    /// Alerts wait until this sheet is gone.
    func holdsNotices() -> some View { modifier(HoldsNotices()) }

    /// Repeats `work` every two seconds while the view shows and the app
    /// is not in the background.
    func polling(_ work: @escaping @MainActor () async -> Void) -> some View { modifier(Polling(work: work)) }
}

/// The sheets on screen in one window that hold alerts back: the alert
/// is the tab view's, which cannot show one over a sheet. Each window
/// has its own (iPad), which goes away with it.
@MainActor @Observable final class SheetsShown {
    private var count = 0

    var any: Bool { count > 0 }

    func came() { count += 1 }

    func went() {
        Task { [weak self] in
            // The sheet goes away first.
            try? await Task.sleep(for: .milliseconds(350))
            self?.count -= 1
        }
    }
}

private struct HoldsNotices: ViewModifier {
    @Environment(SheetsShown.self) private var sheets

    func body(content: Content) -> some View {
        content.onAppear { sheets.came() }.onDisappear { sheets.went() }
    }
}

extension View {
    /// On a page both this device and the computers have: keeps what it
    /// shows read while it is open. This device's state and settings are
    /// read all the time (AppModel.start), its activity only here.
    func reads(_ need: AppModel.Need, of model: AppModel) -> some View {
        polling {
            if model.computer != nil {
                await model.refresh(there: need)
            } else if need == .activity {
                await model.readActivity()
            }
        }
        .onDisappear { model.forgetRecords() }
    }
}

private struct Polling: ViewModifier {
    @Environment(\.scenePhase) private var phase
    let work: @MainActor () async -> Void

    func body(content: Content) -> some View {
        content.task(id: phase == .background) {
            guard phase != .background else { return }
            while !Task.isCancelled {
                await work()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}
