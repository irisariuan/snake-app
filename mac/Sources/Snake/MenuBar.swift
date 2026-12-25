import AppKit
import SnakeKit
import SwiftUI

/// Where the choice to show the menu bar item is kept.
enum MenuBarSetting {
    static let key = "showMenuBarExtra"

    /// Shown unless the person turned it off.
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

/// The menu of the menu bar item. Apple's guidance for menu bar extras
/// is a symbol and a plain menu, not a popover, so this is a menu of
/// standard items: the state, the tunnels, the mode, the policies.
struct SnakeMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let summary = MenuSummary(status: model.status)
        Text(summary.title)
        ForEach(summary.tunnels, id: \.self) { line in
            // "Home: Connected over Mamba" gets the protocol's icon.
            if let snake = SnakeyProtocol.allCases.first(where: { line.hasSuffix(tr("Connected over \($0.name)")) }) {
                Label { Text(line) } icon: { snake.icon() }
            } else {
                Text(line)
            }
        }
        if let running = model.status?.tunnels, !running.isEmpty, model.status?.stopped != true {
            Menu("Restart Tunnel") {
                ForEach(running) { t in
                    Button(t.label) { model.restartTunnel(t.id) }
                }
            }
        }
        Divider()
        if model.status?.stopped == true {
            // Stopped by the Turn Off Snake shortcut (Intents.swift).
            Button("Turn On") { model.turnOn() }
        } else if model.status?.paused != nil {
            Button("Resume") { model.resume() }
        } else {
            Menu("Pause") {
                PauseChoices()
            }
            .disabled(model.status == nil || model.status?.stopped == true)
        }
        Divider()
        Picker("This Mac Works", selection: mode) {
            Text("Alone").tag(Mode.isolated)
            Text("With My Router").tag(Mode.connected)
        }
        .disabled(model.status == nil)
        Menu("Policies") {
            if model.config.policies.isEmpty {
                Text("No Policies")
            }
            ForEach(model.config.policies) { policy in
                Toggle(policy.name, isOn: Binding(
                    get: { model.config.isOn(policy.id, in: model.shownProfile) },
                    set: { model.setPolicy(policy.id, enabled: $0) }))
            }
        }
        .disabled(model.status == nil)
        Divider()
        Button("Open Snake") {
            // Back in the Dock first: the window of an app that is not
            // there cannot come to the front like a normal one.
            DockPresence.show()
            openWindow(id: "main")
            NSApp.activate()
        }
        Button("Restart Snake") { AppDelegate.restart() }
        Button("Quit Snake") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var mode: Binding<String> {
        Binding(
            get: { model.config.mode == Mode.connected ? Mode.connected : Mode.isolated },
            set: { model.setMode($0) })
    }
}

/// The app's settings window: whether the menu bar item is shown, HTTPS
/// interception, sync and notifications.
/// Apple's guidance is to let people decide that in the settings.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(MenuBarSetting.key) private var showMenuBarExtra = true
    @AppStorage(QuitSetting.key) private var askBeforeQuitting = true
    @State private var interception = InterceptionState()

    var body: some View {
        Form {
            Section {
                Toggle("Show Snake in the Menu Bar", isOn: $showMenuBarExtra)
            } footer: {
                Text("With the menu bar item shown, closing the window takes Snake out of the Dock and leaves it in the menu bar. Without it, closing the window quits Snake. Quitting Snake stops routing until Snake is opened again.")
            }
            Section {
                Toggle("Ask Before Quitting", isOn: $askBeforeQuitting)
            }
            InterceptionSettings(state: interception)
            if let sync = model.sync { PolicySyncSections(sync: sync, config: model.config) { model.apply($0) } }
            if let notifier = ProblemNotifier.shared {
                ProblemSettings(notifier: notifier)
            }
            UpdateSettings()
        }
        .formStyle(.grouped)
        // It scrolls: with everything in it, it is taller than some screens.
        .frame(width: 480, height: 620)
        .showsNotices(inSettings: true)
        .followsInterception(interception, model.helper, here: !model.demo, when: model.status?.knows("mitm") == true)
    }
}

