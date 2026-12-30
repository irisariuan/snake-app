import SnakeKit
import SwiftUI

/// Looks once a day whether GitHub has a newer Snake, and keeps what it
/// found. It never downloads or installs anything: this is for an app built
/// by hand, a downloaded one has AppUpdater.
@MainActor @Observable
final class UpdateNotice {
    static let shared = UpdateNotice()
    static let key = "looksForUpdates"
    private static let foundKey = "updateFound"

    /// The commit this app was built from; nil: not known, so there is
    /// nothing to compare.
    let commit = AppUpdate.commit(Bundle.main.infoDictionary?["SnakeCommit"] as? String)
    private(set) var found: AppUpdate?
    private(set) var looking = false
    private(set) var problem: String?
    private var loop: Task<Void, Never>?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.foundKey),
           let last = try? JSONDecoder().decode(AppUpdate.self, from: data), last.commit == commit {
            found = last
        }
    }

    /// On unless the person turned it off.
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    func start() {
        guard loop == nil, commit != nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                // Not at once: routing starts first after a login.
                try? await Task.sleep(for: .seconds(60))
                // One that failed is tried again in an hour.
                if Self.isOn, AppUpdate.due(self?.found?.checked) { await self?.look(asked: false) }
                try? await Task.sleep(for: .seconds(3600), tolerance: .seconds(300))
            }
        }
    }

    /// asked: the person did, and hears why it failed.
    func look(asked: Bool = true) async {
        guard let commit, !looking else { return }
        looking = true
        defer { looking = false }
        do {
            let now = try await AppUpdate.look(commit)
            (found, problem) = (now, nil)
            UserDefaults.standard.set(try? JSONEncoder().encode(now), forKey: Self.foundKey)
        } catch {
            if asked { problem = error.localizedDescription }
        }
    }
}

/// Says on the Overview that there is a newer Snake.
struct UpdateSection: View {
    @AppStorage(UpdateNotice.key) private var looks = true
    private let notice = UpdateNotice.shared

    var body: some View {
        if let updater = AppUpdater.shared {
            if let number = updater.offered(on: looks) {
                Section {
                    LabeledContent {
                        Button("Restart and Update") { AppDelegate.restart() }
                    } label: {
                        Label("Snake \(number.description) is ready. It is installed when Snake restarts or quits.",
                              systemImage: "arrow.down.circle")
                    }
                }
            } else if looks, updater.refused != nil, let problem = updater.problem {
                Section("Updates") { Label(problem, systemImage: "exclamationmark.triangle") }
            }
        } else if looks, let found = notice.found, found.changes > 0 {
            Section {
                LabeledContent {
                    Link("See What Changed", destination: AppUpdate.page(found.commit))
                } label: {
                    Label(found.text, systemImage: "arrow.down.circle")
                }
            } footer: {
                Text("Build Snake again from the newest code to get them.")
            }
        }
    }
}

/// The settings about it.
struct UpdateSettings: View {
    @AppStorage(UpdateNotice.key) private var looks = true
    private let notice = UpdateNotice.shared

    var body: some View {
        if let updater = AppUpdater.shared { UpdaterSettings(updater: updater) } else { byHand }
    }

    private var byHand: some View {
        Section {
            if let commit = notice.commit {
                Toggle("Look for a Newer Snake Every Day", isOn: $looks)
                LabeledContent {
                    if let found = notice.found, found.changes > 0 {
                        Link("See What Changed", destination: AppUpdate.page(found.commit))
                    }
                    Button(notice.looking ? tr("Checking…") : tr("Check Now")) { Task { await notice.look() } }
                        .disabled(notice.looking)
                } label: {
                    Text(notice.problem ?? notice.found?.text ?? tr("Not checked yet."))
                    Text("Built from \(String(commit.prefix(7)))")
                    if let checked = notice.found?.checked {
                        Text("Last checked \(checked.formatted(date: .abbreviated, time: .shortened))")
                    }
                }
            } else {
                Text("This copy does not say which version it was built from, so it cannot be compared.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Updates")
        } footer: {
            Text("Snake asks GitHub which code is the newest. GitHub sees your address and the version you have. Nothing is downloaded or installed.")
        }
    }
}

/// The settings of a downloaded app, which updates itself.
private struct UpdaterSettings: View {
    let updater: AppUpdater
    @AppStorage(UpdateNotice.key) private var looks = true

    var body: some View {
        Section {
            Toggle("Update Snake Automatically", isOn: $looks)
            LabeledContent {
                if updater.offered(on: looks) != nil {
                    Button("Restart and Update") { AppDelegate.restart() }
                } else {
                    Button(updater.work == nil ? tr("Check Now") : tr("Checking…")) { Task { await updater.look() } }
                        .disabled(updater.work != nil)
                }
            } label: {
                Text(words)
                Text("Version \(updater.mine.description)")
                if let checked = updater.checked {
                    Text("Last checked \(checked.formatted(date: .abbreviated, time: .shortened))")
                }
            }
        } header: {
            Text("Updates")
        } footer: {
            Text("Once a day Snake asks GitHub for a newer version, downloads it and checks that it comes from the same developer. GitHub sees your address. It is installed when Snake restarts or quits. When the helper changed too, the Helper page offers the new one.")
        }
    }

    private var words: String {
        if case .downloading(let number) = updater.work { return tr("Downloading Snake \(number.description)…") }
        if let number = updater.offered(on: looks) {
            return tr("Snake \(number.description) is ready. It is installed when Snake restarts or quits.")
        }
        if let problem = updater.problem { return problem }
        if updater.isBehind, let newest = updater.newest { return tr("Snake \(newest.description) is available.") }
        return updater.checked == nil ? tr("Not checked yet.") : tr("This app is up to date.")
    }
}

/// "Check for Updates…" in the app menu.
struct CheckForUpdatesButton: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Check for Updates…") {
            openSettings()
            Task {
                if let updater = AppUpdater.shared { await updater.look() } else { await UpdateNotice.shared.look() }
            }
        }
    }
}
