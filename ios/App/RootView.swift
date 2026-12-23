import SnakeMobile
import SwiftUI

/// The app's five tabs. Standard components only: the tab bar and the
/// navigation bars are the Liquid Glass layer, the lists and forms
/// under them are the content (Apple, "Adopting Liquid Glass").
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var sheets = SheetsShown()

    /// The alert to show in this window now.
    private var notice: Notice? { sheets.any ? nil : model.notice }

    /// Not over a sheet or beside another alert, which this view cannot
    /// show: then the question comes after them.
    private var asksOff: Bool { model.askOff && !sheets.any && model.notice == nil }

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            Tab("Overview", systemImage: "shield.lefthalf.filled", value: AppTab.overview) {
                NavigationStack { OverviewView() }
            }
            Tab("Policies", systemImage: "arrow.triangle.branch", value: AppTab.policies) {
                NavigationStack { PoliciesView() }
            }
            Tab("Tunnels", systemImage: "lock.shield", value: AppTab.tunnels) {
                NavigationStack { TunnelsView() }
            }
            Tab("Activity", systemImage: "list.bullet.rectangle", value: AppTab.activity) {
                NavigationStack { ActivityView() }
            }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                NavigationStack { SettingsView() }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .alert(
            notice?.title ?? "Snake",
            isPresented: Binding(get: { notice != nil }, set: { if !$0 { model.dismissNotice(notice?.id) } }),
            presenting: notice
        ) { notice in
            // A refused save: open the editor again with what was typed.
            if model.canEditAgain(notice) {
                Button("Edit Again") { model.dismissNotice(notice.id, editAgain: true) }
            }
            Button("OK", role: .cancel) {}
        } message: { notice in
            // The core writes its reasons in lower case: start the
            // sentence with a capital.
            Text(notice.text.sentence)
        }
        .alert("Turn Off Snake?", isPresented: Binding(get: { asksOff }, set: { if !$0 { model.askOff = false } })) {
            Button("Turn Off", role: .destructive) { model.setRouting(false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Nothing is routed or blocked until it is on again.")
        }
        .sheet(item: $model.reopen) { r in
            // "Edit Again" after a refused save: the editor with what was typed.
            let shown = r.there ?? model
            Group {
                switch r.draft {
                case .policy(let p, let isNew, let profiles): PolicyEditor(policy: p, isNew: isNew, inProfiles: profiles, refused: true)
                case .folder(let name, let typed): SettingsEditor(folder: name, draft: typed)
                case .tunnel(let t): TunnelEditor(tunnel: t)
                case .profile(let p, let isNew, let isDefault): ProfileEditor(profile: p, isNew: isNew, isDefault: isDefault)
                case .server(let there, let s): ServerSettingsSheet(settings: s).environment(there)
                case .list(let d): RuleListEditor(draft: d)
                case .contentRule(let d): ContentRuleSheet(draft: d)
                case .interceptedSites(let text): InterceptedSitesSheet(text: text)
                case .router(let r): NavigationStack { RouterDetail(key: r.key, draft: r) }.holdsNotices()
                }
            }
            .environment(shown)
            .reads(.settings, of: shown)
        }
        .environment(sheets)
        .task {
            // SNAKE_OPEN=refused shows the alert of a refused save (for
            // a picture; the sample core takes every change).
            guard ProcessInfo.processInfo.environment["SNAKE_OPEN"] == "refused" else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if let p = model.config.policies.first {
                model.say("Could Not Save", "Saving “\(p.name)” was undone. Unknown tunnel “old”.",
                          draft: .policy(p, isNew: false))
            }
        }
        .onChange(of: phase, initial: true) { _, new in
            // An unanswered question does not wait for the next visit.
            if new == .background { model.askOff = false }
            // Nothing is read while the app is in the background.
            if new == .active {
                model.start()
                model.sync?.start()
                Task { await model.alerts.read() }
            } else if new == .background {
                model.stop()
                model.finishSync()
            }
        }
    }
}

/// Shown where a page needs the core and it does not answer.
struct CoreMissing: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.computer == nil {
            ContentUnavailableView {
                Label("Snake Is Not Answering", systemImage: "shield.slash")
            } description: {
                Text(model.problem ?? tr("Reading the state…"))
            }
        } else if model.status != nil, !model.fullAccess {
            // Its settings are out of reach while it routes nothing.
            ContentUnavailableView("Snake Is Off on \(model.here)", systemImage: "shield.slash",
                                   description: Text("Its settings can be changed from here while it is on."))
        } else if model.status == nil, let why = model.problem {
            ContentUnavailableView {
                Label("Cannot Reach \(model.here)", systemImage: "desktopcomputer.trianglebadge.exclamationmark")
            } description: {
                Text(why.sentence)
            }
        } else {
            ProgressView("Connecting to \(model.here)…")
        }
    }
}
