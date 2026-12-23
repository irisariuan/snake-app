import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// The countdown while Snake is paused, on the Lock Screen and in the
/// Dynamic Island.
///
/// The system counts down by itself. At the pause's end (the content's
/// staleDate) it draws the view again with isStale, also while the app
/// does not run: the view then says that the time is up, and does not
/// say what Snake does now, which it cannot know.
/// https://developer.apple.com/documentation/activitykit/activitycontent/staledate
struct PauseCountdownActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PauseAttributes.self) { context in
            HStack(spacing: 12) {
                PauseSymbol(over: context.isStale)
                    .font(.title)
                PauseWords(until: context.state.until, over: context.isStale)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 6) {
                    if !context.isStale {
                        if let until = context.state.until {
                            Countdown(from: context.attributes.began, until: until)
                                .font(.title2.weight(.semibold))
                                .frame(maxWidth: 96, alignment: .trailing)
                        }
                        ResumeButton()
                    }
                }
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PauseSymbol(over: context.isStale)
                        .font(.title2)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale, let until = context.state.until {
                        Countdown(from: context.attributes.began, until: until)
                            .font(.title2.weight(.semibold))
                            .frame(maxWidth: 96, alignment: .trailing)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        PauseWords(until: context.state.until, over: context.isStale)
                        Spacer(minLength: 8)
                        if !context.isStale { ResumeButton() }
                    }
                }
            } compactLeading: {
                PauseSymbol(over: context.isStale)
            } compactTrailing: {
                if !context.isStale, let until = context.state.until {
                    Countdown(from: context.attributes.began, until: until)
                        .frame(maxWidth: 48)
                } else {
                    Text("Snake")
                }
            } minimal: {
                PauseSymbol(over: context.isStale)
            }
            .keylineTint(.orange)
        }
    }
}

private struct PauseSymbol: View {
    let over: Bool

    var body: some View {
        Image(systemName: over ? "clock.badge.questionmark" : "pause.circle.fill")
            .foregroundStyle(over ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
            .accessibilityLabel(over ? Text("The Pause Is Over") : Text("Snake Is Paused"))
    }
}

private struct PauseWords: View {
    let until: Date?
    let over: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if over {
                // Without an end time only the system's limit of eight
                // hours ran out, not the pause.
                if until == nil { Text("Snake Was Paused") } else { Text("The Pause Is Over") }
                Text("Open Snake to see its state.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Snake Is Paused")
                Group {
                    if until == nil { Text("Traffic goes out directly until you resume.") } else { Text("Traffic goes out directly.") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .font(.headline)
    }
}

/// "4:32", counted by the system.
private struct Countdown: View {
    let from: Date
    let until: Date

    var body: some View {
        // A range that ends before it starts would crash.
        Text(timerInterval: min(from, until)...until, countsDown: true)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .foregroundStyle(.orange)
    }
}

private struct ResumeButton: View {
    var body: some View {
        Button(intent: ResumeFromCountdown()) { Text("Resume") }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
    }
}
