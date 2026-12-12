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
            Text(line)
        }
        Divider()
        Picker("This Mac Works", selection: mode) {
            Text("Alone (Isolated)").tag(Mode.isolated)
            Text("With My Router (Connected)").tag(Mode.connected)
        }
        .disabled(model.status == nil)
        Menu("Policies") {
            if model.config.policies.isEmpty {
                Text("No Policies")
            }
            ForEach(model.config.policies) { policy in
                Toggle(policy.name, isOn: Binding(
                    get: { policy.enabled },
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
        Button("Quit Snake") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var mode: Binding<String> {
        Binding(
            get: { model.config.mode == Mode.connected ? Mode.connected : Mode.isolated },
            set: { model.setMode($0) })
    }
}

/// The app's settings window: whether the menu bar item is shown.
/// Apple's guidance is to let people decide that in the settings.
struct SettingsView: View {
    @AppStorage(MenuBarSetting.key) private var showMenuBarExtra = true
    @AppStorage(QuitSetting.key) private var askBeforeQuitting = true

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
        }
        .formStyle(.grouped)
        .frame(width: 440)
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
        if AppDelegate.systemIsQuitting { return .terminateNow }
        if quitsWithWindow || !QuitSetting.asks || askToQuit() {
            // "Return terminateLater … call reply(toApplicationShouldTerminate:)" (Apple).
            Task { @MainActor in
                await AppModel.current?.stopRouting()
                NSApp.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        DockPresence.hideIfWindowless()
        return .terminateCancel
    }

    @MainActor private func askToQuit() -> Bool {
        DockPresence.show()
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Quit Snake and Stop Routing?"
        alert.informativeText = MenuBarSetting.isOn
            ? "The helper closes the tunnels and stops routing until you open Snake again: apps connect directly and kill switches no longer block anything. To keep routing in the background, close the window instead."
            : "The helper closes the tunnels and stops routing until you open Snake again: apps connect directly and kill switches no longer block anything. To keep routing in the background, turn on the menu bar item in Settings and close the window instead."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        let answer = alert.runModal()
        if alert.suppressionButton?.state == .on {
            UserDefaults.standard.set(false, forKey: QuitSetting.key)
        }
        return answer == .alertFirstButtonReturn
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
        let env = ProcessInfo.processInfo.environment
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
