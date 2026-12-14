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
        LabProbe.startIfAsked()
        let m = AppModel.make()
        _model = State(initialValue: m)
        // Shortcuts actions (Intents.swift) use the same model; the
        // system may run one right after launch, so register it first.
        AppDependencyManager.shared.add(dependency: m)
    }

    var body: some Scene {
        Window("Snake", id: "main") {
            // The split view is the window's whole content, as Apple
            // describes for NavigationSplitView. The smallest window
            // size comes from the pages (PageMinimum), not from a frame
            // here: see ActivityPage for why.
            ContentView()
                .environment(model)
        }
        .defaultSize(width: 980, height: 640)

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            SnakeMenu()
                .environment(model)
        } label: {
            let summary = MenuSummary(status: model.status)
            // The snake, faint while nothing is being routed.
            Label {
                Text("Snake: \(summary.title)")
            } icon: {
                Image(nsImage: MenuGlyph.image(for: summary.state))
            }
        }

        Settings {
            SettingsView()
        }
    }
}
