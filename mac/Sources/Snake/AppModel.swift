import AppKit
import Foundation
import Observation
import SnakeKit

enum Page: String, CaseIterable, Identifiable {
    case overview, policies, lists, profiles, allApps, tunnels, router, server, computers, extensions, activity, diagnostics, helper

    var id: Self { self }

    var title: String {
        switch self {
        case .overview: return tr("Overview")
        case .policies: return tr("Policies")
        case .lists: return tr("Rule Lists")
        case .profiles: return tr("Profiles")
        case .allApps: return tr("Default")
        case .tunnels: return tr("Exits")
        case .router: return tr("Routers")
        case .server: return tr("Snake Server")
        case .computers: return tr("Devices")
        case .extensions: return tr("Extensions")
        case .activity: return tr("Activity")
        case .diagnostics: return tr("Diagnostics")
        case .helper: return tr("Helper")
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.50percent"
        case .policies: return "arrow.triangle.branch"
        case .lists: return "list.bullet.clipboard"
        case .profiles: return "rectangle.stack"
        case .allApps: return "square.grid.2x2"
        case .tunnels: return "arrow.up.forward.square"
        case .router: return "wifi.router"
        case .server: return "server.rack"
        case .computers: return "laptopcomputer.and.iphone"
        case .extensions: return "puzzlepiece.extension"
        case .activity: return "list.bullet.rectangle"
        case .diagnostics: return "stethoscope"
        case .helper: return "gearshape.2"
        }
    }
}

/// What the app shows: the helper's state, read every two seconds while
/// somebody may look (ReadingPace), and the configuration being edited.
@MainActor
@Observable
final class AppModel {
    var page: Page? = .overview
    var status: HelperStatus? {
        didSet {
            let new = MenuSummary(status: status)
            if new != menu { menu = new }
        }
    }
    /// What the menu bar item shows. Apart from the state, whose counters
    /// change with each reading: the item is drawn again only for news.
    private(set) var menu = MenuSummary(status: nil)
    var config = ClientConfig()
    var records: [FlowRecord] = []
    /// The records were read since the Activity page opened (an empty
    /// list then means that there are none).
    private(set) var recordsRead = false
    /// Why this Mac's activity could not be read the last time.
    private(set) var activityProblem: String?
    /// Why the helper cannot be reached.
    var problem: String?
    /// This Mac as a server for other devices, read while the Server
    /// page is open (ServerModel.swift). nil: not read yet, or not there.
    var server: ServerView?
    /// Why it cannot be read.
    var serverProblem: String?
    /// The VPN app's client just added (see addVPNClient).
    var newClient: NewClient?
    /// The computers this Mac may manage, and who may manage this Mac,
    /// read while the Devices page is open (ComputersModel.swift).
    var computers: [Computer]?
    var computersProblem: String?
    /// The computers a tunnel is being made to.
    var joining: Set<String> = []
    var control: ControlView?
    var controlProblem: String?
    /// What Windows and Android devices keep on this Mac (SyncHomePage.swift).
    var syncHome: SyncHomeView?
    var syncHomeProblem: String?
    /// The pages open on the Devices page.
    var computerPath: [ComputerPlace] = []
    /// The computer this model is about (nil: this Mac), and its policies.
    var computer: Computer?
    var policySwitches: [PolicySwitch]?
    /// Readings of the computer that failed since one came back, and how
    /// many may before its state goes off the screen. (This Mac's helper
    /// is asked over a socket, which loses nothing.)
    @ObservationIgnored private var misses = 0
    @ObservationIgnored private var patience: Int { computer == nil ? 0 : 2 }
    /// Pauses, resumes and tunnel restarts not answered yet.
    @ObservationIgnored private(set) var actions: [(id: UUID, call: @Sendable () async throws -> Void, task: Task<Void, Never>)] = []
    /// The models of the computers opened so far, and theirs: this one,
    /// which shows their alerts.
    @ObservationIgnored var remotes: [String: AppModel] = [:]
    @ObservationIgnored weak var parent: AppModel?
    /// Alerts waiting to be shown, oldest first: a second refusal does
    /// not replace the first.
    private(set) var notices: [Notice] = []
    /// The person used the settings window last: messages show there.
    var settingsInFront = false
    /// The alert on screen now (the first notice).
    var notice: Notice? { holding ? nil : notices.first }
    /// An error to show in an alert (setting one queues it).
    var alert: String? {
        get { notice?.text }
        set {
            if let newValue { put(Notice(text: newValue)) } else { dismissNotice(notice?.id) }
        }
    }
    /// An editor to open again with a refused draft ("Edit Again").
    var reopen: Reopen?
    /// What that editor started from the first time.
    @ObservationIgnored private var reopenBase: ClientConfig?

    /// An editor opens: the configuration its draft was made from.
    func editorBase() -> ClientConfig {
        defer { reopenBase = nil }
        return reopenBase ?? config
    }

    /// Before an editor saves: the same `part` of the configuration may
    /// have changed while it was open (in another app, or the menu bar). Then it says so
    /// once, and saving again replaces that change.
    func changedElsewhere(_ base: inout ClientConfig?, _ part: (ClientConfig) -> ClientConfig) -> String? {
        guard let was = base, !part(was).same(as: part(config)) else { return nil }
        base = config
        return tr("This was changed or removed while it was open here. Save again to replace that change, or cancel to keep it.")
    }

    let helper: any HelperAPI
    let demo: Bool
    /// Looks for new versions of MITM rule lists.
    @ObservationIgnored let mitmChecks = MITMListChecks()

    /// The policies through iCloud. nil: this build cannot, or this is
    /// another computer's model.
    @ObservationIgnored private(set) var sync: PolicySync?

    /// The policies are the same on the person's other devices.
    var synced: Bool { sync?.isOn == true }

