import SnakeKit
import SwiftUI

// The layout follows Apple's "Adopting Liquid Glass": a standard split
// view with a sidebar, standard toolbars, grouped forms and sheets,
// and no custom backgrounds, so the system draws the glass layer for
// navigation and controls and the content stays plain.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarList()
                .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 260)
                // The profile switcher, like an account switcher, under the
                // list (see ProfileSwitcher).
                .safeAreaBar(edge: .bottom) { ProfileSwitcher() }
        } detail: {
            Group {
                switch model.page ?? .overview {
                case .overview: OverviewPage().pageMinimum()
                case .policies: PoliciesPage().pageMinimum(searchField: true, tabs: true)
                case .lists: RuleListsPage().pageMinimum(tabs: true)
                case .profiles: ProfilesPage().pageMinimum()
                case .allApps: AllAppsPage().pageMinimum(tabs: true)
                case .tunnels: TunnelsPage().pageMinimum()
                case .router: RouterPage().pageMinimum(searchField: true, tabs: true)
                case .server: ServerPage().pageMinimum(tabs: true)
                case .computers: ComputersPage().pageMinimum(tabs: true)
                case .extensions: ExtensionsPage().pageMinimum(tabs: true)
                case .activity: ActivityPage()
                case .diagnostics: DiagnosticsPage().pageMinimum(tabs: true)
                case .helper: HelperPage().pageMinimum(tabs: true)
                }
            }
            .pageTabs($model.page)
        }
        .showsNotices(inSettings: false)
        .task {
            model.start()
            // SNAKE_TEST_EDIT=settings opens the settings window, for a picture.
            if ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "settings" { openSettings() }
        }
    }
}

extension View {
    /// Shows the app's messages, in the window the person used last: the
    /// main one or the settings, never in both.
    func showsNotices(inSettings: Bool) -> some View { modifier(ShowsNotices(inSettings: inSettings)) }
}

private struct ShowsNotices: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.appearsActive) private var active
    @Environment(\.openWindow) private var openWindow
    let inSettings: Bool

    private var here: Bool { model.settingsInFront == inSettings }

    func body(content: Content) -> some View {
        content
            .alert(
                "Could Not Save",
                // Moving to the other window closes it here, and is no OK.
                isPresented: Binding(get: { here && model.notice != nil }, set: { if !$0, here { model.dismissNotice(model.notice?.id) } }),
                presenting: model.notice
            ) { notice in
                if model.canEditAgain(notice) {
                    Button("Edit Again") {
                        model.dismissNotice(notice.id, editAgain: true)
                        if inSettings { openWindow(id: "main") } // the editor is there
                    }
                }
                Button("OK", role: .cancel) {}
            } message: { notice in
                // The helper writes its reasons in lower case: start the
                // sentence with a capital.
                Text(notice.text.prefix(1).uppercased() + notice.text.dropFirst())
            }
            // Only coming to the front counts: the window also stops being
            // active when the message itself or another app is in front.
            .onChange(of: active, initial: true) { if active { model.settingsInFront = inSettings } }
            .onDisappear { if inSettings { model.settingsInFront = false } }
    }
}

/// The smallest size of the window: 760 by 480.
///
/// On macOS 27 it is set inside the pages, in the split view's detail
/// column: 560 wide next to the sidebar (200), and 324 high under a
/// toolbar with a search field (156 high), 376 under one without
/// (104). A smallest size around the split view makes macOS 27 move
/// the whole window content sideways while an inspector opens (see
/// ActivityPage). macOS 26 does not do that, and it adds about 210
/// points to a page's smallest width (measured on 26.7), so there the
/// size stays where it was, around the split view (SnakeApp).
enum PageMinimum {
    static let insidePages: Bool = {
        if #available(macOS 27, *) { true } else { false }
    }()
    static let window = CGSize(width: 760, height: 480)
    static let width: CGFloat = 560
    static let height: CGFloat = 324
    static let heightWithoutSearch: CGFloat = 376
    /// The tabs above a page (pageTabs): a control of 24 and its margins.
    /// Reckoned, not measured.
    static let tabs: CGFloat = 36
    /// The Activity list while the details (320 wide) are next to it.
    static let besideDetails: CGFloat = 240
}

extension View {
    /// Every page but Activity, which sizes its list itself.
    @ViewBuilder func pageMinimum(searchField: Bool = false, tabs: Bool = false) -> some View {
        if PageMinimum.insidePages {
            frame(minWidth: PageMinimum.width,
                  minHeight: (searchField ? PageMinimum.height : PageMinimum.heightWithoutSearch) - (tabs ? PageMinimum.tabs : 0))
        } else {
            self
        }
    }

    /// Around the split view, where macOS 26 wants it.
    @ViewBuilder func windowMinimum() -> some View {
        if PageMinimum.insidePages {
            self
        } else {
            frame(minWidth: PageMinimum.window.width, minHeight: PageMinimum.window.height)
        }
    }
}

/// Shown in place of a page when the helper cannot be reached.
struct HelperMissing: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.computer != nil {
            ComputerMissing()
        } else {
            ContentUnavailableView {
                Label("Helper Not Running", systemImage: "bolt.horizontal.circle")
            } description: {
                Text("Snake routes traffic with a small helper that runs in the background. \(model.problem ?? "")")
            } actions: {
                Button("Set Up Helper") { model.page = .helper }
            }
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
                    if model.computer == nil, !model.demo { UpdateSection() }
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
                        LabeledContent("Snake Client", value: s.modeText)
                        LabeledContent("Policies", value: tr("\(model.config.policiesOn(in: model.shownProfile)) on"))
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
                                    Button("Check Now") { model.checkTunnel(t.id) }.disabled(!t.running)
                                }
                        }
                    }
                    if !s.unsupported.isEmpty {
                        Section("Rules Not Applied") {
                            ForEach(s.unsupported, id: \.self) { rule in
                                Text(said(rule)).monospaced()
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
    @Environment(AppModel.self) private var model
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
                if let health = model.healthText(status) {
                    Text(health).font(.caption).foregroundStyle(status.health?.down == true && !model.checking.contains(status.id) ? .red : .secondary)
                }
            }
        } label: {
            Label(status.label, systemImage: status.running ? "checkmark.shield" : "exclamationmark.shield")
        }
    }

    private var state: String {
        if status.isRestarting { return tr("Restarting…") }
        if let error = status.error, !error.isEmpty { return said(error) }
        guard status.running else { return tr("Off") }
        guard let seen = status.lastHandshake else { return tr("Waiting for the Server") }
        return tr("Connected, last contact \(seen.formatted(.relative(presentation: .numeric)))")
    }
}
