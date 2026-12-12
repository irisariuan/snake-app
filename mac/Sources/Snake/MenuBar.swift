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

    var body: some View {
        Form {
            Section {
                Toggle("Show Snake in the Menu Bar", isOn: $showMenuBarExtra)
            } footer: {
                Text("With the menu bar item shown, Snake keeps running when its window is closed. The helper routes traffic either way.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// With the menu bar item shown, closing the window leaves the app
    /// running there. Without it the app quits with its window, as an
    /// app with a single window does.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !MenuBarSetting.isOn
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // For the automatic check that the app outlives its window:
        // SNAKE_TEST_CLOSE_WINDOW=1 closes the window after three seconds.
        guard ProcessInfo.processInfo.environment["SNAKE_TEST_CLOSE_WINDOW"] == "1" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            for window in NSApp.windows where window.styleMask.contains(.titled) {
                window.performClose(nil)
            }
        }
    }
}
