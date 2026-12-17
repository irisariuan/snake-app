import Foundation
import Observation
import SnakeKit

enum Page: String, CaseIterable, Identifiable {
    case overview, policies, profiles, allApps, tunnels, router, activity, helper

    var id: Self { self }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .policies: return "Policies"
        case .profiles: return "Profiles"
        case .allApps: return "Default"
        case .tunnels: return "Tunnels"
        case .router: return "Routers"
        case .activity: return "Activity"
        case .helper: return "Helper"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.50percent"
        case .policies: return "arrow.triangle.branch"
        case .profiles: return "rectangle.stack"
        case .allApps: return "square.grid.2x2"
        case .tunnels: return "lock.shield"
        case .router: return "wifi.router"
        case .activity: return "list.bullet.rectangle"
        case .helper: return "gearshape.2"
        }
    }
}

/// What the app shows: the helper's state, read every two seconds, and
/// the configuration being edited.
@MainActor
@Observable
final class AppModel {
    var page: Page? = .overview
    var status: HelperStatus?
    var config = ClientConfig()
    var records: [FlowRecord] = []
    /// Why the helper cannot be reached.
    var problem: String?
    /// Alerts waiting to be shown, oldest first: a second refusal does
    /// not replace the first.
    private(set) var notices: [Notice] = []
    /// The alert on screen now (the first notice).
    var notice: Notice? { holding ? nil : notices.first }
    /// An error to show in an alert (setting one queues it).
    var alert: String? {
        get { notice?.text }
        set {
            if let newValue { notices.append(Notice(text: newValue)) } else { dismissNotice(notice?.id) }
        }
    }
    /// An editor to open again with a refused draft ("Edit Again").
    var reopen: Reopen?

    let helper: any HelperAPI
    let demo: Bool

    /// The helper inside the app, and its build (read once: the file does not change while the app runs).
    @ObservationIgnored let bundledHelper = Bundle.main.url(forResource: "snaked", withExtension: nil)
    /// The command line tool inside the app.
    @ObservationIgnored let bundledTool = Bundle.main.url(forResource: "snake", withExtension: nil)
    @ObservationIgnored private(set) lazy var bundledBuild: String? = bundledHelper.flatMap(HelperUpdate.build(of:))

    /// The helper that runs is not the one inside this app.
    var helperUpdate: Bool {
        !demo && HelperUpdate.needed(running: status, bundled: bundledBuild)
    }

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var haveConfig = false
    /// Routing was started for this run of the app (Quit stops it).
    @ObservationIgnored private var routingStarted = false

    /// The model of this run of the app, for the quit question.
    @ObservationIgnored static weak var current: AppModel?

    init(helper: any HelperAPI, demo: Bool) {
        self.helper = helper
        self.demo = demo
    }

