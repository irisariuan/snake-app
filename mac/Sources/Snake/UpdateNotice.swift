import SnakeKit
import SwiftUI

/// Looks once a day whether GitHub has a newer Snake, and keeps what it
/// found. It never downloads or installs anything.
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
                try? await Task.sleep(for: .seconds(3600))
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
        if looks, let found = notice.found, found.changes > 0 {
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

/// "Check for Updates…" in the app menu.
struct CheckForUpdatesButton: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Check for Updates…") {
            openSettings()
            Task { await UpdateNotice.shared.look() }
        }
    }
}
