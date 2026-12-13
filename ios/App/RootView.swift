import SnakeMobile
import SwiftUI

/// The app's five tabs. Standard components only: the tab bar and the
/// navigation bars are the Liquid Glass layer, the lists and forms
/// under them are the content (Apple, "Adopting Liquid Glass").
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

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
        .alert(model.alertTitle, isPresented: Binding(
            get: { model.alert != nil },
            set: { if !$0 { model.alert = nil; model.alertTitle = "Snake" } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            // The core writes its reasons in lower case: start the
            // sentence with a capital.
            Text((model.alert ?? "").sentence)
        }
        .onChange(of: phase, initial: true) { _, new in
            // Nothing is read while the app is in the background.
            if new == .active { model.start() } else if new == .background { model.stop() }
        }
    }
}

/// Shown where a page needs the core and it does not answer.
struct CoreMissing: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("Snake Is Not Answering", systemImage: "shield.slash")
        } description: {
            Text(model.problem ?? "Reading the state…")
        }
    }
}
