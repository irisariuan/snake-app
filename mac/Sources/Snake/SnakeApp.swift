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
        let m = AppModel.make()
        _model = State(initialValue: m)
        // Shortcuts actions (Intents.swift) use the same model; the
        // system may run one right after launch, so register it first.
        AppDependencyManager.shared.add(dependency: m)
    }

    var body: some Scene {
        Window("Snake", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 480)
        }
        // For the automatic pictures: SNAKE_TEST_WIDTH=<points> opens a narrower window.
        .defaultSize(width: ProcessInfo.processInfo.environment["SNAKE_TEST_WIDTH"].flatMap(Double.init) ?? 980, height: 640)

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
