import SwiftUI
import WidgetKit

/// The widget extension: what Snake shows outside the app.
@main
struct SnakeWidgets: WidgetBundle {
    var body: some Widget {
        StateWidget()
        LockScreenIcon()
        PauseCountdownActivity()
        SwitchControl()
        ProfileControl()
    }
}