    /// What a save sends, with what an edit settled.
    private func prepared(_ new: ClientConfig) -> ClientConfig {
        var c = new
        c.tidyMissing(since: config)
        c.settleExits()
        // What the person changes here is changed knowing the exits.
        c.olderWords = false
        return sync?.prepared(c) ?? c
    }

    /// The helper inside the app, and its build (read once: the file does not change while the app runs).
    @ObservationIgnored let bundledHelper = Bundle.main.url(forResource: "snaked", withExtension: nil)
    /// The command line tool inside the app.
    @ObservationIgnored let bundledTool = Bundle.main.url(forResource: "snake", withExtension: nil)
    @ObservationIgnored private(set) lazy var bundledBuild: String? = bundledHelper.flatMap(HelperUpdate.build(of:))

    /// macOS's network extension (nil: this build of the app has none).
    @ObservationIgnored let systemProxy: SystemProxy? = SystemProxy.shared

    /// The helper that runs is not the one inside this app.
    var helperUpdate: Bool {
        computer == nil && !demo && HelperUpdate.needed(running: status, bundled: bundledBuild)
    }

    @ObservationIgnored private var loop: Task<Void, Never>?
    /// When the state is read again, and the wait until then.
    @ObservationIgnored private var pace = ReadingPace()
    @ObservationIgnored private var nap: Task<Void, Never>?
    /// The wait is longer than while somebody looks.
    @ObservationIgnored private var napsLong = false
    @ObservationIgnored private var menuOpen = false
    @ObservationIgnored private var haveConfig = false
    /// The settings were read at least once.
    private(set) var configRead = false
    /// Routing was started for this run of the app (Quit stops it).
    @ObservationIgnored private var routingStarted = false

