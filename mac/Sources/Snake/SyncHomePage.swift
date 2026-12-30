import SnakeKit
import SwiftUI

/// This Mac as the home device of the person's Windows and Android devices.
extension AppModel {
    /// The page is not finished: only the sample data shows it.
    private static let syncHomeIsReady = false

    var showsSyncHome: Bool { computer == nil && (Self.syncHomeIsReady || demo) }

    /// Reads it; the page does so every two seconds while it is open.
    func refreshSyncHome() async {
        guard let status, status.stopped != true else { return }
        do {
            try await syncHomeLine.refresh()
            syncHomeProblem = nil
        } catch {
            // Just turned on, and not there yet (see refreshServer).
            syncHomeProblem = HelperError.notRouting(error) ? nil : error.localizedDescription
        }
    }

    func setSyncHome(_ on: Bool) {
        let port = syncHome?.port ?? 0
        syncHomeLine.add({ $0.on = on }, send: { [helper] in try await helper.setSyncHome(on: on, port: port) },
                         refused: { [weak self] in self?.undone(tr("Turning syncing through this Mac \(on ? tr("on") : tr("off"))"), $0, $1) })
    }

    func removeSyncDevice(_ d: ControlView.Controller) {
        syncHomeLine.add({ $0.devices.removeAll { $0.pin == d.pin } }, send: { [helper] in try await helper.removeSyncDevice(d.name) },
                         refused: { [weak self] in self?.undone(tr("Removing “\(d.name.escapingControls)”"), $0, $1) })
    }

    func restoreSync(_ copy: SyncCopy) {
        syncHomeLine.add({ v in
            v.doc = copy
            (v.damaged, v.trouble) = (nil, nil)
        }, send: { [helper] in try await helper.restoreSync(copy.tag) },
        refused: { [weak self] in self?.undone(tr("Putting back an earlier version"), $0, $1) })
    }

    func clearSyncHome() {
        syncHomeLine.add({ v in
            (v.doc, v.copies) = (SyncCopy(), [])
            (v.damaged, v.trouble) = (nil, nil)
        }, send: { [helper] in try await helper.clearSyncHome() },
        refused: { [weak self] in self?.undone(tr("Beginning anew"), $0, $1) })
    }
}