/// Whether Snake notifies about problems.
struct ProblemSettings: View {
    @Environment(AppModel.self) private var model
    let notifier: ProblemNotifier
    @AppStorage(ProblemNotifier.key) private var on = true

    var body: some View {
        Section {
            Toggle("Notify About Problems", isOn: $on)
                .onChange(of: on) {
                    if on { Task { await notifier.permission.ask() } } else { notifier.stop() }
                }
            if on, notifier.permission.state == .denied {
                Label("macOS does not let Snake notify you. Allow it in System Settings > Notifications.", systemImage: "bell.slash")
                    .foregroundStyle(.secondary)
            }
            if on, let status = model.status, !status.knows("problems") {
                Text("The helper that runs is older and does not say when a tunnel has a problem. Update it on the Helper page.")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text("When a tunnel stays down, when traffic goes out directly or is blocked because of that, and when Snake stops by itself. Notifications name no tunnels, sites or addresses.")
        }
        .task { await notifier.permission.read() }
        // Back from System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await notifier.permission.read() }
        }
    }
}

/// Where the choice to be asked before quitting is kept.
enum QuitSetting {
    static let key = "askBeforeQuitting"

    static var asks: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

/// Whether the app shows in the Dock. While it has a window it is a
/// regular app; with only its menu bar item left it is an accessory:
/// "doesn't appear in the Dock and doesn't have a menu bar, but it may
/// be activated programmatically" (NSApplication.ActivationPolicy).
@MainActor
enum DockPresence {
    static func show() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
    }

