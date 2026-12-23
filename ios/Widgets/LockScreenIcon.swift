import SnakeGlance
import SwiftUI
import WidgetKit

/// A small icon for the Lock Screen that says on or off and nothing
/// else: anyone who holds the phone can read it, so no profile, policy
/// or tunnel is named. A pause shows as off, because nothing is
/// protected meanwhile.
struct LockScreenIcon: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.ariuan.snake.icon", provider: StateProvider()) { entry in
            LockScreenIconView(state: entry.state)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Snake")
        .description("Shows only whether Snake is on or off.")
        .supportedFamilies([.accessoryCircular])
    }
}

private struct LockScreenIconView: View {
    let state: Glance.State

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            switch state {
            case .on: sign("checkmark.shield.fill", Text("Snake Is On"))
            case .off, .paused: sign("shield.slash", Text("Snake Is Off"))
            case .unknown: sign("questionmark", Text("Open Snake to see its state."))
            }
        }
    }

    private func sign(_ symbol: String, _ words: Text) -> some View {
        Image(systemName: symbol)
            .font(.title2)
            .widgetAccentable()
            .accessibilityLabel(words)
    }
}
