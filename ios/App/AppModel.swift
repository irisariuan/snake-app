import AppIntents
import Foundation
import Observation
import SnakeMobile

enum AppTab: String, CaseIterable, Hashable {
    case overview, policies, tunnels, activity, settings
}

/// What the app shows: the core's state, read every two seconds, and
/// the configuration being edited. The same shape as the Mac app's
/// model; the core is reached through the tunnel extension while the
/// VPN is on and inside the app while it is off.
@MainActor
@Observable
final class AppModel {
    var tab: AppTab = .overview
    var status: HelperStatus?
    var config = ClientConfig()
    var records: [FlowRecord] = []
    /// Why the core cannot be reached.
    var problem: String?
    /// Alerts waiting to be shown, oldest first: a second refusal does
    /// not replace the first.
    private(set) var notices: [Notice] = []
    /// The alert on screen now (the first notice).
    var notice: Notice? { holding ? nil : notices.first }
    /// An error to show in an alert titled "Snake" (setting one queues it).
    var alert: String? {
        get { notice?.text }
        set {
            if let newValue { notices.append(Notice(title: "Snake", text: newValue)) } else { dismissNotice(notice?.id) }
        }
    }
    /// An editor to open again with a refused draft ("Edit Again").
    var reopen: Reopen?
    /// True for a moment after an alert closed (see dismissNotice).
    private var holding = false

    /// Queues an alert.
    func say(_ title: String, _ text: String, draft: EditDraft? = nil) {
        notices.append(Notice(title: title, text: text, draft: draft))
    }

    /// Takes the alert on screen away. The next one waits a moment, so
    /// SwiftUI shows it as a new alert. `id` names the alert, so the
    /// button and the closing alert do not both take one away.
    func dismissNotice(_ id: UUID?, editAgain: Bool = false) {
        guard let first = notices.first, first.id == id, !holding else { return }
        let again = editAgain ? first.draft : nil
        notices.removeFirst()
        holding = true
        Task { [weak self] in
            // The alert goes away first; a sheet cannot open while it does.
            try? await Task.sleep(for: .milliseconds(350))
            self?.holding = false
            if let again {
                self?.tab = again.tab
                self?.reopen = Reopen(draft: again)
            }
        }
    }

    let helper: any HelperAPI
    let vpn: VPNController
    let demo: Bool

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var haveConfig = false
    /// Actions sent to the core and not answered yet: the screen already
    /// shows their result, so the regular reading does not overwrite it.
    @ObservationIgnored private var pending = 0
    /// The VPN switch as the person last set it, and the one change of
    /// the system's VPN under way (see SwitchLine).
    @ObservationIgnored private lazy var line: SwitchLine = {
        let vpn = self.vpn
        return SwitchLine(
            turn: { on in
                if on { await vpn.turnOn() } else { await vpn.turnOff() }
                return vpn.problem
            },
            phase: { vpn.look() },
            pause: { try? await Task.sleep(for: .milliseconds(500)) })
    }()

    init(helper: any HelperAPI, vpn: VPNController, demo: Bool) {
        self.helper = helper
        self.vpn = vpn
        self.demo = demo
    }