    /// Leaves the Dock when no window is left and the menu bar item is there.
    static func hideIfWindowless(except closing: NSWindow? = nil) {
        guard MenuBarSetting.isOn else { return }
        let left = NSApp.windows.contains { $0 !== closing && $0.isVisible && $0.styleMask.contains(.titled) }
        if !left && NSApp.activationPolicy() == .regular { NSApp.setActivationPolicy(.accessory) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set when the app quits because its last window closed (menu bar
    /// item off): that was the person's own choice, so no question.
    private var quitsWithWindow = false

    /// Set while Restart runs, from the first click to this copy's end
    /// (or to a launch that failed).
    @MainActor private static var restarting = false

    /// Set when Restart has launched the new copy and quits this one:
    /// without the question and without stopping routing (the helper
    /// restarted by itself). Until then a quit is held off: the restart
    /// ends the app itself in a moment, and a quit in between would
    /// skip the restart's steps and its own.
    @MainActor private static var restartQuits = false

    /// Given to the new copy of a restart.
    static let restartedArgument = "-snakeRestarted"

    /// What the new copy says after a restart in which the helper did not restart.
    static let restartNoteKey = "restartNote"

    /// Restart: the helper first, then the app.
    ///
    /// The helper is asked to end (POST /v1/restart); launchd starts it
    /// again, as its job is KeepAlive. Routing and tunnels are down for
    /// that moment. A helper that is not running or too old to know the
    /// call does not stop the app's restart: the new copy says why.
    ///
    /// The app launches a new copy of itself, then quits. "When the
    /// value of this property is true, the system always launches a new
    /// version of the app, even if an existing copy is already running"
    /// (NSWorkspace.OpenConfiguration.createsNewApplicationInstance).
    /// If the launch fails, this copy stays open and says why.
    @MainActor static func restart() {
        guard !restarting, mayLoseProfile(then: tr("Restart Anyway")) else { return }
        restarting = true
        Task { @MainActor in
            // A change of the last moment goes to the helper before it
            // restarts, in its turn: the saves in line would meet a
            // helper that is gone.
            // A sheet's complaint from here on is kept for the alert
            // below too: the sheet closes with the window.
            AppModel.current?.beginClosing()
            if let model = AppModel.current {
                // With what the window has not told yet: it is about to close.
                tellNotSaved((await model.saveWaiting()).adding(model.untold()), then: tr("Restart"))
            }
            if let model = AppModel.current, !model.demo {
                do {
                    try await model.helper.restartHelper()
                } catch HelperError.notRunning {
                    // Nothing to restart; the new copy shows the Helper page's state.
                } catch {
                    UserDefaults.standard.set(tr("Snake restarted, but its helper did not. ") + error.localizedDescription,
                                              forKey: restartNoteKey)
                }
            }
            // A refusal that came during the alert or the helper's restart.
            if let words = AppModel.current?.untold() { tellNotSaved(.told(words), then: tr("Restart")) }
            // The new copy is the new version.
            if let words = AppUpdater.shared?.install() {
                let note = UserDefaults.standard.string(forKey: restartNoteKey)
                UserDefaults.standard.set([note, words].compactMap(\.self).joined(separator: "\n"), forKey: restartNoteKey)
            }
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            // Not inherited by itself: "The default value of this property
            // is an empty dictionary" (OpenConfiguration.environment).
            // Carries SNAKE_DEMO and the other test settings over.
            config.environment = ProcessInfo.processInfo.environment
            // Tells the new copy it comes from a restart (the restart
            // check then does not restart it again).
            config.arguments = [restartedArgument]
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
                DispatchQueue.main.async {
                    if let error {
                        restarting = false
                        // The window is still there (the restart closes nothing before the launch).
                        AppModel.current?.stayOpen(windowGone: false)
                        UserDefaults.standard.removeObject(forKey: restartNoteKey)
                        AppModel.current?.alert = tr("Could not restart Snake. ") + error.localizedDescription
                        return
                    }
                    restartQuits = true
                    NSApp.terminate(nil)
                }
            }
        }
    }

    /// With the menu bar item shown, closing the window leaves the app
    /// running there. Without it the app quits with its window, as an
    /// app with a single window does.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        quitsWithWindow = !MenuBarSetting.isOn
        return quitsWithWindow
    }

    /// "Called after the application's Quit menu item has been selected,
    /// or after the terminate(_:) method has been called" (Apple).
    /// Quitting Snake stops routing, so it asks first, unless the person
    /// turned the question off. A log out, restart or shut down neither
    /// asks nor stops routing: the Mac keeps its routing (and its kill
    /// switches) when it starts again.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if AppDelegate.restartQuits { return .terminateNow }
        if AppDelegate.systemIsQuitting {
            // A change of the last moment is still saved; a log out is
            // not held up with an alert when the helper refuses it.
            _ = AppModel.current?.saveShownAndWait()
            return .terminateNow
        }
        // Restart is asked for and quits the app itself in a moment.
        if AppDelegate.restarting { return .terminateCancel }
        // For this quit only: it can be called off below.
        let withWindow = quitsWithWindow
        quitsWithWindow = false
        guard AppDelegate.mayLoseProfile(then: tr("Quit Anyway")) else { return .terminateCancel }
        let asks = !withWindow && QuitSetting.asks
        // A sheet's complaint that comes while the question is open is
        // kept for the alert below: the sheet closes with the window.
        if asks { AppModel.current?.beginClosing() }
        let answer: QuitAnswer = asks ? askToQuit() : .quit
        switch answer {
        case .quit:
            // Waits here, at most five seconds each, rather than
            // returning terminateLater: a quit that comes from a block
            // on the main queue would never see a main-actor task run.
            // First the change made a moment ago (the Default page
            // saves 0.8 s after an edit), which was lost without a word;
            // with it what the window has not told yet (a refusal that
            // came while the question was open, or an alert that waits
            // for a window that was closed).
            if let model = AppModel.current {
                AppDelegate.tellNotSaved(model.saveShownAndWait().adding(model.untold()), then: tr("Quit"))
                // A refusal that came while that alert was open.
                if let words = model.untold() { AppDelegate.tellNotSaved(.told(words), then: tr("Quit")) }
            }
            AppModel.current?.stopRoutingAndWait()
            AppModel.current?.widgets?.end()
            return .terminateNow
        case .close:
            closeToBackground()
            // The sheets went with the window: their complaints wait as alerts.
            if asks { AppModel.current?.stayOpen(windowGone: true) }
            return .terminateCancel
        case .cancel:
            if asks {
                let windowShown = NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
                AppModel.current?.stayOpen(windowGone: !windowShown)
            }
            DockPresence.hideIfWindowless()
            return .terminateCancel
        }
    }

