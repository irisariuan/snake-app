import SnakeMobile
import SwiftUI
import UIKit

/// The computers this device manages (Settings > Computers). The core
/// keeps the keys and makes the calls; each computer has a model of its
/// own on them.
@MainActor
@Observable
final class ComputersModel {
    private(set) var list: [Computer]?
    private(set) var problem: String?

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
        for c in new ?? [] where remotes[c.id]?.computer != c { remotes[c.id]?.computer = c }
    }

    func model(of c: Computer) -> ComputerModel? {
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
        refused: { [weak app] in app?.undone("Changing “\(c.name)”", $0, $1) })
        finish(line.last)
    }

    func remove(_ c: Computer) {
        line.add({ $0.removeAll { $0.id == c.id } },
                 send: { [helper] in try await helper.removeComputer(c.id) },
                 refused: { [weak app] in app?.undone("Removing “\(c.name)”", $0, $1) })
        finish(line.last)
    }
}

/// One of them. A Wi-Fi may lose a call: what is known stays on screen
/// while a few readings in a row do not come back.
@MainActor
@Observable
final class ComputerModel {
    var computer: Computer
    private(set) var status: HelperStatus?
    private(set) var problem: String?
    private(set) var policies: [PolicySwitch]?
    private(set) var server: ServerView?
    private(set) var serverProblem: String?
    /// A client just added, whose profile exists nowhere else.
    var newClient: NewClient?

    @ObservationIgnored let helper: any HelperAPI
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var misses = 0
    /// Pause, resume and restarts go out one after another.
    @ObservationIgnored private var last: Task<Void, Never>?
    private static let patience = 2

    @ObservationIgnored private lazy var statusLine = StatusLine<HelperStatus>(
        shown: { [weak self] in self?.status },
        show: { [weak self] in if self?.status != $0 { self?.status = $0 } },
        reread: { [weak self] in Task { await self?.refresh() } })
    @ObservationIgnored private lazy var policyLine = EditLine<[PolicySwitch]>(
        show: { [weak self] in if self?.policies != $0 { self?.policies = $0 } },
        read: { [helper] in try await helper.policies() }, patience: ComputerModel.patience)
    @ObservationIgnored private lazy var serverEdits = ServerEdits(
        show: { [weak self] in if self?.server != $0 { self?.server = $0 } },
        read: { [helper] in try await helper.server() },
        write: { [helper] in try await helper.setServer($0) },
        remove: { [helper] in try await helper.removeVPNClient($0, name: $1) },
        explain: { ComputerModel.reason($0) }, patience: ComputerModel.patience)

    init(_ computer: Computer, helper: any HelperAPI, app: AppModel) {
        self.computer = computer
        self.helper = helper
        self.app = app
    }

    /// The computer inside a sentence.
    var here: String { "“\(computer.name)”" }

    /// The words for a failure. The core's own "not running" would be read
    /// as the other computer's.
    static func reason(_ error: Error) -> String {
        if case HelperError.notRunning = error { return "Snake on this \(deviceName) did not answer." }
        return error.localizedDescription
    }

    private func say(_ text: String, draft: EditDraft? = nil) {
        app?.say("On \(here)", text, draft: draft)
    }

    func refresh() async {
        let mark = statusLine.mark
        do {
            let s = try await helper.status()
            statusLine.take(s, askedAt: mark)
            guard statusLine.isNewestReading(mark) else { return }
            if problem != nil { problem = nil }
            misses = 0
            try? await policyLine.refresh()
        } catch {
            guard statusLine.failed(mark) else { return }
            misses += 1
            problem = Self.reason(error)
            if misses > Self.patience {
                status = nil
                policies = nil
            }
        }
    }

    /// An action, shown at once; a refusal takes it back with a message.
    private func act(_ guess: @escaping (inout HelperStatus) -> Void, failed: String,
                     _ call: @escaping @Sendable () async throws -> HelperStatus) {
        let mark = statusLine.begin(guess)
        let previous = last, time = BackgroundTime(for: "Change Snake on another computer")
        last = Task {
            defer { time.end() }
            await previous?.value
            do {
                statusLine.took(mark, try await call())
            } catch {
                statusLine.refused(mark)
                say("\(failed) \(Self.reason(error).sentence)")
            }
        }
    }

