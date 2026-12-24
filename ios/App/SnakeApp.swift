import AppIntents
import SnakeMobile
import SwiftUI
import UIKit

@main
struct SnakeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel

    init() {
        let m = AppModel.make()
        _model = State(initialValue: m)
        // Shortcuts actions (Intents.swift) use the same model; the
        // system may run one right after launch, so register it first.
        AppDependencyManager.shared.add(dependency: m)
        // The buttons of the widget extension run here too.
        WidgetActions.resume = { try await m.resumeFromWidget() }
        WidgetActions.pause = { try await m.pauseFromWidget(minutes: $0) }
        WidgetActions.turnOn = { try await m.turnOnFromWidget() }
        WidgetActions.policy = { try await m.switchPolicyFromWidget($0, on: $1) }
        WidgetActions.profile = { try await m.runProfileFromControl($0) }
        WidgetActions.askOff = { m.askOff() }
        m.alerts.start(m)
        deleteLeftBodies()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(model.vpn)
                .task {
                    if SelfTest.wanted != nil { await SelfTest.run() }
                }
        }
        .backgroundTask(.appRefresh(PauseCountdown.refreshTask)) { [model] in
            await model.pauseMayHaveEnded()
        }
    }
}

/// Takes the system's silent notices that the policies in iCloud changed.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        guard let sync = AppModel.current?.sync, sync.isOn else { return .noData }
        await sync.sync()
        return sync.problem == nil ? .newData : .failed
    }
}
