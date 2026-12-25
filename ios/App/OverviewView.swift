import SnakeMobile
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(VPNController.self) private var vpn
    @State private var path: ShownPath?
    @State private var showComputers = false
    @State private var showDiagnostics = false
    @State private var shownForTest = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { model.routing }, set: { model.setRouting($0) })) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Snake")
                            Text(stateLine)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: Self.stateSymbol(state))
                            .foregroundStyle(Self.color(state))
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                if model.routing, let paused = model.status?.paused {
                    LabeledContent {
                        Button("Resume") { model.resume() }
                            .buttonStyle(.borderedProminent)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(paused.text)
                                Text("Everything goes out directly, kill switches too.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
                        }
                    }
                }
                if let problem = vpn.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
            } footer: {
                Text(model.routing
                    ? tr("This \(deviceName)'s traffic follows your policies. Everything no policy covers goes out directly.")
                    : tr("Off: nothing is routed and no policy applies, kill switches included."))
            }

            if let s = model.status {
                Section("Snake Client") {
                    LabeledContent("This \(deviceName) Works", value: s.modeText)
                }
                Section("Tunnels") {
                    if s.tunnels.isEmpty {
                        Text("No tunnels yet. Import one on the Tunnels tab.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(s.tunnels) { t in
                        LabeledContent {
                            let state = model.routing ? t.shortState : tr("Off")
                            HStack(spacing: 4) {
                                // "Connected over Mamba": the protocol's icon in front.
                                if let snake = t.protocol.flatMap({ SnakeyProtocol(name: $0) }), state == tr("Connected over \(t.protocol ?? "")") {
                                    snake.icon(size: 14)
                                }
                                Text(state)
                            }
                        } label: {
                            Label(t.label, systemImage: symbol(t))
                            if model.routing, let health = model.healthText(t) { Text(health) }
                        }
                        .contextMenu {
                            Button("Restart", systemImage: "arrow.clockwise") { model.restartTunnel(t.id) }
                                .disabled(!model.canRestart(t.id))
                            Button("Check Now", systemImage: "stethoscope") { model.checkTunnel(t.id) }
                                .disabled(!model.canRestart(t.id))
                            Button("Show Path", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { path = ShownPath(tunnel: t.id, name: t.label) }
                                .disabled(!model.canRestart(t.id))
                        }
                    }
                }
                Section("Since Snake Was Switched On") {
                    LabeledContent("Sent Directly", value: s.stats.direct.formatted())
                    LabeledContent("Through a Tunnel", value: s.stats.tunnel.formatted())
                    LabeledContent("Blocked", value: s.stats.blocked.formatted())
                    LabeledContent("Failed", value: s.stats.failed.formatted())
                    LabeledContent("Name Lookups", value: s.stats.dns.formatted())
                }
                if !s.unsupported.isEmpty {
                    Section("Rules Not Applied") {
                        ForEach(s.unsupported, id: \.self) { Text(said($0)).font(.callout.monospaced()) }
                    }
                }
            } else {
                Section { CoreMissing() }
            }
        }
        .animation(.default, value: model.status?.paused != nil)
        .navigationTitle("Snake")
        .sheet(item: $path) { model.pathSheet($0) }
        .navigationDestination(isPresented: $showComputers) { ComputersView() }
        .navigationDestination(isPresented: $showDiagnostics) { DiagnosticsView() }
        .toolbar {
            // Pages that are no settings, and have no tab of their own.
            ToolbarItem(placement: .topBarLeading) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Computers", systemImage: "desktopcomputer") { showComputers = true }
                    Button("Diagnostics", systemImage: "stethoscope") { showDiagnostics = true }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                if model.status?.paused != nil {
                    Button("Resume", systemImage: "play.fill") { model.resume() }
                } else {
                    Menu("Pause", systemImage: "pause") {
                        Section("Everything Goes Out Directly, Kill Switches Too") {
                            Button("For 5 Minutes") { model.pause(minutes: 5) }
                            Button("For 30 Minutes") { model.pause(minutes: 30) }
                            Button("For 1 Hour") { model.pause(minutes: 60) }
                            Button("Until I Resume") { model.pause(minutes: 0) }
                        }
                    }
                    .disabled(!model.routing || model.status == nil)
                }
            }
        }
        .task {
            // SNAKE_OPEN=paused pauses the sample data, diagnostics and
            // computers… open those pages (for pictures).
            guard !shownForTest, let open = ProcessInfo.processInfo.environment["SNAKE_OPEN"],
                  open == "paused" || open == "diagnostics" || open.hasPrefix("computers") else { return }
            shownForTest = true
            try? await Task.sleep(for: .seconds(1.5))
            switch open {
            case "paused": model.pause(minutes: 30)
            case "diagnostics": showDiagnostics = true
            default: showComputers = true
            }
        }
    }

    /// The same states as the Mac's menu bar icon (SnakeKit MenuSummary).
    private var state: MenuSummary.State {
        guard model.routing else { return .off }
        guard let s = model.status else { return .noHelper }
        return MenuSummary(status: s).state
    }

    private var stateLine: String {
        let words: String
        switch state {
        case .routing: words = tr("On")
        case .atHome: words = tr("On, the Router Routes at Home")
        case .connecting: words = tr("On, Connecting a Tunnel")
        case .trouble: words = tr("On, a Tunnel Has a Problem")
        case .paused: words = tr("Paused")
        case .off, .noHelper: words = model.demo ? tr("Off") : vpn.statusText
        }
        return model.demo ? words + tr(" (Sample Data)") : words
    }

    static func stateSymbol(_ state: MenuSummary.State) -> String {
        switch state {
        case .routing: return "checkmark.shield.fill"
        case .atHome: return "house.fill"
        case .connecting: return "arrow.triangle.2.circlepath"
        case .trouble: return "exclamationmark.shield.fill"
        case .paused: return "pause.circle.fill"
        case .off, .noHelper: return "shield.slash"
        }
    }

    /// Dimmed while nothing of this device is routed, as on the Mac.
    static func color(_ state: MenuSummary.State) -> Color {
        if state.dimmed { return .secondary }
        switch state {
        case .connecting, .trouble: return .orange
        default: return .green
        }
    }

    private func symbol(_ t: TunnelStatus) -> String {
        guard model.routing else { return "lock.open" }
        if t.isRestarting { return "arrow.clockwise" }
        if let e = t.error, !e.isEmpty { return "exclamationmark.triangle" }
        return t.running ? "lock.fill" : "lock.open"
    }
}

/// "iPhone" or "iPad".
@MainActor var deviceName: String {
    UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
}
