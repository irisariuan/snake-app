import SnakeKit
import SwiftUI

@main
struct SnakeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.make()
    @AppStorage(MenuBarSetting.key) private var showMenuBarExtra = true

    var body: some Scene {
        Window("Snake", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 480)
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
                Image(nsImage: MenuGlyph.image(dimmed: summary.symbol != MenuSummary.routingSymbol))
            }
        }

        Settings {
            SettingsView()
        }
    }
}
