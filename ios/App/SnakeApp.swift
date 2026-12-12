import SnakeMobile
import SwiftUI

@main
struct SnakeApp: App {
    @State private var model = AppModel.make()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(model.vpn)
                .task {
                    if SelfTest.wanted != nil { await SelfTest.run() }
                }
        }
    }
}