    /// A downloaded update waits for the app to end. If it cannot be put in
    /// place, the next start says so and downloads it again.
    func applicationWillTerminate(_ notification: Notification) {
        guard let updater = AppUpdater.shared else { return }
        // After a restart the new copy runs already: its files stay.
        if !AppDelegate.restartQuits, let words = updater.install() {
            UserDefaults.standard.set(words, forKey: AppDelegate.restartNoteKey)
        }
        updater.abandon()
    }

    enum QuitAnswer { case quit, close, cancel }

    /// The change made just before a quit or restart did not get the
    /// helper's yes: says so before the app is gone. After a refusal
    /// the helper keeps the settings it had.
    @MainActor private static func tellNotSaved(_ save: QuitSave, then button: String) {
        let title: String, text: String
        switch save {
        case .done:
            return
        case .refused(let why):
            title = tr("Your Last Change Was Not Saved")
            text = tr("The helper keeps the settings it had before that change. Its reason: ") + why
        case .unanswered:
            title = tr("Your Last Change May Not Be Saved")
            text = QuitSave.mayStillSave
        case .told(let words):
            title = tr("A Change Was Not Saved")
            text = words
        }
        DockPresence.show()
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.alertStyle = .warning
        alert.addButton(withTitle: button)
        alert.runModal()
    }

    /// A new VPN client's profile that was not saved is gone with the
    /// app: asks first. True when there is none, or it may go; else the
    /// Server page is shown, which opens the profile's sheet again.
    @MainActor private static func mayLoseProfile(then button: String) -> Bool {
        (AppModel.current?.profileHolders ?? []).allSatisfy { mayLoseProfile(of: $0, then: button) }
    }

    @MainActor private static func mayLoseProfile(of holder: AppModel, then button: String) -> Bool {
        guard let client = holder.newClient else { return true }
        DockPresence.show()
        NSApp.activate()
        let alert = NSAlert()
        if let profile = client.profile {
            alert.messageText = tr("The \(client.vpn.name) Profile Is Not Saved")
            alert.informativeText = tr("“\(profile.name)” was added, and its profile exists only here. Without it you would have to remove the device and add it again. Save it on the Snake Server page\(holder.computer == nil ? "" : tr(" of \(holder.here)")) first.")
        } else {
            alert.messageText = client.vpn == .openVPN
                ? tr("An OpenVPN Device Is Still Being Added") : tr("A WireGuard Device Is Still Being Added")
            alert.informativeText = tr("Its profile comes in a moment and is given out only once. If you do not wait for it, you may have to remove the device and add it again.")
        }
        alert.addButton(withTitle: tr("Go Back"))
        alert.addButton(withTitle: button)
        if alert.runModal() == .alertSecondButtonReturn { return true }
        if let id = holder.computer?.id { AppModel.current?.show(.server, of: id) } else { AppModel.current?.page = .server }
        showWindow()
        return false
    }