/// Lets Windows and Android devices sync through this Mac, and shows what
/// they keep on it.
struct SyncHomePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.seenWindow) private var seen
    @State private var pairing = false
    @State private var asking: Question?

    private enum Question {
        case remove(ControlView.Controller), restore(SyncCopy), clear
    }

    var body: some View {
        Form {
            if model.status?.stopped == true {
                Section {
                    LabeledContent("Snake is off, so no device can sync through this Mac.") {
                        Button("Turn On") { model.turnOn() }
                    }
                }
            } else if let v = model.syncHome {
                if let damaged = v.fileError {
                    ServerWarning(text: tr("The list of devices cannot be read, so nothing can be changed here: \(shown(damaged))"))
                } else {
                    main(v)
                    if v.on || !v.devices.isEmpty { devices(v) }
                    if v.on || !v.doc.tag.isEmpty || v.damaged == true { kept(v) }
                }
            } else if let why = model.syncHomeProblem {
                ServerWarning(text: shown(why))
            } else {
                ProgressView().controlSize(.small)
            }
            // Also while Snake is off: it goes on, and can be switched off.
            if let sync = model.sync, let link = sync.link { HomeLinkSections(sync: sync, link: link) }
        }
        .formStyle(.grouped)
        .navigationTitle("Sync for Windows and Android")
        .task {
            if ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] == "computers-sync-pair" { pairing = true }
            while !Task.isCancelled {
                await model.refreshSyncHome()
                await model.sync?.link?.refresh()
                await seen.pause(.seconds(2))
            }
        }
        .sheet(isPresented: $pairing) { ServerPairSheet(to: .sync) }
        .confirmationDialog(question, isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { q in
            switch q {
            case .remove(let d): Button("Remove", role: .destructive) { model.removeSyncDevice(d) }
            case .restore(let c): Button("Put Back") { model.restoreSync(c) }
            case .clear: Button("Begin Anew", role: .destructive) { model.clearSyncHome() }
            }
        } message: { q in
            switch q {
            case .remove: Text("It can no longer sync through this Mac, until you pair it again. It keeps its policies, and the key.")
            case .restore(let c): Text("It is from \(when(c)). Your devices use its policies again. What was changed since then is kept as a copy, switched off, and what was deleted can come back.")
            case .clear: Text("The earlier versions go too. Your devices keep their policies and share them again the next time they sync.")
            }
        }
    }

    private var question: String {
        switch asking {
        case .remove(let d): tr("Remove “\(d.name.escapingControls)”?")
        case .restore: tr("Put back this version?")
        case .clear: tr("Forget what is kept here?")
        case nil: ""
        }
    }

    private func main(_ v: SyncHomeView) -> some View {
        Section {
            Toggle(isOn: Binding(get: { model.syncHome?.on ?? false }, set: { model.setSyncHome($0) })) {
                Text("Let Your Devices Sync Through This Mac")
                Text("It keeps what they share, locked, and cannot read it.")
            }
            if v.on, v.status.on, let error = v.status.error, !error.isEmpty { ServerWarning(text: shown(error)) }
        } footer: {
            if model.sync?.link?.view?.isLinked == true {
                Text("Best for a Mac that is always on: while it sleeps or Snake is off, nothing is synced.")
            } else {
                Text("Best for a Mac that is always on: while it sleeps or Snake is off, nothing is synced. This Mac’s own policies are not part of it. They sync with your other Apple devices through iCloud.")
            }
        }
    }

    private func devices(_ v: SyncHomeView) -> some View {
        Section("Devices That Sync Through This Mac") {
            if v.devices.isEmpty { Text("No device yet.").foregroundStyle(.secondary) }
            ForEach(v.devices) { d in
                LabeledContent {
                    Button("Remove…", role: .destructive) { asking = .remove(d) }
                        .accessibilityLabel("Remove “\(d.name.escapingControls)”")
                } label: {
                    Label(d.name.escapingControls, systemImage: "laptopcomputer.and.iphone")
                }
            }
            if v.on { Button("Pair a Device…") { pairing = true }.disabled(!v.pairs) }
        }
    }

    private func kept(_ v: SyncHomeView) -> some View {
        Section("What They Keep Here") {
            if let why = v.trouble { ServerWarning(text: shown(why)) }
            if v.damaged == true {
                LabeledContent(v.copies.isEmpty
                    ? tr("Nothing is synced until you begin anew. Your devices keep their policies.")
                    : tr("Nothing is synced until you put back an earlier version or begin anew. Your devices keep their policies.")) {
                    Button("Begin Anew…") { asking = .clear }
                }
            } else if !v.doc.tag.isEmpty {
                Text(changed(v.doc))
            } else if v.trouble == nil {
                Text("Nothing yet.").foregroundStyle(.secondary)
            }
            if !v.copies.isEmpty {
                DisclosureGroup("Earlier Versions") {
                    Text("If something went wrong on all your devices, put back a version from before it.").foregroundStyle(.secondary)
                    ForEach(v.copies) { c in
                        LabeledContent(changed(c)) { Button("Put Back…") { asking = .restore(c) } }
                    }
                }
            }
        }
    }

    private func when(_ c: SyncCopy) -> String { c.at?.formatted(date: .abbreviated, time: .shortened) ?? "–" }

    private func changed(_ c: SyncCopy) -> String {
        guard let by = c.by, !by.isEmpty else { return tr("Changed \(when(c))") }
        return tr("Changed \(when(c)) by “\(by.escapingControls)”")
    }

    /// The helper's words, which can hold a name from another device.
    private func shown(_ text: String) -> String { ServerView.sentence(text).escapingControls }
}
