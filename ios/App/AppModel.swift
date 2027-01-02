import AppIntents
import Foundation
import Observation
import SnakeMobile
import UIKit

enum AppTab: String, CaseIterable, Hashable {
    case overview, policies, tunnels, devices, activity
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
    /// The records were read once (an empty list then means that there
    /// are none).
    private(set) var recordsRead = false
    /// Why this device's activity could not be read the last time.
    private(set) var activityProblem: String?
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
            if let newValue { say("Snake", newValue) } else { dismissNotice(notice?.id) }
        }
    }
    /// An editor to open again with a refused draft ("Edit Again").
    var reopen: Reopen?
    /// What that editor started from the first time.
    @ObservationIgnored private var reopenBase: ClientConfig?
    /// The computer the model is about, when it is not this device's own
    /// (ComputersModel.swift), and the app's model, which shows its alerts.
    var computer: Computer?
    @ObservationIgnored weak var parent: AppModel?
    /// The settings were read at least once.
    private(set) var configRead = false
    /// Readings of the computer that failed since one came back.
    @ObservationIgnored private var misses = 0
    /// Its actions go out one after another.
    @ObservationIgnored private var lastAction: Task<Void, Never>?
    /// True for a moment after an alert closed (see dismissNotice).
    private var holding = false

    /// Queues an alert.
    func say(_ title: String, _ text: String, draft: EditDraft? = nil, base: ClientConfig? = nil) {
        guard let parent else { return notices.append(Notice(title: title, text: text, draft: draft, base: base)) }
        // The title names the computer.
        let what = ["Snake", tr("Could Not Save")].contains(title) ? "" : title.lowercased().sentence + ". "
        parent.notices.append(Notice(title: tr("On \(here)"), text: what + text.sentence, draft: draft, base: base, there: self))
    }

    /// An editor opens: the configuration its draft was made from.
    func editorBase() -> ClientConfig {
        defer { reopenBase = nil }
        return reopenBase ?? config
    }

    /// Before an editor saves: the same `part` of the configuration may
    /// have changed while it was open (in another app or window). Then it
    /// says so once, and saving again replaces that change.
    func changedElsewhere(_ base: inout ClientConfig?, _ part: (ClientConfig) -> ClientConfig) -> String? {
        guard let was = base, !part(was).same(as: part(config)) else { return nil }
        base = config
        return tr("This was changed or removed while it was open here. Save again to replace that change, or cancel to keep it.")
    }

    /// Takes the alert on screen away. The next one waits a moment, so
    /// SwiftUI shows it as a new alert. `id` names the alert, so the
    /// button and the closing alert do not both take one away.
    func dismissNotice(_ id: UUID?, editAgain: Bool = false) {
        guard let first = notices.first, first.id == id, !holding else { return }
        let again = editAgain ? first.draft : nil
        if again != nil { (first.there ?? self).reopenBase = first.base }
        notices.removeFirst()
        holding = true
        Task { [weak self] in
            // The alert goes away first; a sheet cannot open while it does.
            try? await Task.sleep(for: .milliseconds(350))
            if let again {
                self?.tab = first.there == nil ? again.tab : .devices
                self?.reopen = Reopen(draft: again, there: first.there)
                // The next alert would come in the same moment as the
                // editor, and one of the two could be lost. Once the
                // editor is up, it holds the alerts back (holdsNotices).
                try? await Task.sleep(for: .milliseconds(700))
            }
            self?.holding = false
        }
    }

    /// The computers this device manages (ComputersModel.swift).
    @ObservationIgnored private(set) lazy var computers = ComputersModel(app: self)

    /// The notifications about problems.
    @ObservationIgnored let alerts = ProblemAlerts()

    let helper: any HelperAPI
    let vpn: VPNController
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
        (c.olderWords, c.synced) = (false, false)
        return sync?.prepared(c) ?? c
    }
    /// The system's VPN was looked at once: before that nothing says whether
    /// the core runs in the extension or in the app.
    @ObservationIgnored private var vpnRead = false

    /// The model of this run of the app, for the system's notices.
    @ObservationIgnored static weak var current: AppModel?

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var haveConfig = false
    /// Which of the core's answers may replace the state on screen:
    /// none while an action (pause, resume, a tunnel's restart, a
    /// profile switch) waits for its answer, and none that was asked
    /// for before the newest action was shown (see StatusLine).
    @ObservationIgnored private lazy var statusLine = StatusLine<HelperStatus>(
        shown: { [weak self] in self?.status },
        show: { [weak self] in
            guard let self, self.status != $0 else { return }
            self.status = $0
            self.followPause()
        },
        reread: { [weak self] in Task { await self?.refresh() } })
    /// When the save now at the core was sent, and the state its answer
    /// carried (for the profile switch, whose save it is).
    @ObservationIgnored private var saveSent: StatusLine<HelperStatus>.Mark?
    @ObservationIgnored private var saveAnswer: HelperStatus?
    /// Rounds of `refresh` that asked for the records, and the newest of
    /// them whose records are shown: two rounds can run at once (the
    /// regular one, a reread after an answer, the one after the switch).
    @ObservationIgnored private var recordsAsked = 0
    @ObservationIgnored private var recordsShown = 0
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
        current = model
        model.prepareSync()
        if let tab = env["SNAKE_TAB"].flatMap(AppTab.init(rawValue:)) { model.tab = tab }
        return model
    }

    private func prepareSync() {
        sync = .make(
            demo: demo, file: URL.applicationSupportDirectory.appending(path: "Snake/icloud-sync.json"),
            settings: .init(
                ready: { [weak self] in
                    guard let self else { return .notYet }
                    if !demo, !vpnRead {
                        await vpn.load()
                        vpnRead = true
                    }
                    return .yes
                },
                read: { [saves] in try await saves.settled() },
                change: { [weak self, saves] in
                    let why = try await saves.change($0)
                    // The person's own changes went with it.
                    if let why, saves.undoneWithLast > 0 { self?.alert = PolicySync.refused(why) }
                    return why
                },
                changes: { [saves] in saves.changes }),
            helper: { [weak self] in self?.helper },
            listen: { UIApplication.shared.registerForRemoteNotifications() })
        // SNAKE_TEST_SYNC=1 (sample data only) switches it on, for pictures.
        if demo, ProcessInfo.processInfo.environment["SNAKE_TEST_SYNC"] == "1" { Task { await sync?.turnOn() } }
    }

    /// The app leaves the foreground: a change of the last seconds still
    /// goes to iCloud.
    func finishSync() {
        guard let sync else { return }
        sync.stop()
        guard sync.pending else { return }
        let time = BackgroundTime(for: "Sync policies")
        Task {
            await sync.sync()
            time.end()
        }
    }

    func start() {
        guard loop == nil else { return }
        // They may have changed while the app was in the background.
        haveConfig = false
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

    /// What a page about another computer needs read.
    enum Need { case state, settings, activity }

    /// The same for another computer: its keys and activity only for a
    /// page that shows them. A Wi-Fi may lose a call, so what is known
    /// stays on screen while a few readings in a row do not come back.
    func refresh(there need: Need) async {
        let mark = statusLine.mark
        do {
            let s = try await helper.status()
            if s.configRevision != nil, need != .state {
                try await readConfig(s)
                if need == .activity { try await readRecords() }
            }
            // While a save waits, its answer brings the state.
            if saves.waiting == 0 { statusLine.take(s, askedAt: mark) } else { statusLine.passed(mark) }
            guard statusLine.isNewestReading(mark) else { return }
            if problem != nil { problem = nil }
            misses = 0
        } catch {
            // Not the end of the page's own reading.
            guard !Task.isCancelled, statusLine.failed(mark) else { return }
            misses += 1
            problem = ComputerModel.reason(error)
            if misses > ComputerModel.patience { status = nil }
        }
    }

    /// Reads the settings the first time, and again when the helper has
    /// others than the screen: another app may have changed them.
    private func readConfig(_ s: HelperStatus) async throws {
        // The core has others than the screen when the tunnel extension
        // changed them for a Focus, or a followed router did. The one in the
        // app names no revision: when the VPN goes off this reads once more.
        let old = s.configRevision != revisions.newest(config.revision)
        guard !haveConfig || old, try await saves.reread() else { return }
        haveConfig = true
        if !configRead { configRead = true }
        useExits(s)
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
    /// Activity page shows.
    func readActivity() async {
        do {
            try await readRecords()
            if activityProblem != nil { activityProblem = nil }
        } catch {
            if !Task.isCancelled { activityProblem = reason(error).sentence }
        }
    }

    private func readRecords() async throws {
        // Numbered as asked: the records of a slower, older round do not
        // replace those of a newer one.
        recordsAsked += 1
        let round = recordsAsked
        let r = try await helper.records()
        // Not once the page was left: its reading is cancelled then.
        guard round > recordsShown, !Task.isCancelled else { return }
        recordsShown = round
        if !recordsRead { recordsRead = true }
        if records != r { records = r }
    }

    /// Another computer's activity is kept only while its page shows.
    func forgetRecords() {
        guard computer != nil else { return }
        if !records.isEmpty { records = [] }
        if recordsRead { recordsRead = false }
    }

    func refresh() async {
        if computer != nil { return await refresh(there: .state) }
        let mark = statusLine.mark
        do {
            let s = try await helper.status()
            // Not over a change that is newer than the reading (a save
            // in line, or one made while the helper was asked): then
            // the next round reads again.
            try await readConfig(s)
            // Not over an action's result that is newer than the
            // reading, or still on its way (see StatusLine), and not
            // while a save waits: its answer brings the state.
            if saves.waiting == 0 { statusLine.take(s, askedAt: mark) } else { statusLine.passed(mark) }
            // Not over the failure of a newer round.
            if statusLine.isNewestReading(mark) { problem = nil }
            if !demo, vpn.status == .connected { alerts.askWhenItHelps(config) }
            if !demo { mitmChecks.lookIfDue(self) }
        } catch {
            // A reading that failed is as old as one that came back: it
            // does not take a newer action's result off the screen. The
            // action's own answer and the next reading tell.
            // Nor does one asked before a newer reading came back.
            guard statusLine.failed(mark) else { return }
            status = nil
            haveConfig = false
            problem = error.localizedDescription
        }
        // Also when the state is the same: the VPN can have gone off,
        // or a countdown was refused while the app was in the background.
        followPause()
        leaveGlance()
    }

    @ObservationIgnored private lazy var glances = GlanceFeed(group: SnakeShared.appGroup)

    /// Leaves the widgets' copy of the state (SnakeGlance). Not while it
    /// is unknown, and "on" only once the VPN is up.
    private func leaveGlance() {
        guard computer == nil, haveConfig, demo || vpn.unread == nil else { return }
        // Off already: nothing to ask any more.
        if !demo, !routing { dropAskOff() }
        // While an action or a save waits for its answer, this is a guess.
        guard statusLine.waiting == 0, saves.waiting == 0 else { return }
        let up = demo || vpn.liveSession != nil
        guard !up || status != nil else { return }
        var g = Glance(status: status, config: config, on: up)
        g.sample = demo
        glances.put(g, active: UIApplication.shared.applicationState == .active)
    }

    // What the widgets' buttons do (WidgetActions). The app may have
    // been started for it in the background. Each ends with a look at
    // the core, so the widgets' copy is right when they are drawn again.

    private func readyForWidget() async throws {
        guard !demo else { return }
        await vpn.load()
        if let why = vpn.unread { throw SnakeIntentError(reason: why) }
        try await waitWhileSwitching()
    }

    func pauseFromWidget(minutes: Int) async throws {
        try await readyForWidget()
        guard routing else {
            await refresh()
            throw SnakeIntentError(reason: tr("Snake is off. Turn it on first."))
        }
        newPause()
        do {
            _ = try await answer { try await helper.pause(minutes: minutes) }
        } catch {
            // The answer can be lost after the core paused.
            await refresh()
            await settleCountdown()
            throw error
        }
        await refresh()
        await settleCountdown()
    }

    func resumeFromWidget() async throws {
        try await resumeFromCountdown()
        await refresh()
    }

    func turnOnFromWidget() async throws {
        try await readyForWidget()
        // The first time iOS asks to allow the VPN, which needs the app
        // on screen.
        guard demo || vpn.installed else { throw WidgetActionMissing() }
        if !routing {
            setRouting(true)
            if case .refused(_, let why)? = await routingSettled() { throw SnakeIntentError(reason: why) }
            // Settled counts "connecting" as on, the widgets do not.
            try? await waitWhileSwitching()
        }
        await refresh()
    }

    /// A control in Control Center asked to turn Snake off: the question
    /// waits its turn among the alerts, and until a sheet is gone.
    func askOff() {
        guard !notices.contains(where: \.asksOff) else { return }
        notices.append(Notice(title: tr("Turn Off Snake?"), text: tr("Nothing is routed or blocked until it is on again."), asksOff: true))
    }

    /// An unanswered question has lost its reason.
    func dropAskOff() {
        guard notices.contains(where: \.asksOff) else { return }
        if let first = notices.first, first.asksOff { dismissNotice(first.id) }
        notices.removeAll(where: \.asksOff)
    }

    func runProfileFromControl(_ reference: String?) async throws {
        try await readyForWidget()
        do {
            _ = try await runProfile(reference)
        } catch {
            await refresh()
            throw error
        }
        await refresh()
    }

    func switchPolicyFromWidget(_ reference: String, on: Bool) async throws {
        try await readyForWidget()
        do {
            _ = try await switchPolicy(reference, to: on ? .on : .off)
        } catch {
            await refresh()
            throw error
        }
        await refresh()
    }

    /// The countdown shown outside the app while Snake is paused.
    @ObservationIgnored private lazy var countdown = PauseCountdown()

    private func followPause() {
        guard computer == nil else { return }
        if !routing, !demo, vpn.unread != nil {
            countdown.follow(.unknown)
        } else if !routing {
            countdown.follow(.none)
        } else if let status {
            countdown.follow(status.paused.map { .running(until: $0.until) } ?? .none)
        } else {
            countdown.follow(.unknown)
        }
    }

    /// Brings the countdown in line with the state and waits until that
    /// is through: for everything that ends while the app is in the
    /// background, where iOS may stop it right after.
    func settleCountdown() async {
        followPause()
        await countdown.settled()
    }

    /// A pause is about to be asked for.
    func newPause() {
        // A pause of another computer has no countdown here.
        guard computer == nil else { return }
        countdown.newPause()
    }

    /// For what happens away from the screen. While the VPN starts or
    /// stops, calls still reach the core in the app, whose changes (a
    /// pause too) the one in the extension would miss.
    func waitWhileSwitching() async throws {
        var looks = 0
        while !demo, [.connecting, .disconnecting].contains(vpn.status) {
            guard looks < 20 else { throw ActionError(tr("Snake is still switching.")) }
            looks += 1
            try await Task.sleep(for: .milliseconds(500))
            _ = vpn.look()
        }
    }

    /// Resume, on the countdown: the app may have been started for it
    /// in the background. Without a running VPN there is no pause left,
    /// and only the countdown goes away. When it is not known whether
    /// the VPN runs, the pause may go on: that is a failure, and the
    /// countdown stays.
    func resumeFromCountdown() async throws {
        if !demo {
            await vpn.load()
            if let why = vpn.unread { throw SnakeIntentError(reason: why) }
            try await waitWhileSwitching()
        }
        if routing { _ = try await answer { try await helper.resume() } }
        await settleCountdown()
    }

    /// iOS started the app in the background after a pause's end: the
    /// countdown goes away when the core says that the pause is over.
    func pauseMayHaveEnded() async {
        if !demo { await vpn.load() }
        _ = await readStatus()
        await settleCountdown()
    }

    /// A call to the core that shows no expected result first (a
    /// Shortcut's pause): the state it answers with goes on screen
    /// under the rule of StatusLine, and is returned.
    func answer(of call: () async throws -> HelperStatus) async throws -> HelperStatus {
        let mark = statusLine.mark
        let s = try await call()
        statusLine.answer(s, sentAt: mark)
        return s
    }

    /// The core's state read now, for a step away from the screen (a
    /// Shortcut); nil when it cannot be read. It goes on screen under
    /// the rule of StatusLine.
    func readStatus() async -> HelperStatus? { try? await statusNow() }

    /// The same, with the reason when it cannot be read.
    func statusNow() async throws -> HelperStatus {
        let mark = statusLine.mark
        let s = try await helper.status()
        // The helper answered: an older round's problem is not left up.
        if statusLine.take(s, askedAt: mark) { problem = nil }
        return s
    }

    /// Saves a configuration and waits for the core's word, for a sheet
    /// that stays open until it is saved. The change shows at once and
    /// takes its turn behind the changes already on their way. Returns
    /// the core's complaint (the change is then undone), or nil when it
    /// was saved and applied.
    func save(_ new: ClientConfig) async -> String? {
        let time = computer.map { _ in BackgroundTime(for: "Change Snake on another computer") }
        defer { time?.end() }
        return await saves.save(prepared(new))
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
    /// `base` is the configuration its editor started from.
    /// `onSaved` runs once the core took the change. `notSaved` runs
    /// when it was undone: `refused` is true when the core refused this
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
                self?.say(tr("Could Not Save"), undone + why.sentence + SaveLine.alsoUndone(later), draft: draft, base: base)
            case .unknown(let why, let later):
                notSaved?(true)
                self?.say(tr("Could Not Save"), tr("\(what ?? tr("That change")) may not have worked. ") + why.sentence + SaveLine.alsoUndone(later), draft: draft, base: base)
            case .undone:
                notSaved?(false)
                // The refusal before it already said so; an editor's
                // draft gets its own alert, so it can be opened again.
                guard draft != nil else { return }
                self?.say(tr("Could Not Save"), undone + SaveQueue<ClientConfig, HelperStatus>.undoneWithEarlier, draft: draft, base: base)
            }
        }
        if computer != nil { finishInBackground(saves.last) }
    }

    /// The changes on screen that the core has not answered yet, and
    /// their order (see SaveQueue). While any waits, the regular reading
    /// leaves the shown state alone.
    @ObservationIgnored private lazy var saves = SaveQueue<ClientConfig, HelperStatus>(
        shown: { [weak self] in self?.config ?? ClientConfig() },
        show: { [weak self] in self?.config = $0 },
        send: { [weak self, helper = self.helper] in
            // Saves go out one at a time, so one mark is enough.
            self?.saveSent = self?.statusLine.mark
            self?.saveAnswer = nil
            let c = self?.based($0) ?? $0
            let s = try await helper.setConfig(c)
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
            if self?.config.useExits == true || self?.config.asksAboutHolds == true { self?.haveConfig = false }
            // Profile names in spoken Shortcuts phrases.
            if self?.computer == nil { SnakeShortcuts.updateAppShortcutParameters() }
        },
        saved: { [helper = self.helper] in
            var c = try await helper.config()
            // Another computer's may still be of an older version.
            c.moveOldRouter()
            c.movePoliciesToRouters()
            c.adoptProfileSwitches()
            return c
        },
        // The next reading takes the configuration from the core again.
        unsure: { [weak self] in self?.haveConfig = false },
        explain: { [weak self] in self?.reason($0) ?? $0.localizedDescription },
        holds: { [weak self] has, sent in
            guard let self, has.holds(sent) else { return false }
            self.revisions.saved(from: self.based(sent).revision, made: has.revision)
            return true
        })

    /// Which settings this app's saves made (see Revisions).
    @ObservationIgnored private var revisions = Revisions()

    /// A configuration to save, with the revision it is saved on: the
    /// tunnel extension changes this device's own for a Focus, and what it
    /// changed must not be undone by older settings.
    private func based(_ c: ClientConfig) -> ClientConfig {
        var c = c
        // The core in the app, for while the VPN is off, has no revisions.
        let none = computer == nil && vpn.liveSession == nil
        c.revision = none ? nil : revisions.newest(c.revision)
        return c
    }

    /// Changes the computer has not answered yet.
    var waiting: Bool { saves.waiting > 0 || acting > 0 }
    @ObservationIgnored private var acting = 0

    /// Runs a core action after showing its expected result; on failure
    /// the previous state comes back with the reason.
    private func optimistic(_ expected: @escaping (inout HelperStatus) -> Void, title: String,
                            _ call: @escaping () async throws -> HelperStatus) {
        let mark = statusLine.begin(expected)
        let previous = computer == nil ? nil : lastAction
        acting += 1
        let task = Task {
            defer { acting -= 1 }
            await previous?.value
            do {
                let s = try await call()
                statusLine.took(mark, s)
            } catch {
                statusLine.refused(mark)
                say(title, reason(error))
            }
        }
        if computer != nil {
            lastAction = task
            finishInBackground(task)
        }
    }

    /// A call about a followed router (SnakeKit Follow.swift). It can change
    /// the settings at the core, so it takes its turn between the saves.
    func follow(_ expected: @escaping (inout HelperStatus) -> Void, _ change: ((inout ClientConfig) -> Void)?,
                _ call: @escaping @Sendable () async throws -> HelperStatus) async -> String? {
        await runFollow(expected, change, call).complaint
    }

    private func runFollow(_ expected: @escaping (inout HelperStatus) -> Void, _ change: ((inout ClientConfig) -> Void)?,
                           _ call: @escaping @Sendable () async throws -> HelperStatus) async -> SaveQueue<ClientConfig, HelperStatus>.RunEnd {
        // An edit is made at a router: also on this device it takes a moment.
        let time = BackgroundTime(for: "Change Snake on another computer")
        defer { time.end() }
        let mark = statusLine.begin(expected)
        var said: HelperStatus?
        let end = await saves.run(change) { _ in said = try await call() }
        if let said { statusLine.took(mark, said) } else { statusLine.refused(mark) }
        if case .made(let note?) = end { say(tr("Saved, with a Problem"), note.sentence) }
        Task {
            if computer == nil { await refresh() } else { await refresh(there: .settings) }
        }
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
                text = tr("\(what) may not have worked. ") + why.sentence + SaveLine.alsoUndone(later)
            } else if let why = end.complaint {
                text = tr("\(what) was undone. ") + why.sentence
            } else { return }
            say(tr("Could Not Save"), text, draft: .policy(p, isNew: false), base: opened?.withOwn(of: p.id, from: config))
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
        apply(c, what: on ? tr("Switching on “\(policy.name)”") : tr("Switching off “\(policy.name)”"))
    }

    /// Switches profile at once (nil: automatically, by router); the
    /// policy switches follow at once too. Refused: both come back, with
    /// the reason.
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
                  // The core's state came with the save's answer.
                  guard let self else { return }
                  if let s = self.saveAnswer { self.statusLine.took(mark, s) } else { self.statusLine.dropped(mark) }
              },
              notSaved: { [weak self] _ in
                  // Not switched (refused, or undone with a change
                  // before it): the guess goes off the screen, and the
                  // core is read.
                  self?.statusLine.refused(mark)
              })
    }

    func checkHome() {
        Task {
            do {
                _ = try await answer { try await helper.checkHome() }
            } catch {
                alert = reason(error)
            }
        }
    }

    /// Pauses routing (0 minutes: until resumed): everything goes out
    /// directly, kill switches included; tunnels stay connected.
    func pause(minutes: Int) {
        newPause()
        let until = minutes > 0 ? Date().addingTimeInterval(Double(minutes) * 60) : nil
        optimistic({ $0.paused = PauseStatus(until: until) }, title: tr("Could Not Pause")) { [helper] in
            try await helper.pause(minutes: minutes)
        }
    }

    func resume() {
        optimistic({ $0.paused = nil }, title: tr("Could Not Resume")) { [helper] in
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
        }, title: tr("Could Not Restart the Tunnel")) { [helper] in
            try await helper.restartTunnel(id: id)
        }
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
                say(tr("Could Not Check the Tunnel"), reason(error))
            }
            checking.remove(id)
        }
    }

    /// The line of a tunnel's row about its health.
    func healthText(_ t: TunnelStatus) -> String? {
        checking.contains(t.id) ? tr("Checking…") : t.healthText
    }

    /// Whether a tunnel can be restarted now: Snake is on and a policy
    /// uses the tunnel, so it runs.
    func canRestart(_ id: String) -> Bool {
        routing && status?.tunnels.contains { $0.id == id && $0.running } == true
    }

    /// The VPN is on (in the demo: always). Right after the switch is
    /// flipped, what the person asked for, until the system agrees or
    /// refuses.
    var routing: Bool {
        if computer != nil { return status.map { $0.stopped != true } ?? false }
        return demo || (line.wish ?? vpn.isOn)
    }

    /// The switch shows the wish at once. Flipped again while the
    /// system is still changing, only the wish changes: the change under
    /// way goes on to the last one, so quick flips end where the switch
    /// was left.
    func setRouting(_ on: Bool) {
        guard !demo else { return }
        let begins = line.flip(on)
        // Off ends a pause: its countdown goes away with the switch.
        if !on { followPause() }
        guard begins else { return }
        Task {
            defer { if !routing { alerts.seen() } }
            if case .refused(let on, let why) = await line.follow() {
                say(on ? tr("Could Not Turn On Snake") : tr("Could Not Turn Off Snake"), why)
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
        statusLine.wiped()
        records = []
        recordsRead = false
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
                if let problem = result.problem { say(tr("Could Not Restart Snake"), problem) }
                if case .refused(let on, let why) = result.after {
                    say(on ? tr("Could Not Turn On Snake") : tr("Could Not Turn Off Snake"), why)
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


/// An alert, and the draft a refused save came from.
struct Notice: Identifiable {
    let id = UUID()
    let title: String
    let text: String
    var draft: EditDraft?
    /// What its editor started from.
    var base: ClientConfig?
    /// The computer it is about.
    var there: AppModel?
    /// Asks whether to turn Snake off, instead of telling something.
    var asksOff = false
}

/// What an editor held when its save was refused.
enum EditDraft {
    case policy(Policy, isNew: Bool, way: PolicyExits? = nil, before: Int? = nil, version: RulesVersion? = nil)
    /// A folder's settings, under the folder's name before the edit.
    case folder(String, Folder)
    case tunnel(Tunnel)
    case profile(Profile, isNew: Bool, isDefault: Bool)
    case router(RouterLink)
    /// The server settings of a computer this device manages.
    case server(ComputerModel, ServerSettings)
    case list(RuleListDraft)
    case mitmList(MITMListDraft)
    case exit(ExitDraft)
    case `extension`(ExtensionDraft)

    @MainActor var tab: AppTab {
        switch self {
        case .policy, .folder, .profile, .list, .mitmList, .extension: return .policies
        case .tunnel, .exit: return .tunnels
        case .server: return .devices // of another computer
        case .router: return .devices
        }
    }
}

/// A request to open an editor again; RootView shows it in a sheet.
struct Reopen: Identifiable, Equatable {
    let id = UUID()
    let draft: EditDraft
    var there: AppModel?

    static func == (a: Reopen, b: Reopen) -> Bool { a.id == b.id }
}

extension String {
    /// The core writes its reasons in lower case: as a sentence, with a
    /// capital first letter.
    var sentence: String { prefix(1).uppercased() + dropFirst() }
}

extension AppModel: FollowHost {
    var followName: String { computer?.name ?? UIDevice.current.name }
    var isElsewhere: Bool { computer != nil }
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
    func listRefused(_ why: String) { say(tr("Could Not Save"), why.sentence) }
    func followRefused(_ why: String) { say(tr("Could Not Change What Is Followed"), why.sentence) }
}

extension AppModel: ExtensionHost {
    func save(_ new: ClientConfig, extension draft: ExtensionDraft, base: ClientConfig?) {
        apply(new, what: tr("Saving the extension “\(draft.it.name)”"), draft: .extension(draft), base: base)
    }
}