    /// The window may be closed. Opening the app that already runs is
    /// what a click in the Dock does (applicationShouldHandleReopen):
    /// SwiftUI then shows its window.
    @MainActor static func showWindow() {
        if !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) {
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    @MainActor private func askToQuit() -> QuitAnswer {
        DockPresence.show()
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = tr("Quit Snake and Stop Routing?")
        alert.informativeText = tr("Quitting closes the tunnels and stops routing until you open Snake again: apps connect directly and kill switches no longer block anything. Close Window keeps routing in the background, with Snake in the menu bar.")
        alert.addButton(withTitle: tr("Quit and Stop Routing"))
        alert.addButton(withTitle: tr("Close Window"))
        alert.addButton(withTitle: tr("Cancel"))
        alert.showsSuppressionButton = true
        let answer = alert.runModal()
        if alert.suppressionButton?.state == .on, answer == .alertFirstButtonReturn {
            UserDefaults.standard.set(false, forKey: QuitSetting.key)
        }
        switch answer {
        case .alertFirstButtonReturn: return .quit
        case .alertSecondButtonReturn: return .close
        default: return .cancel
        }
    }

    /// Closes the windows and leaves the Dock; routing goes on. Without
    /// the menu bar item the app would quit with its last window, so the
    /// item is turned on: it is the way back to Snake.
    @MainActor private func closeToBackground() {
        if !MenuBarSetting.isOn {
            UserDefaults.standard.set(true, forKey: MenuBarSetting.key)
        }
        for window in NSApp.windows where window.styleMask.contains(.titled) && window.isVisible {
            window.close()
        }
        NSApp.setActivationPolicy(.accessory)
    }

    /// True when the quit comes from a log out, restart or shut down:
    /// the quit event then carries a reason ('why?').
    private static var systemIsQuitting: Bool {
        let why: UInt32 = 0x7768_793F // 'why?'
        guard let reason = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: why) else {
            return false
        }
        return reason.typeCodeValue != 0
    }

    /// Opened again from the Dock, Finder or Spotlight while only the
    /// menu bar item was left.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        DockPresence.show()
        return true
    }

    /// The system's silent notice that the policies in iCloud changed.
    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        Task { @MainActor in await AppModel.current?.sync?.sync() }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        if AppModel.current?.demo != true { ProblemNotifier.shared?.start() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let closing = note.object as? NSWindow
            MainActor.assumeIsolated { DockPresence.hideIfWindowless(except: closing) }
        }
        center.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? NSWindow, window.styleMask.contains(.titled) else { return }
            MainActor.assumeIsolated { DockPresence.show() }
        }
        // After a restart in which the helper did not restart: say why.
        if let note = UserDefaults.standard.string(forKey: AppDelegate.restartNoteKey) {
            UserDefaults.standard.removeObject(forKey: AppDelegate.restartNoteKey)
            AppModel.current?.alert = note
        }
        if AppModel.current?.demo != true {
            if let updater = AppUpdater.shared { updater.start() } else { UpdateNotice.shared.start() }
        }
        let env = ProcessInfo.processInfo.environment
        // For the automatic check of Restart: SNAKE_TEST_RESTART=1
        // restarts after three seconds (not the new copy, started with -snakeRestarted).
        if env["SNAKE_TEST_RESTART"] == "1", !CommandLine.arguments.contains(AppDelegate.restartedArgument) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { AppDelegate.restart() }
        }
        // For the automatic check of the question before quitting:
        // SNAKE_TEST_QUIT=1 asks to quit after three seconds.
        if env["SNAKE_TEST_QUIT"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { NSApp.terminate(nil) }
        }
        // For the automatic check that the app outlives its window:
        // SNAKE_TEST_CLOSE_WINDOW=1 closes the window after three seconds.
        guard env["SNAKE_TEST_CLOSE_WINDOW"] == "1" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            for window in NSApp.windows where window.styleMask.contains(.titled) {
                window.performClose(nil)
            }
        }
    }
}

/// How long to pause: the same choices in the menu bar and in the app.
struct PauseChoices: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section("Everything Goes Out Directly, Kill Switches Too") {
            Button("For 5 Minutes") { model.pause(minutes: 5) }
            Button("For 30 Minutes") { model.pause(minutes: 30) }
            Button("For 1 Hour") { model.pause(minutes: 60) }
            Button("Until I Resume") { model.pause(minutes: 0) }
        }
    }
}
