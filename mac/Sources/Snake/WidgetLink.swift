import AppKit
import SnakeKit

// The app's side of the widgets (Widgets/): it leaves a copy of the
// state for them and does what their buttons ask.

/// Set only in a build signed by a team, which is the only one with
/// widgets: the app group's name begins with the team's id
/// (scripts/bundle.sh).
@MainActor
final class WidgetLink {
    private let feed: GlanceFeed
    private let listener: WidgetListener

    init?(_ model: AppModel) {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "SnakeAppGroup") as? String,
              let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group),
              let listener = WidgetListener(folder: folder, act: { [weak model] command in
                  guard let model else { throw ActionError(tr("Snake did not answer.")) }
                  try await model.act(command)
              }) else { return nil }
        self.listener = listener
        feed = GlanceFeed(group: group)
    }

    func show(_ g: Glance) { feed.put(g, active: NSApp.isActive) }

    /// Routing stopped with the app.
    func off() { feed.off() }
}

extension AppModel {
    /// Leaves the widgets' copy of the state, after each reading.
    func leaveGlance() {
        guard computer == nil, configRead, let widgets, let status else { return }
        var g = Glance(status: status, config: config, on: true)
        g.sample = demo
        widgets.show(g)
    }

    /// What a button of a widget or control asks.
    func act(_ command: WidgetCommand) async throws {
        do {
            switch command {
            case .turnOn:
                if try await readStatus().stopped == true { try await setRouting(true) }
            case .askOff:
                // The button's answer does not wait for the person's.
                Task { askTurnOff() }
                return
            case .pause(let minutes):
                guard try await readStatus().stopped != true else { throw ActionError(tr("Snake is off. Turn it on first.")) }
                _ = try await answer { [helper] in try await helper.pause(minutes: minutes) }
            case .resume:
                _ = try await answer { [helper] in try await helper.resume() }
            case .policy(let reference, let on):
                _ = try await switchPolicy(reference, to: on ? .on : .off)
            case .profile(let reference):
                _ = try await runProfile(reference)
            }
        } catch {
            await refresh()
            throw error
        }
        // The widgets are drawn again right after: with the new state.
        await refresh()
    }

    /// Off from Control Center: a control cannot ask by itself.
    private func askTurnOff() {
        guard !askingOff else { return }
        askingOff = true
        defer { askingOff = false }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = tr("Turn Off Snake?")
        alert.informativeText = tr("Nothing is routed or blocked until it is on again.")
        alert.addButton(withTitle: tr("Turn Off"))
        alert.addButton(withTitle: tr("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            do { try await setRouting(false) } catch { self.alert = tr("Could not turn Snake off. ") + error.localizedDescription }
            await refresh()
        }
    }
}