    /// SNAKE_DEMO=1 shows sample data without a helper; SNAKE_PAGE opens a page.
    static func make() -> AppModel {
        let env = ProcessInfo.processInfo.environment
        let demo = env["SNAKE_DEMO"] == "1"
        let helper: any HelperAPI = demo
            ? DemoHelper()
            : HelperClient(socketPath: env["SNAKE_SOCKET"] ?? HelperClient.defaultSocket)
        let model = AppModel(helper: helper, demo: demo)
        current = model
        if let page = env["SNAKE_PAGE"].flatMap(Page.init(rawValue:)) {
            model.page = page
        }
        // The menu bar item shows the state without the window, so the
        // reading starts with the app, not with the window.
        model.start()
        // SNAKE_TEST_PAUSE=1 (sample data only) starts paused, for pictures.
        if demo, env["SNAKE_TEST_PAUSE"] == "1" { model.pause(minutes: 30) }
        return model
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func refresh() async {
        do {
            // Opening the app starts routing again after a quit. An
            // older helper does not know the call (it always routes),
            // and the call is tried again while the helper is missing.
            if !routingStarted {
                if (try? await helper.startRouting()) != nil { routingStarted = true }
            }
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
            // An action still on its way keeps showing its own result.
            if acting == 0, status != s { status = s }
            if records != r { records = r }
            problem = nil
        } catch {
            status = nil
            haveConfig = false
            problem = error.localizedDescription
        }
    }

    /// Saves a configuration and waits for the helper's word, for a sheet
    /// that stays open until it is saved. The change shows at once and
    /// takes its turn behind the changes already on their way. Returns
    /// the helper's complaint (the change is then undone), or nil when
    /// it was saved and applied.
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

    /// A refused setting is often one an older helper does not know yet.
    private var olderHelperHint: String {
        if helperUpdate { return " This app carries a newer helper: choose Update Helper on the Helper page." }
        if !demo && bundledBuild == nil { return " If the helper is older than this app, rebuild it from the latest snake-core and update it." }
        return ""
    }

    /// Shows a change at once (optimistic) and saves it behind the
    /// scenes. Saves go out one after another, in the order made. If the
    /// helper refuses one, the app goes back to what the helper has and
    /// says why, in an alert; the changes made after the refused one
    /// are undone with it and not sent. (The person's rule for every
    /// client: user actions show their result instantly.)
    ///
    /// `draft` is what the person typed: a refusal offers "Edit Again",
    /// which opens the editor with it, so nothing typed is lost.
    /// `onSaved` runs once the helper took the change. `notSaved` runs
    /// when it was undone: `refused` is true when the helper refused this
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
                self?.notices.append(Notice(text: undone + why + SaveLine.alsoUndone(later), draft: draft))
            case .undone:
                notSaved?(false)
                // The refusal before it already said so; an editor's
                // draft gets its own alert, so it can be opened again.
                guard draft != nil else { return }
                self?.notices.append(Notice(
                    text: undone + SaveQueue<ClientConfig, HelperStatus>.undoneWithEarlier, draft: draft))
            }
        }
    }

    /// The changes on screen that the helper has not answered yet, and
    /// their order (see SaveQueue).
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
            // A helper of an older version still sends its one router.
            c.moveOldRouter()
            c.movePoliciesToRouters()
            c.adoptProfileSwitches()
            return c
        },
        // The next reading takes the configuration from the helper again.
        unsure: { [weak self] in self?.haveConfig = false },
        explain: { [weak self] in $0.localizedDescription + (self?.olderHelperHint ?? "") })

    /// Takes the alert on screen away. The next one waits a moment:
    /// SwiftUI does not show an alert again while the last one closes.
    /// `id` names the alert, so the button and the closing alert do not
    /// both take one away.
    func dismissNotice(_ id: UUID?, editAgain: Bool = false) {
        guard let first = notices.first, first.id == id, !holding else { return }
        if editAgain, let draft = first.draft {
            page = draft.page
            reopen = Reopen(draft: draft)
        }
        notices.removeFirst()
        holding = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            self?.holding = false
        }
    }

    /// True for a moment after an alert closed (see dismissNotice).
    private var holding = false

    /// Actions on their way to the helper (pause, resume, turn on).
    @ObservationIgnored private var acting = 0


    func setMode(_ mode: String) {
        var c = config
        c.mode = mode
        apply(c)
    }

    /// The profile whose switches the policy lists show and change: the
    /// one running now (nil: none runs, so each policy's own switch).
    var shownProfile: Int? {
        guard let id = status?.profile?.id ?? config.profileAt(router: homeRouterKey)?.id,
              config.profiles.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// The saved router whose network this Mac is on (nil: away).
    var homeRouterKey: String? {
        status?.home?.state == HomeStatus.home ? status?.home?.key : nil
    }

    /// Whether a policy routes now: its switch in the running profile
    /// (or its own) and every folder it is in on.
    func isOn(_ p: Policy) -> Bool {
        config.folderOn(p) && config.isOn(p.id, in: shownProfile)
    }

    /// Turns a policy on or off in the running profile (no profile: its
    /// own switch).
    func setPolicy(_ id: Int, enabled: Bool) {
        var c = config
        c.setOn(enabled, policy: id, in: shownProfile)
        apply(c)
    }

    /// Switches profile at once (nil: automatically, by router). The
    /// switches in the policy lists follow at once too; the helper's
    /// next status says the same, or the switch is undone with a reason.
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
        acting += 1
        let name = id.flatMap { i in c.profiles.first { $0.id == i }?.name }
        let undone = Flag()
        apply(c, what: name.map { "Switching to “\($0)”" } ?? "Switching profiles automatically",
              notSaved: { [weak self] refused in
                  undone.isSet = true
                  // Refused: what was shown before the switch, until the
                  // helper is read. Undone with a change before it: that
                  // one put the screen back, and `before` may hold its guess.
                  if refused { self?.status = before }
              })
        let saved = saves.last
        Task { [weak self] in
            await saved?.value
            guard let self else { return }
            self.acting -= 1
            // Not switched: show what the helper runs.
            if undone.isSet { await self.refresh() }
        }
    }

    /// Pauses routing (minutes 0: until resumed). Everything goes out
    /// directly, kill switches included; tunnels stay up.
    func pause(minutes: Int) {
        let before = status
        status?.paused = PauseStatus(until: minutes > 0 ? Date().addingTimeInterval(Double(minutes) * 60) : nil)
        acting += 1
        Task {
            defer { acting -= 1 }
            do { status = try await helper.pause(minutes: minutes) } catch {
                status = before
                alert = "Could not pause. " + error.localizedDescription
            }
        }
    }

    func resume() {
        let before = status
        status?.paused = nil
        acting += 1
        Task {
            defer { acting -= 1 }
            do { status = try await helper.resume() } catch {
                status = before
                alert = "Could not resume. " + error.localizedDescription
            }
        }
    }

    /// Turns routing on or off without quitting (Shortcuts actions).
    /// Off works like quitting, so the helper routes nothing, but the app
    /// stays open and does not start routing again by itself.
    func setRouting(_ on: Bool) async throws {
        routingStarted = true
        status = on ? try await helper.startRouting() : try await helper.stopRouting()
    }

    /// Closes a tunnel and opens it again. Shows "restarting" at once;
    /// the refresh loop then shows how it went.
    func restartTunnel(_ id: String) {
        let before = status
        if let i = status?.tunnels.firstIndex(where: { $0.id == id }) {
            status?.tunnels[i].error = "restarting"
            status?.tunnels[i].lastHandshake = nil
        }
        acting += 1
        Task {
            defer { acting -= 1 }
            do { status = try await helper.restartTunnel(id: id) } catch {
                status = before
                alert = "Could not restart \(tunnelName(id)). " + error.localizedDescription
            }
        }
    }

    func turnOn() {
        let before = status
        status?.stopped = nil
        acting += 1
        Task {
            defer { acting -= 1 }
            do { try await setRouting(true) } catch {
                status = before
                alert = "Could not turn Snake on. " + error.localizedDescription
            }
        }
    }

    /// Connected mode: asks the helper to look at the network again.
    func checkHome() {
        Task {
            do {
                status = try await helper.checkHome()
            } catch {
                alert = error.localizedDescription
            }
        }
    }

    /// The Default page's copy while it waits to be saved (the page
    /// keeps it here too, so a quit can still save it).
    @ObservationIgnored var defaultsDraft: ClientConfig?

    /// Quitting: a change that is on screen but not at the helper yet
    /// goes there first. That is the Default page's edit of the last
    /// 0.8 s, and a save that waits for its turn or for its answer
    /// (the main thread is held from here on, so the saves in line
    /// would not go out any more). Returns the helper's reason when it
    /// refused the change; nil when it was saved, when there was none,
    /// or when the helper did not answer within five seconds.
    ///
    /// A save that left the app in the same instant is not waited for:
    /// should the helper take it after this one, it has what it would
    /// have had without this call.
    func saveShownAndWait() -> String? {
        guard haveConfig,
              let new = DefaultPage.unsent(shown: config, draft: defaultsDraft, waiting: saves.waiting)
        else { return nil }
        let helper = helper
        let done = DispatchSemaphore(value: 0)
        let answer = QuitAnswerBox()
        Task.detached {
            do {
                _ = try await helper.setConfig(new)
            } catch HelperError.refused(let why) {
                answer.refusal = why
            } catch {
                // Not running or not readable: nothing to save to.
            }
            done.signal()
        }
        // Read only after the task's signal, which comes after its write.
        guard done.wait(timeout: .now() + 5) == .success else { return nil }
        return answer.refusal
    }

    /// Quitting: routing stops until the app opens again. Gives up after
    /// a few seconds so a stuck helper cannot hold the quit.
    func stopRoutingAndWait() {
        loop?.cancel()
        let helper = helper
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            _ = try? await helper.stopRouting()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 5)
    }

    /// True on the home network in connected mode.
    var atHome: Bool { status?.home?.state == HomeStatus.home }

    func tunnelName(_ id: String) -> String {
        config.tunnels.first { $0.id == id }?.label ?? id
    }
}

/// A yes or no that a later step of the same action reads (main actor only).
private final class Flag {
    var isSet = false
}

/// The helper's refusal of the save a quit waits for: written by the
/// saving task before its signal, read by the main thread after it.
private final class QuitAnswerBox: @unchecked Sendable {
    var refusal: String?
}

/// An alert, and the draft a refused save came from.
struct Notice: Identifiable {
    let id = UUID()
    let text: String
    var draft: EditDraft?
}

/// What an editor held when its save was refused.
enum EditDraft {
    case policy(Policy, isNew: Bool)
    /// A folder (name of the folder edited) or the global settings (nil).
    case settings(folder: String?, Folder)
    case tunnel(Tunnel)
    case router(RouterLink)
    case profile(Profile, isNew: Bool)

    var page: Page {
        switch self {
        case .policy, .settings: return .policies
        case .tunnel: return .tunnels
        case .router: return .router
        case .profile: return .profiles
        }
    }
}

/// A request to open an editor again; the page showing the editor takes it.
struct Reopen: Identifiable, Equatable {
    let id = UUID()
    let draft: EditDraft

    static func == (a: Reopen, b: Reopen) -> Bool { a.id == b.id }
}
