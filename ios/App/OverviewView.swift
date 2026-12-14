import SnakeMobile
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(VPNController.self) private var vpn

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
                        Image(systemName: model.routing ? "checkmark.shield.fill" : "shield.slash")
                            .foregroundStyle(model.routing ? .green : .secondary)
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
                    ? "This \(deviceName)'s traffic follows your policies. Everything no policy covers goes out directly."
                    : "Off: nothing is routed and no policy applies, kill switches included.")
            }

            if let s = model.status {
                Section("Mode") {
                    LabeledContent("This \(deviceName) Works", value: s.modeText)
                }
                Section("Tunnels") {
                    if s.tunnels.isEmpty {
                        Text("No tunnels yet. Import one on the Tunnels tab.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(s.tunnels) { t in
                        LabeledContent {
                            Text(model.routing ? t.shortState : "Off")
                        } label: {
                            Label(t.label, systemImage: symbol(t))
                        }
                        .contextMenu {
                            Button("Restart", systemImage: "arrow.clockwise") { model.restartTunnel(t.id) }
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
                    Section("Rules This Version Does Not Apply") {
                        ForEach(s.unsupported, id: \.self) { Text($0).font(.callout.monospaced()) }
                    }
                }
            } else {
                Section { CoreMissing() }
            }
        }
        .navigationTitle("Snake")
        .toolbar {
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
            // SNAKE_OPEN=paused pauses the sample data (for pictures).
            guard ProcessInfo.processInfo.environment["SNAKE_OPEN"] == "paused" else { return }
            try? await Task.sleep(for: .seconds(1.5))
            model.pause(minutes: 30)
        }
    }

    private var stateLine: String {
        if model.demo { return "On (Sample Data)" }
        return vpn.statusText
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
