import AppIntents
import SnakeGlance
import SwiftUI
import WidgetKit

/// Whether Snake is on, with a button to pause it; the medium size also
/// has the first policies' switches and the tunnels.
struct StateWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.ariuan.snake.state", provider: StateProvider()) { entry in
            StateView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Snake")
        .description("Shows whether Snake is on, and pauses it for 5 minutes.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct StateEntry: TimelineEntry {
    let date: Date
    let state: Glance.State
    let glance: Glance?
    /// The app can be asked (WidgetHost); else only opening it helps.
    let buttons: Bool
}

/// The copy of the state, as it is this moment.
enum GlanceNow {
    /// Written in the extension's Info.plist, because its name differs
    /// between the iPhone and the Mac.
    static let group = Bundle.main.object(forInfoDictionaryKey: "SnakeAppGroup") as? String

    static func file() -> Glance? { group.flatMap(GlanceFile.init(group:))?.read() }

    static func read() -> (glance: Glance?, state: Glance.State) {
        let g = file(), now = Date.now
        return (g, g?.state(at: now, running: TunnelInterface.isUp(), checked: now) ?? .unknown)
    }
}

struct StateProvider: TimelineProvider {
    private func entry(_ g: Glance?, at date: Date, running: Bool?, checked: Date) -> StateEntry {
        StateEntry(date: date, state: g?.state(at: date, running: running, checked: checked) ?? .unknown, glance: g, buttons: g?.sample == true || WidgetHost.answers())
    }

    func placeholder(in context: Context) -> StateEntry {
        entry(.example, at: .now, running: nil, checked: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (StateEntry) -> Void) {
        if context.isPreview { return completion(placeholder(in: context)) }
        completion(entry(GlanceNow.file(), at: .now, running: TunnelInterface.isUp(), checked: .now))
    }

    /// The app and the tunnel ask for a new timeline when something
    /// changes. The look every 45 minutes is for a VPN that ended without
    /// either of them having the time to say so. When off there is little
    /// to find out, and each look counts against the day's (Apple:
    /// "typically includes from 40 to 70 refreshes").
    func getTimeline(in context: Context, completion: @escaping (Timeline<StateEntry>) -> Void) {
        let now = Date.now, g = GlanceNow.file(), running = TunnelInterface.isUp()
        let moments = [now] + (g?.changes(after: now) ?? [])
        let entries = moments.map { entry(g, at: $0, running: running, checked: now) }
        let routes = ![.off, .unknown].contains(entries[0].state)
        completion(Timeline(entries: entries, policy: .after(now + (routes ? 45 : 180) * 60)))
    }
}

private extension Glance {
    /// For the widget gallery.
    static var example: Glance {
        var g = Glance(on: true, taken: .now)
        g.sample = true
        g.profile = Named(reference: "1/Home", name: "Home")
        g.policies = [
            Switch(policy: Named(reference: "1/Work", name: "Work"), on: true),
            Switch(policy: Named(reference: "2/Streaming", name: "Streaming"), on: false),
        ]
        g.tunnels = [Tunnel(name: "Tokyo", state: .connected)]
        return g
    }
}

private struct StateView: View {
    @Environment(\.widgetFamily) private var family
    let entry: StateEntry

