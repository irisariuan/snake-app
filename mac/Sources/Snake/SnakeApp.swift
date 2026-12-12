import SnakeKit
import SwiftUI

@main
struct SnakeApp: App {
    @State private var model = AppModel.make()

    var body: some Scene {
        Window("Snake", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 480)
        }
        .defaultSize(width: 980, height: 640)
    }
}