    /// SNAKE_DEMO=1 shows sample data; SNAKE_TAB opens a tab.
    static func make() -> AppModel {
        let env = ProcessInfo.processInfo.environment
        let demo = env["SNAKE_DEMO"] == "1"
        let vpn = VPNController()
        let helper: any HelperAPI = demo
            ? DemoHelper()
            : TransportHelper(transport: PhoneCore(vpn: vpn, local: LocalCore.make(directory: SnakeShared.coreDirectory())))
        let model = AppModel(helper: helper, vpn: vpn, demo: demo)
        if let tab = env["SNAKE_TAB"].flatMap(AppTab.init(rawValue:)) { model.tab = tab }
        return model
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            if self?.demo == false { await self?.vpn.load() }
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    func refresh() async {
        do {
            let s = try await helper.status()
            // Not over a change that is newer than the reading (a save
            // in line, or one made while the helper was asked): then
            // the next round reads again.
            if !haveConfig, try await saves.reread() {
                haveConfig = true
                // Profile names in spoken Shortcuts phrases.
                SnakeShortcuts.updateAppShortcutParameters()
            }
            let r = try await helper.records()
            if pending == 0, saves.waiting == 0, status != s { status = s }
            if records != r { records = r }
            problem = nil
        } catch {
            status = nil
            haveConfig = false
            problem = error.localizedDescription
        }
    }

    /// Saves a configuration and waits for the core's word, for a sheet
    /// that stays open until it is saved. The change shows at once and
    /// takes its turn behind the changes already on their way. Returns
    /// the core's complaint (the change is then undone), or nil when it
    /// was saved and applied.
    func save(_ new: ClientConfig) async -> String? {
        await saves.save(new)
    }

    /// A change made away from the screen (a Shortcut), which may run
    /// before the app has read anything: made on top of what the helper
    /// has once the changes still being saved are through, so it does
    /// not undo them. Returns as `save` does; throws when the helper
    /// cannot be read or `edit` throws.
    func change(_ edit: (inout ClientConfig) throws -> Void) async throws -> String? {
        try await saves.change(edit)
    }

    /// Shows the new configuration at once and sends it to the core; if
    /// the core refuses it, the app goes back to what the core has and
    /// says why: "<what> was undone. <reason>". The changes made after
    /// the refused one are undone with it and not sent.
    ///
    /// `draft` is what the person typed: the alert then offers "Edit
    /// Again", which opens the editor with it, so nothing typed is lost.
    /// `onSaved` runs once the core took the change. `notSaved` runs
    /// when it was undone: `refused` is true when the core refused this
    /// change, false when it went with a refused one before it.
    func apply(_ new: ClientConfig, what: String? = nil, draft: EditDraft? = nil, onSaved: (() -> Void)? = nil,
               notSaved: ((_ refused: Bool) -> Void)? = nil) {
        saves.add(new) { [weak self] outcome in
            let undone = what.map { "\($0) was undone. " } ?? "That change was undone. "
            switch outcome {
            case .saved:
                onSaved?()
            case .refused(let why, let later):
                notSaved?(true)
                self?.say("Could Not Save", undone + why.sentence + SaveLine.alsoUndone(later), draft: draft)
            case .undone:
                notSaved?(false)
                // The refusal before it already said so; an editor's
                // draft gets its own alert, so it can be opened again.
                guard draft != nil else { return }
                self?.say("Could Not Save", undone + SaveQueue<ClientConfig, HelperStatus>.undoneWithEarlier, draft: draft)
            }
        }
    }

    /// The changes on screen that the core has not answered yet, and
    /// their order (see SaveQueue). While any waits, the regular reading
    /// leaves the shown state alone.
    @ObservationIgnored private lazy var saves = SaveQueue<ClientConfig, HelperStatus>(
        shown: { [weak self] in self?.config ?? ClientConfig() },
        show: { [weak self] in self?.config = $0 },
        send: { [helper = self.helper] in try await helper.setConfig($0) },
        took: { [weak self] in
            self?.status = $0
            // Profile names in spoken Shortcuts phrases.
            SnakeShortcuts.updateAppShortcutParameters()
        },
        saved: { [helper = self.helper] in
            var c = try await helper.config()
            c.adoptProfileSwitches()
            return c
        },
        // The next reading takes the configuration from the core again.
        unsure: { [weak self] in self?.haveConfig = false },
        explain: { $0.localizedDescription })

    /// Runs a core action after showing its expected result; on failure
    /// the previous state comes back with the reason.
    private func optimistic(_ expected: (inout HelperStatus) -> Void, title: String,
                            _ call: @escaping () async throws -> HelperStatus) {
        let old = status
        if var s = status {
            expected(&s)
            status = s
        }
        pending += 1
        Task {
            do {
                let s = try await call()
                pending -= 1
                status = s
            } catch {
                pending -= 1
                status = old
                say(title, error.localizedDescription)
            }
        }
    }

    /// The profile whose switches the policy list shows and changes: the
    /// one running now (nil: none runs, so each policy's own switch).
    var shownProfile: Int? {
        guard let id = status?.profile?.id ?? config.profileAt(router: homeRouterKey)?.id,
              config.profiles.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// The saved router whose network this device is on (nil: away).
    var homeRouterKey: String? {
        status?.home?.state == HomeStatus.home ? status?.home?.key : nil
    }

    /// Turns a policy on or off in the running profile (no profile: its
    /// own switch).
    func setPolicy(_ policy: Policy, on: Bool) {
        var c = config
        c.setOn(on, policy: policy.id, in: shownProfile)
        apply(c, what: (on ? "Switching on “" : "Switching off “") + policy.name + "”")
    }

    /// Switches profile at once (nil: automatically, by router); the
    /// policy switches follow at once too. Refused: both come back, with
    /// the reason.
    func pickProfile(_ id: Int?) {
        var c = config
        guard c.profilePick != id else { return }
        c.profilePick = id
        let before = status
        if let p = c.profileAt(router: homeRouterKey) {
            let why = id != nil ? "picked" : (p.routers.contains(homeRouterKey ?? "") ? "router" : "default")
            status?.profile = ProfileStatus(id: p.id, name: p.name, why: why)
        } else {
            status?.profile = nil
        }
        let name = id.flatMap { i in c.profiles.first { $0.id == i }?.name }
        let undone = Flag()
        apply(c, what: name.map { "Switching to “\($0)”" } ?? "Switching profiles automatically",
              notSaved: { [weak self] refused in
                  undone.isSet = true
                  // Refused: what was shown before the switch, until the
                  // core is read. Undone with a change before it: that
                  // one put the screen back, and `before` may hold its guess.
                  if refused { self?.status = before }
              })
        let saved = saves.last
        Task { [weak self] in
            await saved?.value
            // Not switched: show what the core runs.
            if undone.isSet { await self?.refresh() }
        }
    }

    func checkHome() {
        Task {
            do {
                status = try await helper.checkHome()
            } catch {
                alert = error.localizedDescription
            }
        }
    }

    /// Pauses routing (0 minutes: until resumed): everything goes out
    /// directly, kill switches included; tunnels stay connected.
    func pause(minutes: Int) {
        let until = minutes > 0 ? Date().addingTimeInterval(Double(minutes) * 60) : nil
        optimistic({ $0.paused = PauseStatus(until: until) }, title: "Could Not Pause") { [helper] in
            try await helper.pause(minutes: minutes)
        }
    }

    func resume() {
        optimistic({ $0.paused = nil }, title: "Could Not Resume") { [helper] in
            try await helper.resume()
        }
    }

    /// Reconnects one tunnel; it shows "Restarting" at once.
    func restartTunnel(_ id: String) {
        optimistic({ s in
            if let i = s.tunnels.firstIndex(where: { $0.id == id }) {
                s.tunnels[i].error = "restarting"
                s.tunnels[i].lastHandshake = nil
            }
        }, title: "Could Not Restart the Tunnel") { [helper] in
            try await helper.restartTunnel(id: id)
        }
    }

    /// Whether a tunnel can be restarted now: Snake is on and a policy
    /// uses the tunnel, so it runs.
    func canRestart(_ id: String) -> Bool {
        routing && status?.tunnels.contains { $0.id == id && $0.running } == true
    }

    /// The VPN is on (in the demo: always). Right after the switch is
    /// flipped, what the person asked for, until the system agrees or
    /// refuses.
    var routing: Bool { demo || (line.wish ?? vpn.isOn) }

    /// The switch shows the wish at once. Flipped again while the
    /// system is still changing, only the wish changes: the change under
    /// way goes on to the last one, so quick flips end where the switch
    /// was left.
    func setRouting(_ on: Bool) {
        guard !demo, line.flip(on) else { return }
        Task {
            if case .refused(let on, let why) = await line.follow() {
                say(on ? "Could Not Turn On Snake" : "Could Not Turn Off Snake", why)
            }
            // The core moves between the extension and the app (also
            // when the last wish was refused after an earlier one went
            // through).
            haveConfig = false
            await refresh()
        }
    }

    /// For Shortcuts: waits until the switch's change is through, also
    /// one already under way that took the flip along, and returns how
    /// it ended.
    /// nil: still switching after 25 seconds (an action in the
    /// background gets about 30 from the system).
    func routingSettled() async -> SwitchLine.End? {
        await line.settled(looks: 50)
    }

    /// Restart is under way: the Settings button shows it at once.
    var restarting = false

    /// Restart: the closest iOS allows to quitting and opening again
    /// (see VPNController.restart). The app forgets what it read, the
    /// routing extension's tunnel stops and starts again when it was on,
    /// and the app reads everything afresh. On a refusal it says why;
    /// the VPN is then as the system reports it.
    func restart() {
        guard !restarting else { return }
        restarting = true
        stop()
        status = nil
        records = []
        haveConfig = false
        Task {
            if !demo {
                // The restart takes the switch's turn: a flip under way
                // ends first, and one made meanwhile is followed after.
                let vpn = self.vpn
                let result = await line.restart {
                    await vpn.restart()
                    return vpn.problem
                }
                if let problem = result.problem { say("Could Not Restart Snake", problem) }
                if case .refused(let on, let why) = result.after {
                    say(on ? "Could Not Turn On Snake" : "Could Not Turn Off Snake", why)
                }
            }
            restarting = false
            start()
        }
    }

    func tunnelName(_ id: String) -> String {
        config.tunnels.first { $0.id == id }?.label ?? id
    }
}

/// A yes or no that a later step of the same action reads (main actor only).
private final class Flag {
    var isSet = false
}

/// An alert, and the draft a refused save came from.
struct Notice: Identifiable {
    let id = UUID()
    let title: String
    let text: String
    var draft: EditDraft?
}

/// What an editor held when its save was refused.
enum EditDraft {
    case policy(Policy, isNew: Bool)
    /// A folder's settings, under the folder's name before the edit.
    case folder(String, Folder)
    case tunnel(Tunnel)
    case profile(Profile, isNew: Bool, isDefault: Bool)

    var tab: AppTab {
        switch self {
        case .policy, .folder, .profile: return .policies
        case .tunnel: return .tunnels
        }
    }
}

/// A request to open an editor again; RootView shows it in a sheet.
struct Reopen: Identifiable, Equatable {
    let id = UUID()
    let draft: EditDraft

    static func == (a: Reopen, b: Reopen) -> Bool { a.id == b.id }
}

extension String {
    /// The core writes its reasons in lower case: as a sentence, with a
    /// capital first letter.
    var sentence: String { prefix(1).uppercased() + dropFirst() }
}