    var body: some View {
        if family == .systemMedium {
            HStack(alignment: .top, spacing: 14) {
                StateColumn(entry: entry).frame(maxWidth: 110, alignment: .leading)
                PolicyColumn(entry: entry)
            }
        } else {
            StateColumn(entry: entry)
        }
    }
}

/// The state, the running profile and the one button that fits it.
private struct StateColumn: View {
    let entry: StateEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(tint)
                .widgetAccentable()
                .accessibilityHidden(true)
            Group {
                switch entry.state {
                case .on: Text("Snake Is On")
                case .paused: Text("Snake Is Paused")
                case .off: Text("Snake Is Off")
                case .unknown: Text("Snake")
                }
            }
            .font(.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            detail
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                // Else the button's height leaves it one line.
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            button.controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var symbol: String {
        switch entry.state {
        case .on: "checkmark.shield.fill"
        case .paused: "pause.circle.fill"
        case .off: "shield.slash"
        case .unknown: "questionmark.circle"
        }
    }

    private var tint: Color {
        switch entry.state {
        case .on: .green
        case .paused: .orange
        case .off, .unknown: .secondary
        }
    }

    @ViewBuilder private var detail: some View {
        switch entry.state {
        case .on:
            if let p = entry.glance?.profile { Text(verbatim: p.name).privacySensitive() }
        case .paused(let until?):
            // A range that ends before it starts would crash.
            Text(timerInterval: min(entry.date, until)...until, countsDown: true)
                .monospacedDigit()
                .foregroundStyle(.orange)
        case .paused(nil):
            Text("Until Resumed")
        case .off:
            if entry.buttons { Text("Nothing is routed or blocked.") } else { Text("Open Snake to turn it on.") }
        case .unknown:
            Text("Open Snake to see its state.")
        }
    }

    @ViewBuilder private var button: some View {
        switch entry.state {
        case .on:
            Button(intent: PauseFromWidget()) { Text("Pause").frame(maxWidth: .infinity) }
                .tint(.orange)
        case .paused:
            Button(intent: ResumeFromCountdown()) { Text("Resume").frame(maxWidth: .infinity) }
                .tint(.green)
        case .off where !entry.buttons:
            EmptyView()
        case .off:
            Button(intent: TurnOnFromWidget()) { Text("Turn On").frame(maxWidth: .infinity) }
                .tint(.green)
        case .unknown:
            // A tap on the widget opens the app.
            EmptyView()
        }
    }
}

/// The first policies' switches, as many as fit, and the tunnels.
private struct PolicyColumn: View {
    let entry: StateEntry

    private var policies: [Glance.Switch] { entry.glance?.policies ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if entry.state == .unknown {
                EmptyView()
            } else if policies.isEmpty {
                Text("No policies yet.").foregroundStyle(.secondary)
            } else {
                ViewThatFits(in: .vertical) {
                    rows(3)
                    rows(2)
                    rows(1)
                }
            }
            Spacer(minLength: 0)
            tunnels
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func rows(_ count: Int) -> some View {
        VStack(spacing: 6) {
            ForEach(policies.prefix(count), id: \.policy.reference) { s in
                Toggle(isOn: s.on, intent: SwitchPolicyFromWidget(policy: s.policy.reference, on: !s.on)) {
                    Text(verbatim: s.policy.name)
                        .font(.subheadline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .privacySensitive()
                }
                .toggleStyle(DrawnSwitch(counts: entry.state == .on))
            }
        }
    }

    /// What needs the person's eye goes first.
    @ViewBuilder private var tunnels: some View {
        let all = shownTunnels
        let up = all.filter { $0.state == .connected }
        if let bad = all.first(where: { $0.state == .problem }) {
            Label { Text("“\(bad.name)” has a problem").privacySensitive() } icon: { Image(systemName: "exclamationmark.triangle.fill") }
        } else if let t = all.first(where: { $0.state == .connecting }) {
            Label { Text("“\(t.name)” is connecting").privacySensitive() } icon: { Image(systemName: "ellipsis.circle") }
        } else if up.count == 1 {
            Label { Text("“\(up[0].name)” is connected").privacySensitive() } icon: { Image(systemName: "checkmark.circle") }
        } else if up.count > 1 {
            Label { Text("\(up.count) tunnels connected") } icon: { Image(systemName: "checkmark.circle") }
        }
    }

    /// Only while Snake runs is anything known about them.
    private var shownTunnels: [Glance.Tunnel] {
        switch entry.state {
        case .on, .paused: entry.glance?.tunnels ?? []
        case .off, .unknown: []
        }
    }
}

/// A switch made of shapes. The system's own switch does not show in a
/// widget: a "no entry" sign stands in its place, as for every view that
/// widgets cannot draw.
/// https://developer.apple.com/documentation/widgetkit/swiftui-views
private struct DrawnSwitch: ToggleStyle {
    /// Green only while Snake follows the policies.
    let counts: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Spacer(minLength: 4)
            Capsule()
                .fill(configuration.isOn ? AnyShapeStyle(counts ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary)) : AnyShapeStyle(.secondary.opacity(0.35)))
                .frame(width: 34, height: 20)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).padding(2)
                }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? Text("On") : Text("Off"))
    }
}
