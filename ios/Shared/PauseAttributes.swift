import ActivityKit
import Foundation

/// What the pause countdown shows (a Live Activity). This folder is
/// compiled into the app, which starts and ends the countdown
/// (App/PauseCountdown.swift), and into the widget extension, which
/// draws it (Widgets/PauseCountdownView.swift).
struct PauseAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// When the pause ends by itself; nil: it lasts until resumed.
        var until: Date?
    }

    /// When the countdown started.
    let began: Date
}
