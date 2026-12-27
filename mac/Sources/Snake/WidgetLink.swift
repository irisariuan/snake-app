import AppKit
import SnakeKit

// The app's side of the widgets (Widgets/) and Safari's extension: it leaves a copy of the
// state for them and does what their buttons ask.

/// Set only in a build signed by a team, which is the only one with
/// widgets: the app group's name begins with the team's id
/// (scripts/bundle.sh).
@MainActor
final class WidgetLink {
    private let feed: GlanceFeed
    /// nil: the widgets show the state, but their buttons do nothing.
    private let listener: WidgetListener?
    /// Answers Safari's extension.
    private let safari: WireListener?

    init?(_ model: AppModel) {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "SnakeAppGroup") as? String,
              let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        // Apple: on macOS the URL also comes for a folder that is not
        // there ("be sure to test that you can access the underlying
        // directory before trying to use it").
        // https://developer.apple.com/documentation/foundation/filemanager/containerurl(forsecurityapplicationgroupidentifier:)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        listener = WidgetListener(folder: folder) { [weak model] command, pressed in
            guard let model else { throw ActionError(tr("Snake did not answer.")) }
            try await model.act(command, pressed: pressed)
        }
        safari = BrowserLink.listen(in: folder) { [weak model] question in
            guard let helper = await model?.helper as? HelperClient else { return BrowserLink.failure(.helper) }
            let answer = await helper.browser(question)
            // It may have paused Snake or changed a policy.
            if !BrowserLink.isReport(question) { Task { await model?.refresh() } }
            return answer
        }
        feed = GlanceFeed(group: group)
    }

    func show(_ g: Glance) { feed.put(g, active: NSApp.isActive) }

    /// Nothing routes any more.
    func off() { feed.off() }

    /// Routing stopped and the app quits: the buttons end first, so
    /// that the widgets are not drawn with them again.
    func end() {
        listener?.stop()
        safari?.stop()
        feed.off()
        // Off already, the widgets still show "Turn On".
        feed.redraw()
    }
}

extension AppModel {
    /// Leaves the widgets' copy of the state, after each reading.
    func leaveGlance() {
        // While an action or a save waits for its answer, this is a guess.
        guard computer == nil, configRead, statusLine.waiting == 0, saves.waiting == 0, let widgets, let status else { return }
        var g = Glance(status: status, config: config, on: true)
        g.sample = demo
        widgets.show(g)
    }

    /// What a button of a widget or control asks.
    func act(_ command: WidgetCommand, pressed: Date) async throws {
        // An alert of the app can hold this up. The widget says then
        // that it failed, so it must not happen later after all.
        guard Date.now.timeIntervalSince(pressed) < 5 else { throw ActionError(tr("Snake did not answer.")) }
        do {
            switch command {
            case .turnOn:
                if try await readStatus().stopped == true { try await setRouting(true) }
            case .askOff:
                // The button's answer does not wait for the person's.
                askTurnOff()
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
        // Not from a task: what runs in one holds up the app's other
        // tasks (the reading of the state too) until the answer.
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated { self?.showTurnOff() }
        }
    }

    private func showTurnOff() {
        defer { askingOff = false }
        DockPresence.show()
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = tr("Turn Off Snake?")
        alert.informativeText = tr("Nothing is routed or blocked until it is on again.")
        alert.addButton(withTitle: tr("Turn Off"))
        alert.addButton(withTitle: tr("Cancel"))
        let answer = alert.runModal()
        DockPresence.hideIfWindowless()
        guard answer == .alertFirstButtonReturn else { return }
        Task {
            do { try await setRouting(false) } catch { self.alert = tr("Could not turn Snake off. ") + error.localizedDescription }
            await refresh()
        }
    }
}
