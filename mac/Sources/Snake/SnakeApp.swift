import AppIntents
import SnakeKit
import SwiftUI

@main
struct SnakeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel
    @AppStorage(MenuBarSetting.key) private var showMenuBarExtra = true

    init() {
        if let path = ProcessInfo.processInfo.environment["SNAKE_TEST_GLYPHS"] {
            MenuGlyph.writeSheet(to: path)
            exit(0)
        }
        if let path = ProcessInfo.processInfo.environment["SNAKE_TEST_PROTOCOLS"] {
            ProtocolSheet.write(to: path)
            exit(0)
        }
        if let path = ProcessInfo.processInfo.environment["SNAKE_TEST_PAIRING"] {
            PairingSheetPicture.write(to: path)
            exit(0)
        }
        let m = AppModel.make()
        _model = State(initialValue: m)
        // Shortcuts actions (Intents.swift) use the same model; the
        // system may run one right after launch, so register it first.
        AppDependencyManager.shared.add(dependency: m)
        let focus = FocusWatch(model: m)
        AppDependencyManager.shared.add(dependency: focus)
        if !m.demo { Task { await focus.run() } }
    }

    var body: some Scene {
        Window("Snake", id: "main") {
            // On macOS 27 the split view is the window's whole content
            // and the smallest window size comes from the pages, not
            // from a frame here: see PageMinimum.
            ContentView()
                .environment(model)
                .tellsIfSeen()
                .windowMinimum()
        }
        .defaultSize(width: 980, height: 640)
        .commands {
            CommandGroup(after: .appInfo) { CheckForUpdatesButton() }
            // In the app menu, just above Quit Snake.
            CommandGroup(before: .appTermination) {
                Button("Restart Snake") { AppDelegate.restart() }
            }
        }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            SnakeMenu()
                .environment(model)
        } label: {
            let summary = model.menu
            // The snake, faint while nothing is being routed.
            Label {
                Text("Snake: \(summary.title)")
            } icon: {
                Image(nsImage: MenuGlyph.image(for: summary.state))
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .tellsIfSeen()
        }
    }
}