    /// The widgets (WidgetLink.swift; nil: this build has none).
    @ObservationIgnored private(set) var widgets: WidgetLink?
    @ObservationIgnored var askingOff = false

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
            model.open(page)
        }
        // The menu bar item shows the state without the window, so the
        // reading starts with the app, not with the window.
        model.widgets = WidgetLink(model)
        if !demo, let tool = model.bundledTool { HostBrowser.renew(tool, home: FileManager.default.homeDirectoryForCurrentUser) }
        model.start()
        model.startSync()
        if !demo { model.systemProxy?.appOpened() }
        // SNAKE_TEST_PAUSE=1 (sample data only) starts paused, for pictures.
        if demo, env["SNAKE_TEST_PAUSE"] == "1" { model.pause(minutes: 30) }
        return model
    }

    private func startSync() {
        sync = .make(
            demo: demo, file: URL.applicationSupportDirectory.appending(path: "Snake/icloud-sync.json"),
            settings: .init(
                ready: { [weak self] in
                    guard let s = self?.status else { return .notYet }
                    // It would drop the marks, and all would go to iCloud.
                    let marks = self?.sync?.keepsSomething != true || s.knows("only_here")
                    return marks && s.knows("missing") && s.knows("policy_mitm") && s.knows("extensions") && s.knows("policy_content") && s.knows("mitm_lists") && s.knows("selection_speed") && s.knows("mitm_auto") ? .yes : .no(tr("The Snake that runs the policies is older and would not keep this. Update it first."))
                },
                read: { [saves] in try await saves.settled() },
                change: { [weak self, saves] in
                    let why = try await saves.change($0)
                    // The person's own changes went with it.
                    if let why, saves.undoneWithLast > 0 { self?.alert = tr("The policies from iCloud were refused on this device: \(why)") }
                    return why
                },
                changes: { [saves] in saves.changes }),
            helper: { [weak self] in self?.helper },
            listen: { NSApplication.shared.registerForRemoteNotifications() })
        if showsSyncHome { sync?.link = HomeLink(helper: helper) }
        sync?.start()
        // SNAKE_TEST_SYNC=1 (sample data only) switches it on, for pictures.
        if demo, ProcessInfo.processInfo.environment["SNAKE_TEST_SYNC"] == "1" { Task { await sync?.turnOn() } }
    }

    func start() {
        guard loop == nil else { return }
        pace.act()
        watchSight()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                guard let nap = self?.startNap() else { return }
                await withTaskCancellationHandler { await nap.value } onCancel: { nap.cancel() }
            }
        }
    }

    private func startNap() -> Task<Void, Never> {
        let pause = pace.next(status, watched: menuOpen || WindowSight.any, waiting: statusLine.waiting > 0 || saves.waiting > 0)
        napsLong = pause != ReadingPace.often
        let new = Task { _ = try? await Task.sleep(for: pause.length, tolerance: pause.tolerance) }
        nap = new
        return new
    }

    /// The person did something: the state is read now if that would take
    /// long, and often for a while.
    private func hurry() {
        pace.act()
        wake()
    }

    private func wake() {
        guard napsLong else { return }
        napsLong = false
        nap?.cancel()
    }

    /// Reads the state at once when a window can be seen again or a menu opens.
    private func watchSight() {
        let center = NotificationCenter.default
        for name in [NSWindow.didChangeOcclusionStateNotification, NSApplication.didBecomeActiveNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if WindowSight.any { self?.wake() } }
            }
        }
        // The menu bar item's menu too.
        for (name, open) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.menuOpen = open
                    if open { self?.wake() }
                }
            }
        }
    }

    func refresh() async {
        if computer != nil { return await refreshRemote() }
        var mark = statusLine.mark
        do {
            // Opening the app starts routing again after a quit. An
            // older helper does not know the call (it always routes),
            // and the call is tried again while the helper is missing.
            if !routingStarted {
                if (try? await helper.startRouting()) != nil { routingStarted = true }
            }
            mark = statusLine.mark
            let s = try await helper.status()
            if !demo { ProblemNotifier.shared?.look(at: s) }
            // Not over a change that is newer than the reading (a save
            // in line, or one made while the helper was asked): then
            // the next round reads again.
            try await readConfig(s)
            // Not over an action's result that is newer than the
            // reading, or still on its way (see StatusLine).
            statusLine.take(s, askedAt: mark)
            // Not over the failure of a newer round.
            if statusLine.isNewestReading(mark), problem != nil { problem = nil }
            leaveGlance()
            if !demo { mitmChecks.lookIfDue(self) }
        } catch {
            if !demo, case HelperError.notRunning = error { ProblemNotifier.shared?.look(at: nil) }
            // A reading that failed is as old as one that came back: it
            // does not take a newer action's result off the screen. The
            // action's own answer and the next reading tell.
            // Nor does one asked before a newer reading came back.
            guard statusLine.failed(mark) else { return }
            if status != nil { status = nil }
            haveConfig = false
            let why = error.localizedDescription
            if problem != why { problem = why }
            // The helper ended, and its interface with it.
            if !demo, TunnelInterface.isUp() == false { widgets?.off() }
        }
    }

    /// Reads the settings the first time, and again when the helper has
    /// others than the screen: another app may have changed them.
    private func readConfig(_ s: HelperStatus) async throws {
        // While it routes nothing it names no revision, and neither do the
        // settings read from it: it may have changed a followed router's
        // policies just before it stopped.
        let old = s.configRevision != revisions.newest(config.revision)
        guard !haveConfig || old, try await saves.reread() else { return }
        haveConfig = true
        if !configRead { configRead = true }
        useExits(s)
        sync?.changed()
        // Profile names in spoken Shortcuts phrases.
        if computer == nil { SnakeShortcuts.updateAppShortcutParameters() }
    }

    /// Once: the device's own settings go by exits from now on. The helper
    /// makes them of what the policies said themselves. A refusal leaves all
    /// as it was, and the Exits page offers it again.
    private func useExits(_ s: HelperStatus) {
        guard computer == nil, !triedExits, s.knows("exits"), config.useExits != true, saves.waiting == 0 else { return }
        triedExits = true
        Task { _ = try? await change { $0.useExits = true } }
    }
    @ObservationIgnored private var triedExits = false

    /// Reads the activity: up to 500 connections, so only while the
    /// Activity page shows. A stopped helper has none and refuses.
    func readActivity() async {
        do {
            try await readRecords()
            if activityProblem != nil { activityProblem = nil }
        } catch {
            guard !Task.isCancelled else { return }
            let stopped = HelperError.notRouting(error)
            if stopped, !records.isEmpty { records = [] }
            activityProblem = stopped ? nil : error.localizedDescription
        }
    }

    private func readRecords() async throws {
        // Numbered as asked: the records of a slower, older round do not
        // replace those of a newer one.
        recordsAsked += 1
        let round = recordsAsked
        let r = try await helper.records()
        // Not once the page was left: its loop is cancelled then.
        guard round > recordsShown, computer == nil || shownPage == .activity && !Task.isCancelled else { return }
        recordsShown = round
        if !recordsRead { recordsRead = true }
        if records != r { records = r }
    }

    /// Another computer's activity is kept only while its page shows.
    func forgetRecords() {
        if !records.isEmpty { records = [] }
        if recordsRead { recordsRead = false }
    }

    /// The same for a computer this Mac manages. It is on a network that
    /// may lose a call: its state stays on screen while a few in a row
    /// do not come back (`patience`).
    private func refreshRemote() async {
        let mark = statusLine.mark
        do {
            let s = try await helper.status()
            // Its keys and activity only for a page that shows them.
            if s.configRevision != nil, let page = shownPage, page != .server {
                try await readConfig(s)
                if page == .activity { try await readRecords() }
            }
            if shownPage != .activity { forgetRecords() }
            statusLine.take(s, askedAt: mark)
            guard statusLine.isNewestReading(mark) else { return }
            problem = nil
            misses = 0
            if s.configRevision == nil { try? await policyLine.refresh() }
        } catch {
            guard statusLine.failed(mark) else { return }
            misses += 1
            problem = error.localizedDescription
            if misses > patience {
                status = nil
                policySwitches = nil
            }
        }
    }

    /// The helper's state read now, for a step away from the screen (a
    /// Shortcut). It goes on screen under the rule of StatusLine.
    func readStatus() async throws -> HelperStatus {
        let mark = statusLine.mark
        let s = try await helper.status()
        // The helper answered: an older round's problem is not left up.
        if statusLine.take(s, askedAt: mark) { problem = nil }
        return s
    }

    /// A call to the helper that shows no expected result first (a
    /// Shortcut's pause): the state it answers with goes on screen
    /// under the rule of StatusLine, and is returned.
    func answer(of call: () async throws -> HelperStatus) async throws -> HelperStatus {
        hurry()
        let mark = statusLine.mark
        let s = try await call()
        statusLine.answer(s, sentAt: mark)
        return s
    }

    /// Saves a configuration and waits for the helper's word, for a sheet
    /// that stays open until it is saved. The change shows at once and
    /// takes its turn behind the changes already on their way. Returns
    /// the helper's complaint (the change is then undone), or nil when
    /// it was saved and applied.
    ///
    /// `sheet` names the change for an alert ("Adding the tunnel"), and
    /// `shown` tells whether the sheet is still on screen. A sheet shows
    /// the complaint in itself; one that was closed meanwhile (Cancel,
    /// or its window closed) cannot, so the complaint becomes an alert.
    /// A complaint that comes while the app is closing (Restart, or the
    /// quit question open) is kept for the closing alert too.
    func save(_ new: ClientConfig, sheet: String? = nil, shown: SheetShown? = nil) async -> String? {
        let why = await saves.save(prepared(new))
        if let why, let sheet { sheetRefused(tr("\(sheet) was undone. ") + why, shown: shown) }
        return why
    }

    /// A sheet's complaint, for where the sheet cannot show it.
    func sheetRefused(_ text: String, shown: SheetShown?) {
        if let parent {
            parent.sheetRefused(away(text), shown: shown)
        } else if shown?.isShown == false {
            put(Notice(text: text))
        } else if closing {
            closingRefusals.append(text)
        }
    }

    /// Puts an alert in line; one about another computer says so.
    private func put(_ notice: Notice) {
        guard let parent, let computer else { return notices.append(notice) }
        parent.put(Notice(text: away(notice.text), draft: notice.draft, base: notice.base, computer: computer.id))
    }

    func away(_ text: String) -> String { tr("On \(here): \(text)") }

    /// True while the app may close: a restart is under way, or the
    /// quit question is open (see `stayOpen`).
    @ObservationIgnored private(set) var closing = false

    func beginClosing() { closing = true }

    /// The app stays open after all (Close Window, Cancel, a restart
    /// that could not launch). A sheet's complaint kept for the closing
    /// alert becomes an alert of the window when the sheet's window is
    /// gone (`windowGone`); otherwise the sheet shows it.
    func stayOpen(windowGone: Bool) {
        if windowGone { notices += closingRefusals.map { Notice(text: $0) } }
        closingRefusals = []
        closing = false
    }
    /// Sheets' complaints that came while `closing` (see `save`).
    @ObservationIgnored private var closingRefusals: [String] = []
    /// Alerts already put in a closing alert, so a later one does not
    /// tell them again.
    @ObservationIgnored private var toldOnClose: Set<UUID> = []

    /// What the app has not told yet and would lose with its window:
    /// the alerts still waiting (a refusal that came during a restart's
    /// wait or while the quit question was open, or while the window
    /// was closed), and sheets' complaints that came while closing.
    /// Each is given once; nil when there is nothing.
    func untold() -> String? {
        let waiting = notices.filter { !toldOnClose.contains($0.id) }
        toldOnClose.formUnion(waiting.map(\.id))
        let all = waiting.map(\.text) + closingRefusals
        closingRefusals = []
        return all.isEmpty ? nil : all.joined(separator: "\n\n")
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
        if computer != nil { return "" }
        if helperUpdate { return tr(" This app carries a newer helper: choose Update Helper on the Helper page.") }
        if !demo && bundledBuild == nil { return tr(" If the helper is older than this app, rebuild it from the latest snake-core and update it.") }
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
    /// `base` is the configuration its editor started from.
    /// `onSaved` runs once the helper took the change. `notSaved` runs
    /// when it was undone: `refused` is true when the helper refused this
    /// change, false when it went with a refused one before it.
    func apply(_ new: ClientConfig, what: String? = nil, draft: EditDraft? = nil, base: ClientConfig? = nil, onSaved: (() -> Void)? = nil,
               notSaved: ((_ refused: Bool) -> Void)? = nil) {
        saves.add(prepared(new)) { [weak self] outcome in
            let undone = what.map { tr("\($0) was undone. ") } ?? tr("That change was undone. ")
            switch outcome {
            case .saved:
                onSaved?()
            case .refused(let why, let later):
                notSaved?(true)
                self?.put(Notice(text: undone + why + SaveLine.alsoUndone(later), draft: draft, base: base))
            case .unknown(let why, let later):
                notSaved?(true)
                let unsure = tr("\(what ?? tr("That change")) may not have worked. ")
                self?.put(Notice(text: unsure + why + SaveLine.alsoUndone(later), draft: draft, base: base))
            case .undone:
                notSaved?(false)
                // The refusal before it already said so; an editor's
                // draft gets its own alert, so it can be opened again.
                guard draft != nil else { return }
                self?.put(Notice(
                    text: undone + SaveQueue<ClientConfig, HelperStatus>.undoneWithEarlier, draft: draft, base: base))
            }
        }
    }

    /// The changes on screen that the helper has not answered yet, and
    /// their order (see SaveQueue).
    @ObservationIgnored private(set) lazy var saves = SaveQueue<ClientConfig, HelperStatus>(
        shown: { [weak self] in self?.config ?? ClientConfig() },
        show: { [weak self] in self?.config = $0 },
        send: { [weak self, helper = self.helper] in
            self?.saveAnswer = nil
            self?.hurry()
            // The quit sent all there was (an alert it shows lets the
            // main thread run again).
            while self?.sentByQuit == true { try await Task.sleep(for: .seconds(60)) }
            // Saves go out one at a time, so one mark is enough.
            self?.saveSent = self?.statusLine.mark
            let c = self?.based($0) ?? $0
            // Not on the main thread, which a quit holds while it waits.
            let answer = Task.detached { try await helper.setConfig(c) }
            self?.saveUnderWay = (c, answer)
            defer { self?.saveUnderWay = nil }
            let s = try await answer.value
            self?.revisions.saved(from: c.revision, made: s.revision)
            return s
        },
        took: { [weak self] in
            // The state that came with the answer: not over an action's
            // result that is newer than the save (see StatusLine).
            self?.saveAnswer = $0
            if let self, let sent = self.saveSent { self.statusLine.answer($0, sentAt: sent) }
            self?.sync?.changed()
            // The helper writes the policies' older settings anew for the
            // exits, and may have made some.
            if self?.config.useExits == true { self?.haveConfig = false }
            // Profile names in spoken Shortcuts phrases.
            if self?.computer == nil { SnakeShortcuts.updateAppShortcutParameters() }
        },
        saved: { [helper = self.helper] in try await Self.settings(of: helper) },
        // The next reading takes the configuration from the helper again.
        unsure: { [weak self] in self?.haveConfig = false },
        explain: { [weak self] in $0.localizedDescription + (self?.olderHelperHint ?? "") },
        holds: { [weak self] has, sent in
            guard let self, has.holds(sent) else { return false }
            self.revisions.saved(from: self.based(sent).revision, made: has.revision)
            return true
        })

    /// The settings a helper has.
    private nonisolated static func settings(of helper: any HelperAPI) async throws -> ClientConfig {
        var c = try await helper.config()
        // A helper of an older version still sends its one router.
        c.moveOldRouter()
        c.movePoliciesToRouters()
        c.adoptProfileSwitches()
        return c
    }

    /// Which settings this app's saves made (see Revisions).
    @ObservationIgnored private var revisions = Revisions()
    /// A quit took over what the saves in line had to send.
    @ObservationIgnored private var sentByQuit = false
    /// The calls about followed routers that wait for their turn (without
    /// an answer) or for the helper.
    @ObservationIgnored private var followCalls: [FollowCall] = []

    private struct FollowCall: Sendable {
        let id: UUID
        let call: @Sendable () async throws -> HelperStatus
        /// The screen showed a change with it.
        let shows: Bool
        var answer: Task<HelperStatus, Error>?
        /// What the screen showed then.
        var built: ClientConfig?
    }
    /// The configuration on its way to the helper now.
    @ObservationIgnored private var saveUnderWay: (config: ClientConfig, answer: Task<HelperStatus, Error>)?

    /// A configuration to save, with the revision it is saved on.
    private func based(_ c: ClientConfig) -> ClientConfig {
        var c = c
        // This Mac's helper has no revision while it routes nothing.
        let none = computer == nil && status != nil && status?.configRevision == nil
        c.revision = none ? nil : revisions.newest(c.revision)
        return c
    }

    /// The server's changes on screen and on their way (see ServerEdits).
    @ObservationIgnored lazy var serverEdits = ServerEdits(
        show: { [weak self] in
            guard let self, self.server != $0 else { return }
            self.server = $0
        },
        read: { [helper = self.helper] in try await helper.server() },
        write: { [helper = self.helper] in try await helper.setServer($0, revision: $1) },
        remove: { [helper = self.helper] in try await helper.removeVPNClient($0, name: $1) },
        explain: { $0.localizedDescription }, patience: patience)

    /// The same for the lists of computers, the switch and the devices
    /// that may manage this Mac, and a computer's policies.
    @ObservationIgnored lazy var computersLine = EditLine<[Computer]>(
        show: { [weak self] in self?.show(computers: $0) },
        read: { [helper = self.helper] in try await helper.computers() })
    @ObservationIgnored lazy var controlLine = EditLine<ControlView>(
        show: { [weak self] in
            guard let self, self.control != $0 else { return }
            self.control = $0
        },
        read: { [helper = self.helper] in try await helper.control() })
    @ObservationIgnored lazy var syncHomeLine = EditLine<SyncHomeView>(
        show: { [weak self] in
            guard let self, self.syncHome != $0 else { return }
            self.syncHome = $0
        },
        read: { [helper = self.helper] in try await helper.syncHome() })
    @ObservationIgnored lazy var policyLine = EditLine<[PolicySwitch]>(
        show: { [weak self] in
            guard let self, self.policySwitches != $0 else { return }
            self.policySwitches = $0
        },
        read: { [helper = self.helper] in try await helper.policies() }, patience: patience)

    /// Puts an alert in line, with the draft it is about.
    func tell(_ text: String, draft: EditDraft? = nil) {
        put(Notice(text: text, draft: draft))
    }

    /// Takes the alert on screen away. The next one waits a moment:
    /// SwiftUI does not show an alert again while the last one closes.
    /// `id` names the alert, so the button and the closing alert do not
    /// both take one away.
    func dismissNotice(_ id: UUID?, editAgain: Bool = false) {
        guard let first = notices.first, first.id == id, !holding else { return }
        if editAgain, let draft = first.draft {
            if let id = first.computer {
                show(draft.page, of: id)
                remotes[id]?.reopen = Reopen(draft: draft)
                remotes[id]?.reopenBase = first.base
            } else {
                open(draft.page)
                reopen = Reopen(draft: draft)
                reopenBase = first.base
            }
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

    /// Which of the helper's answers may replace the state on screen:
    /// none while an action (pause, resume, turn on, a tunnel's restart,
    /// a profile switch) waits for its answer, and none that was asked
    /// for before the newest action was shown (see StatusLine).
    @ObservationIgnored private(set) lazy var statusLine = StatusLine<HelperStatus>(
        shown: { [weak self] in self?.status },
        show: { [weak self] in
            guard let self, self.status != $0 else { return }
            self.status = $0
        },
        reread: { [weak self] in Task { await self?.refresh() } })
    /// When the save now at the helper was sent, and the state its
    /// answer carried (for the profile switch, whose save it is).
    @ObservationIgnored private var saveSent: StatusLine<HelperStatus>.Mark?
    @ObservationIgnored private var saveAnswer: HelperStatus?
    /// Rounds of `refresh` that asked for the records, and the newest of
    /// them whose records are shown: two rounds can run at once (the
    /// regular one, a reread after an answer, the helper page's button).
    @ObservationIgnored private var recordsAsked = 0
    @ObservationIgnored private var recordsShown = 0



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
        let shown: ProfileStatus?
        if let p = c.profileAt(router: homeRouterKey) {
            let why = id != nil ? "picked" : (p.routers.contains(homeRouterKey ?? "") ? "router" : "default")
            shown = ProfileStatus(id: p.id, name: p.name, why: why)
        } else {
            shown = nil
        }
        let mark = statusLine.begin { $0.profile = shown }
        let name = id.flatMap { i in c.profiles.first { $0.id == i }?.name }
        apply(c, what: name.map { tr("Switching to “\($0)”") } ?? tr("Switching profiles automatically"),
              onSaved: { [weak self] in
                  // The helper's state came with the save's answer.
                  guard let self else { return }
                  if let s = self.saveAnswer { self.statusLine.took(mark, s) } else { self.statusLine.dropped(mark) }
              },
              notSaved: { [weak self] _ in
                  // Not switched (refused, or undone with a change
                  // before it): the guess goes off the screen, and the
                  // helper is read.
                  self?.statusLine.refused(mark)
              })
    }

    /// Pauses routing (minutes 0: until resumed). Everything goes out
    /// directly, kill switches included; tunnels stay up.
    func pause(minutes: Int) {
        let until = minutes > 0 ? Date().addingTimeInterval(Double(minutes) * 60) : nil
        let mark = statusLine.begin { $0.paused = PauseStatus(until: until) }
        act(mark, failed: tr("Could not pause. ")) { [helper] in try await helper.pause(minutes: minutes) }
    }

    /// Sends what `mark` shows already.
    private func act(_ mark: StatusLine<HelperStatus>.Mark, failed: String, _ call: @escaping @Sendable () async throws -> HelperStatus) {
        hurry()
        let id = UUID()
        // One after another at another computer: a slow pause must not
        // land after the resume, nor be all that a quit sends again.
        let previous = computer == nil ? nil : actions.last?.task
        let task = Task {
            await previous?.value
            do {
                let s = try await call()
                statusLine.took(mark, s)
            } catch {
                statusLine.refused(mark)
                alert = failed + error.localizedDescription
            }
            actions.removeAll { $0.id == id }
        }
        actions.append((id, { _ = try await call() }, task))
    }

    /// A call about a followed router (SnakeKit Follow.swift). It can change
    /// the settings at the helper, so it takes its turn between the saves.
    func follow(_ expected: @escaping (inout HelperStatus) -> Void, _ change: ((inout ClientConfig) -> Void)?,
                _ call: @escaping @Sendable () async throws -> HelperStatus) async -> String? {
        await runFollow(expected, change, call).complaint
    }

    private func runFollow(_ expected: @escaping (inout HelperStatus) -> Void, _ change: ((inout ClientConfig) -> Void)?,
                           _ call: @escaping @Sendable () async throws -> HelperStatus) async -> SaveQueue<ClientConfig, HelperStatus>.RunEnd {
        hurry()
        let mark = statusLine.begin(expected), id = UUID()
        followCalls.append(FollowCall(id: id, call: call, shows: change != nil))
        var said: HelperStatus?
        let end = await saves.run(change) { [self] built in
            // As with a save: a quit sends what waits here.
            while sentByQuit { try await Task.sleep(for: .seconds(60)) }
            // Not on the main thread, which a quit holds while it waits.
            let answer = Task.detached { try await call() }
            if let i = followCalls.firstIndex(where: { $0.id == id }) { (followCalls[i].answer, followCalls[i].built) = (answer, built) }
            said = try await answer.value
        }
        followCalls.removeAll { $0.id == id }
        if let said { statusLine.took(mark, said) } else { statusLine.refused(mark) }
        if case .made(let note?) = end { put(Notice(text: note)) }
        Task { await refresh() }
        return end
    }

    /// Changes a followed policy, which its router does. base: the settings
    /// the editor started from.
    func editFollowed(_ p: Policy, base: ClientConfig?, opened: ClientConfig?) {
        guard let was = (base ?? config).policies.first(where: { $0.id == p.id }) else { return }
        let helper = helper
        Task {
            let what = tr("Saving “\(p.name)”"), text: String
            let end = await runFollow({ _ in }, { $0.putFollowed(p) }, { try await helper.editFollowed(base: was, policy: p) })
            if case .unknown(let why, let later) = end {
                text = tr("\(what) may not have worked. ") + why + SaveLine.alsoUndone(later)
            } else if let why = end.complaint {
                text = tr("\(what) was undone. ") + why
            } else { return }
            put(Notice(text: text, draft: .policy(p, isNew: false), base: opened?.withOwn(of: p.id, from: config)))
        }
    }

    func resume() {
        let mark = statusLine.begin { $0.paused = nil }
        act(mark, failed: tr("Could not resume. ")) { [helper] in try await helper.resume() }
    }

    /// Turns routing on or off without quitting (Shortcuts actions).
    /// Off works like quitting, so the helper routes nothing, but the app
    /// stays open and does not start routing again by itself.
    func setRouting(_ on: Bool) async throws {
        routingStarted = true
        _ = try await answer { on ? try await helper.startRouting() : try await helper.stopRouting() }
        if on { await refresh() }
    }

    /// Closes a tunnel and opens it again. Shows "restarting" at once;
    /// the refresh loop then shows how it went.
    func restartTunnel(_ id: String) {
        let mark = statusLine.begin { s in
            if let i = s.tunnels.firstIndex(where: { $0.id == id }) {
                s.tunnels[i].error = "restarting"
                s.tunnels[i].lastHandshake = nil
            }
        }
        act(mark, failed: tr("Could not restart \(tunnelName(id)). ")) { [helper] in try await helper.restartTunnel(id: id) }
    }

    /// The tunnels being checked now.
    private(set) var checking: Set<String> = []

    /// Checks a tunnel; its row says so at once, and then what was found.
    func checkTunnel(_ id: String) {
        guard checking.insert(id).inserted else { return }
        Task {
            do {
                _ = try await helper.checkTunnel(id: id)
                await refresh()
            } catch {
                alert = tr("Could not check \(tunnelName(id)). ") + error.localizedDescription
            }
            checking.remove(id)
        }
    }

    /// The line of a tunnel's row about its health.
    func healthText(_ t: TunnelStatus) -> String? {
        checking.contains(t.id) ? tr("Checking…") : t.healthText
    }

    func turnOn() {
        hurry()
        let mark = statusLine.begin { $0.stopped = nil }
        Task {
            do {
                routingStarted = true
                let s = try await helper.startRouting()
                statusLine.took(mark, s)
                // The settings have another revision since.
                await refresh()
            } catch {
                statusLine.refused(mark)
                alert = tr("Could not turn Snake on. ") + error.localizedDescription
            }
        }
    }

    /// Connected mode: asks the helper to look at the network again.
    func checkHome() {
        Task {
            do {
                _ = try await answer { try await helper.checkHome() }
            } catch {
                alert = error.localizedDescription
            }
        }
    }

    /// The Default page's copy while it waits to be saved: the page
    /// keeps it here too (`holdDefaults`), so a quit can still save it.
    @ObservationIgnored private(set) var defaultsDraft: ClientConfig?
    /// How often the page wrote that copy. A save that answers after
    /// its page is gone takes the copy away only when nothing was
    /// written since, so an edit made on the page meanwhile stays, also
    /// one that looks the same.
    @ObservationIgnored private(set) var defaultsWrites = 0

    /// The newest copy a Default page handed to a save that has not
    /// answered yet. Kept here, not on the page: the page can be left
    /// and shown again while that save waits.
    @ObservationIgnored private(set) var defaultsSending: ClientConfig?
    /// Counts the hand-overs: only the save of the newest one clears
    /// `defaultsSending` (an older page's copy can look the same).
    @ObservationIgnored private var defaultsTurn = 0

    /// A Default page hands its copy to a save; returns its turn.
    func handDefaults(_ copy: ClientConfig) -> Int {
        defaultsTurn += 1
        defaultsSending = copy
        return defaultsTurn
    }

    /// The save of the hand-over `turn` has answered.
    func defaultsAnswered(_ turn: Int) {
        if turn == defaultsTurn { defaultsSending = nil }
    }
    /// Counts the page copies dropped by `undoDefaults`; the page shown
    /// lets go of its copy when it changes.
    private(set) var defaultsUndone = 0

    /// A Default page copy's save that was handed over when the page's
    /// copy had been written `written` times did not go through. An
    /// edit made on the page since, on top of that copy, and not handed
    /// to a save yet goes too (see DefaultPage.newerOnTop); returns it.
    func undoDefaults(since written: Int) -> ClientConfig? {
        guard let d = DefaultPage.newerOnTop(writtenSince: defaultsWrites != written,
                                             draft: defaultsDraft, sending: defaultsSending)
        else { return nil }
        holdDefaults(nil)
        defaultsUndone += 1
        return d
    }

    func holdDefaults(_ copy: ClientConfig?) {
        defaultsDraft = copy
        defaultsWrites += 1
    }

    /// Takes the page's copy for a save of the model's own. The page
    /// finds its copy gone here and lets go of it too, so it is not
    /// sent a second time (and not once more after a refusal).
    func takeDefaults() -> ClientConfig? {
        guard let d = defaultsDraft else { return nil }
        holdDefaults(nil)
        return d
    }

    /// Restarting: the Default page's edit of the last 0.8 s takes its
    /// turn behind the saves in line, and the restart waits for all of
    /// them, at most five seconds (a restart is also the way out of a
    /// helper that no longer answers). Not sent directly as in a quit:
    /// the main thread stays free here, so the saves in line still go
    /// out, and an older one would land on top of a direct save.
    func saveWaiting() async -> QuitSave {
        guard haveConfig else {
            return await within(seconds: 5, late: QuitSave.unanswered) { [self] in
                await waitForOthers()
                return .done
            }
        }
        waitsForRestart = true
        let end = await within(seconds: 5, late: QuitSave.unanswered) { [self] in
            var complaint: String?
            // Again while something is left: an edit or a save made
            // while these were waited for. Not after the five seconds:
            // nobody would hear of a refusal then.
            while waitsForRestart, defaultsDraft != nil || saves.waiting > 0 || othersWaiting {
                if let d = takeDefaults() {
                    let new = config.withDefaults(of: d)
                    if new != config, let why = await save(new), complaint == nil { complaint = why }
                }
                await saves.last?.value
                await waitForOthers()
            }
            if let complaint { return .refused(complaint) }
            return .done
        }
        waitsForRestart = false
        return end
    }

    /// True while a restart waits for the saves (see `saveWaiting`).
    @ObservationIgnored private var waitsForRestart = false

    /// Quitting: a change that is on screen but not at the helper yet
    /// goes there first. That is the Default page's edit of the last
    /// 0.8 s, and a save (of the settings or of the server) that waits
    /// for its turn or for its answer.
    /// Only for a quit: the main thread is held from here to the app's
    /// end, so the saves in line do not go out any more (they would
    /// land on top of this one otherwise).
    ///
    /// Holds the main thread for at most five seconds; with the stop of
    /// routing after it, a quit can take ten with a helper that does
    /// not answer. A save may take the helper longer than that while
    /// tunnels start: then this says `unanswered`, and the helper may
    /// still take the change.
    ///
    /// A save that left the app in the same instant is not waited for.
    /// Should the helper take that one after this one, it ends with
    /// that save's configuration, and the changes made after it (the
    /// page's edit among them) are lost as they were without this call.
    func saveShownAndWait() -> QuitSave {
        // Five seconds for all.
        let end = DispatchTime.now() + 5
        return saveConfigAndWait(until: end).and(sendOthersHeld(until: end))
    }

    func saveConfigAndWait(until end: DispatchTime) -> QuitSave {
        guard haveConfig || computer != nil && configRead,
              let shown = DefaultPage.unsent(shown: config, draft: defaultsDraft, waiting: saves.waiting)
        else { return .done }
        sentByQuit = true
        let helper = helper, new = based(shown), before = saveUnderWay
        // Of these, one can be under way instead of a save.
        let following = followCalls.first { $0.answer != nil }
        let laterCalls = followCalls.filter { $0.answer == nil }
        // Nothing but calls waits: they need no save of what is shown, and
        // the helper may have changed the settings for the one under way.
        let onlyCalls = saves.waiting - saves.calls == (before == nil ? 0 : 1) && shown.same(as: config)
        let done = DispatchSemaphore(value: 0)
        let answer = QuitAnswerBox()
        Task.detached {
            do {
                var new = new, saved = onlyCalls
                // The save under way goes first: this one is made on it.
                if let before {
                    do {
                        let made = try await Self.revision(of: before.config, answer: before.answer, at: helper)
                        saved = saved || new.same(as: before.config)
                        if new.revision != nil { new.revision = made }
                    } catch {
                        if case HelperError.refused = error { throw error }
                        // Its answer was lost: this one is sent all the same.
                        saved = false
                    }
                }
                if let following, let built = following.built {
                    var refusal: Error?
                    do { _ = try await following.answer?.value } catch { refusal = error }
                    // As in SaveQueue.run: this one goes on when the helper
                    // has what it was made on.
                    let has = try? await Self.settings(of: helper)
                    let made = has?.holds(built) == true
                    if made, new.revision != nil { new.revision = has?.revision }
                    saved = saved || has?.holds(new) == true
                    if let refusal, case HelperError.refused(let why) = refusal {
                        answer.refusal = why
                        // What was changed since was made on top of it.
                        if following.shows, !made {
                            done.signal()
                            return
                        }
                    }
                }
                if !saved {
                    if laterCalls.isEmpty {
                        _ = try await helper.setConfig(new)
                    } else {
                        // Its answer comes once the tunnels are up: not waited for.
                        // What the calls are to change shows in it already,
                        // and the helper leaves that out.
                        let sent = new
                        _ = try await Self.revision(of: sent, answer: Task { try await helper.setConfig(sent) }, at: helper, whole: false)
                    }
                }
                for later in laterCalls {
                    do { _ = try await later.call() } catch HelperError.refused(let why) { answer.refusal = why }
                }
            } catch HelperError.refused(let why) {
                answer.refusal = why
            } catch {
                // Not running or not readable: nothing to save to.
            }
            done.signal()
        }
        // Read only after the task's signal, which comes after its write.
        guard done.wait(timeout: end) == .success else { return .unanswered }
        if let why = answer.refusal { return .refused(why + olderHelperHint) }
        return .done
    }

    /// The revision a save made. Its answer comes only once the tunnels are
    /// up, which can take longer than a quit waits; the helper has the
    /// settings before that. whole false: it need not have all that was sent.
    private nonisolated static func revision(of sent: ClientConfig, answer: Task<HelperStatus, Error>, at helper: any HelperAPI, whole: Bool = true) async throws -> String? {
        let (first, tell) = AsyncStream.makeStream(of: Result<String?, Error>.self)
        let look = Task {
            while !Task.isCancelled, sent.revision != nil {
                if let has = try? await settings(of: helper), has.revision != sent.revision, !whole || has.holds(sent) {
                    tell.yield(.success(has.revision))
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        defer { look.cancel() }
        Task { tell.yield(await answer.result.map(\.revision)) }
        for await r in first { return try r.get() }
        return nil
    }

    /// Quitting: routing stops until the app opens again. Gives up after
    /// a few seconds so a stuck helper cannot hold the quit.
    func stopRoutingAndWait() {
        loop?.cancel()
        if !demo { ProblemNotifier.shared?.stop() }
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
        config.tunnels.first { $0.id == id }?.label ?? status?.tunnels.first { $0.id == id }?.label ?? id
    }
}

/// The helper's refusal of the save a quit waits for: written by the
/// saving task before its signal, read by the main thread after it.
private final class QuitAnswerBox: @unchecked Sendable {
    var refusal: String?
}

/// Whether a sheet is still on screen: its save's complaint becomes an
/// alert once it is not (see AppModel.save). A sheet keeps one in its
/// state and sets it in onDisappear.
@MainActor final class SheetShown {
    var isShown = true
}

/// An alert, and the draft a refused save came from.
struct Notice: Identifiable {
    let id = UUID()
    let text: String
    var draft: EditDraft?
    /// The configuration its editor started from.
    var base: ClientConfig?
    /// The computer it is about (nil: this Mac).
    var computer: String?
}

/// What an editor held when its save was refused.
enum EditDraft {
    case policy(Policy, isNew: Bool, way: PolicyExits? = nil, before: Int? = nil)
    /// A folder, under its name before the edit.
    case settings(folder: String, Folder)
    case tunnel(Tunnel)
    case router(RouterLink)
    case profile(Profile, isNew: Bool)
    case server(ServerSettings)
    case list(RuleListDraft)
    case mitmList(MITMListDraft)
    case exit(ExitDraft)
    case `extension`(ExtensionDraft)

    var page: Page {
        switch self {
        case .list, .mitmList: return .lists
        case .extension: return .extensions
        case .policy, .settings: return .policies
        case .tunnel, .exit: return .tunnels
        case .router: return .router
        case .profile: return .profiles
        case .server: return .server
        }
    }
}

/// A request to open an editor again; the page showing the editor takes it.
struct Reopen: Identifiable, Equatable {
    let id = UUID()
    let draft: EditDraft

    static func == (a: Reopen, b: Reopen) -> Bool { a.id == b.id }
}

extension AppModel: FollowHost {
    var followName: String { deviceName }
    func change(_ what: String, _ edit: (inout ClientConfig) -> Void) {
        var c = config
        edit(&c)
        apply(c, what: what)
    }
    func save(_ new: ClientConfig, mitmList draft: MITMListDraft, base: ClientConfig?) {
        apply(new, what: tr("Saving the rule list “\(draft.list.name)”"), draft: .mitmList(draft), base: base)
    }
    func save(_ new: ClientConfig, exit draft: ExitDraft, base: ClientConfig?) {
        var again = draft
        again.refused = true
        apply(new, what: tr("Saving the exit “\(draft.exit.name)”"), draft: .exit(again), base: base)
    }
    func listRefused(_ why: String) { tell(why) }
    func followRefused(_ why: String) { tell(why) }
}

extension AppModel: ExtensionHost {
    func save(_ new: ClientConfig, extension draft: ExtensionDraft, base: ClientConfig?) {
        apply(new, what: tr("Saving the extension “\(draft.it.name)”"), draft: .extension(draft), base: base)
    }
}