    func pause(minutes: Int) {
        let until = minutes > 0 ? Date().addingTimeInterval(Double(minutes) * 60) : nil
        act({ $0.paused = PauseStatus(until: until) }, failed: "Could not pause.") { [helper] in try await helper.pause(minutes: minutes) }
    }

    func resume() {
        act({ $0.paused = nil }, failed: "Could not resume.") { [helper] in try await helper.resume() }
    }

    func restartTunnel(_ t: TunnelStatus) {
        act({ s in
            if let i = s.tunnels.firstIndex(where: { $0.id == t.id }) {
                s.tunnels[i].error = "restarting"
                s.tunnels[i].lastHandshake = nil
            }
        }, failed: "Could not restart “\(t.label)”.") { [helper] in try await helper.restartTunnel(id: t.id) }
    }

    func setPolicy(_ p: PolicySwitch, on: Bool) {
        policyLine.add({ list in
            if let i = list.firstIndex(where: { $0.id == p.id }) { list[i].on = on }
        }, send: { [helper] in try await helper.setPolicy(p.id, on: on) },
        refused: { [weak self] why, known in
            self?.say(AppModel.undoneText("Turning “\(p.name)” \(on ? "on" : "off")", why, known))
        })
        finish(policyLine.last)
    }

    // MARK: Its server

    var serverConfig: ServerConfig { server?.config ?? ServerConfig() }

    func refreshServer() async {
        do {
            try await serverEdits.refresh()
            if serverProblem != nil { serverProblem = nil }
        } catch {
            let why = Self.reason(error)
            // The status says so in a moment.
            serverProblem = why.contains("routing is stopped") ? nil : why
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
        finish(serverEdits.last)
    }

    private static func complaint(_ what: String, _ outcome: ServerEdits.Outcome) -> String? {
        switch outcome {
        case .saved, .trouble: nil
        case .refused(let why): "\(what) was undone. \(ServerView.sentence(why))"
        case .unknown(let why): "\(what) may not have worked. \(ServerView.sentence(why))"
        }
    }

    /// For a sheet that stays open until the change is saved: returns the
    /// complaint, or nil. A sheet closed meanwhile gets an alert.
    func saveServer(_ what: String, shown: SheetShown, _ edit: @escaping ServerEdits.Edit) async -> String? {
        let outcome = await withCheckedContinuation { (answer: CheckedContinuation<ServerEdits.Outcome, Never>) in
            serverEdits.add(edit, done: { answer.resume(returning: $0) })
            finish(serverEdits.last)
        }
        guard let told = Self.complaint(what, outcome) else { return nil }
        if !shown.isShown { say(told) }
        if case .refused(let why) = outcome { return ServerView.sentence(why) }
        return told
    }

    func removeServerDevice(_ d: ServerDevice) {
        changeServer("Removing “\(d.name)”") { $0.devices.removeAll { $0.pin == d.pin } }
    }

    func removeVPNClient(_ client: VPNClient) {
        serverEdits.removeClient(client, done: { [weak self] in
            if let why = Self.complaint("Removing “\(client.name)”", $0) { self?.say(why) }
        })
        finish(serverEdits.last)
    }

    /// Adds a client of the OpenVPN or the WireGuard server. Its profile
    /// stays in `newClient` until the person is done with it: it exists
    /// nowhere else. Returns the complaint.
    func addVPNClient(_ vpn: ServerVPN, name: String, host: String, shown: SheetShown) async -> String? {
        let time = BackgroundTime(for: "Add a client")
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
                told = "“\(name)” was not added. \(why)"
            } else if now != nil {
                told = "“\(name)” was added, but its profile did not arrive. Remove it and add it again. \(why)"
            } else {
                told = "“\(name)” may have been added, but its profile did not arrive. If it is on the list, remove it and add it again. \(why)"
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
@MainActor private func finish(_ change: Task<Void, Never>?) {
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
    static func undoneText(_ what: String, _ why: Error, _ known: Bool) -> String {
        "\(what) \(known ? "was undone" : "may not have worked"). \(ComputerModel.reason(why).sentence)"
    }

    func undone(_ what: String, _ why: Error, _ known: Bool) {
        say("Could Not Save", Self.undoneText(what, why, known))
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
