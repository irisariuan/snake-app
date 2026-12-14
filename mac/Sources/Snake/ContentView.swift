import SnakeKit
import SwiftUI

// The layout follows Apple's "Adopting Liquid Glass": a standard split
// view with a sidebar, standard toolbars, grouped forms and sheets,
// and no custom backgrounds, so the system draws the glass layer for
// navigation and controls and the content stays plain.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    /// Held here, not left to the split view: a page can hide the
    /// sidebar and it stays hidden while the page redraws (Activity).
    @State private var sidebar = NavigationSplitViewVisibility.automatic
    @State private var width: CGFloat = 0

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $sidebar) {
            List(Page.allCases, selection: $model.page) { page in
                Label(page.title, systemImage: page.symbol)
                    .badge(page == .helper && model.helperUpdate ? Text("Update") : nil)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 260)
        } detail: {
            switch model.page ?? .overview {
            case .overview: OverviewPage()
            case .policies: PoliciesPage()
            case .profiles: ProfilesPage()
            case .allApps: AllAppsPage()
            case .tunnels: TunnelsPage()
            case .router: RouterPage()
            case .activity: ActivityPage(sidebar: $sidebar, windowWidth: width)
            case .helper: HelperPage()
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // For the automatic pictures: SNAKE_TEST_LOG=1 prints the sidebar's state and the window's width.
        .onChange(of: "\(Int(width)) \(sidebar)") {
            if ProcessInfo.processInfo.environment["SNAKE_TEST_LOG"] == "1" { print("width \(Int(width)), sidebar: \(sidebar)"); fflush(stdout) }
        }
        .alert(
            "Could Not Save",
            isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.dismissNotice(model.notice?.id) } }),
            presenting: model.notice
        ) { notice in
            if notice.draft != nil {
                Button("Edit Again") { model.dismissNotice(notice.id, editAgain: true) }
            }
            Button("OK", role: .cancel) {}
        } message: { notice in
            // The helper writes its reasons in lower case: start the
            // sentence with a capital.
            Text(notice.text.prefix(1).uppercased() + notice.text.dropFirst())
        }
        .task { model.start() }
    }
}

/// Shown in place of a page when the helper cannot be reached.
struct HelperMissing: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("Helper Not Running", systemImage: "bolt.horizontal.circle")
        } description: {
            Text("Snake routes traffic with a small helper that runs in the background. \(model.problem ?? "")")
        } actions: {
            Button("Set Up Helper") { model.page = .helper }
        }
    }
}

struct OverviewPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let s = model.status {
                Form {
                    if model.helperUpdate {
                        Section {
                            LabeledContent {
                                Button("Show") { model.page = .helper }
                            } label: {
                                Label("A helper update is ready", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }
                    }
                    if let p = s.paused {
                        Section {
                            LabeledContent {
                                Button("Resume") { model.resume() }
                            } label: {
                                Label(p.text, systemImage: "pause.circle")
                                Text("Every app goes out directly, as if Snake were off; kill switches too. Tunnels stay connected.")
                            }
                        }
                    }
                    Section("Routing") {
                        LabeledContent("Mode", value: s.modeText)
                        LabeledContent("Policies", value: "\(model.config.policies.filter(\.enabled).count) on")
                        LabeledContent("Interface", value: s.interface)
                        LabeledContent("Helper Version", value: s.version)
                    }
                    Section("Connections Since Start") {
                        LabeledContent("Direct", value: s.stats.direct.formatted())
                        LabeledContent("Through a Tunnel", value: s.stats.tunnel.formatted())
                        LabeledContent("Blocked", value: s.stats.blocked.formatted())
                        LabeledContent("Failed", value: s.stats.failed.formatted())
                        LabeledContent("Name Lookups", value: s.stats.dns.formatted())
                    }
                    Section("Tunnels") {
                        if s.tunnels.isEmpty {
                            Text("No tunnel is in use. Import one on the Tunnels page and choose it in a policy.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(s.tunnels) { t in
                            TunnelStatusRow(status: t)
                                .contextMenu {
                                    Button("Restart") { model.restartTunnel(t.id) }
                                }
                        }
                    }
                    if !s.unsupported.isEmpty {
                        Section("Rules Not Applied Yet") {
                            ForEach(s.unsupported, id: \.self) { rule in
                                Text(rule).monospaced()
                            }
                        }
                    }
                }
                .formStyle(.grouped)
            } else {
                HelperMissing()
            }
        }
        .navigationTitle("Overview")
        .toolbar {
            ToolbarItem {
                if model.status?.stopped == true {
                    // Stopped by the Turn Off Snake shortcut (Intents.swift).
                    Button("Turn On", systemImage: "power") { model.turnOn() }
                        .help("Start Routing")
                } else if model.status?.paused != nil {
                    Button("Resume", systemImage: "play.circle") { model.resume() }
                        .help("Resume Routing")
                } else {
                    Menu("Pause", systemImage: "pause.circle") { PauseChoices() }
                        .help("Pause Routing")
                        .disabled(model.status == nil || model.status?.stopped == true)
                }
            }
        }
    }
}

struct TunnelStatusRow: View {
    let status: TunnelStatus

    var body: some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 2) {
                Text(state)
                if status.running {
                    Text("\(status.rx.byteText) received, \(status.tx.byteText) sent")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } label: {
            Label(status.label, systemImage: status.running ? "checkmark.shield" : "exclamationmark.shield")
        }
    }

    private var state: String {
        if status.isRestarting { return "Restarting…" }
        if let error = status.error, !error.isEmpty { return error }
        guard status.running else { return "Off" }
        guard let seen = status.lastHandshake else { return "Waiting for the Server" }
        return "Connected, last contact \(seen.formatted(.relative(presentation: .numeric)))"
    }
}
