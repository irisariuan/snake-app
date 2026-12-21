import Foundation
import SnakeKit

/// This Mac as a server for other devices.
extension AppModel {
    /// Reads the server's state; the Server page does it every two
    /// seconds while it is open.
    func refreshServer() async {
        do {
            try await serverEdits.refresh()
            serverProblem = nil
        } catch {
            // Just turned on, and not there yet (or turned off elsewhere,
            // which the status says in a moment): not a problem to show.
            let why = error.localizedDescription
            serverProblem = why.contains("routing is stopped") ? nil : why
        }
    }

    /// The setup on screen (an empty one when nothing was set up yet).
    var serverConfig: ServerConfig { server?.config ?? ServerConfig() }

    /// Shows a change of the server at once and saves it behind the
    /// scenes. A refusal undoes it with an alert. A setup that was saved
    /// but did not start gives no alert: the part that has the trouble
    /// says so on the page for as long as it lasts, also when it is not
    /// the part that was changed.
    func changeServer(_ what: String, draft: EditDraft? = nil, _ edit: @escaping ServerEdits.Edit) {
        serverEdits.add(edit, done: { [weak self] in self?.serverEnded(what, $0, draft: draft) })
    }

    private func serverEnded(_ what: String, _ outcome: ServerEdits.Outcome, draft: EditDraft? = nil) {
        guard case .refused(let why) = outcome else { return }
        tell("\(what) was undone. \(ServerView.sentence(why))", draft: draft)
    }

    /// The same for a sheet that stays open until the change is saved:
    /// returns the helper's complaint, or nil (see `save` for a sheet
    /// closed meanwhile).
    func saveServer(_ what: String, shown: SheetShown, _ edit: @escaping ServerEdits.Edit) async -> String? {
        let outcome = await withCheckedContinuation { answer in
            serverEdits.add(edit, done: { answer.resume(returning: $0) })
        }
        guard case .refused(let why) = outcome else { return nil }
        sheetRefused("\(what) was undone. \(ServerView.sentence(why))", shown: shown)
        return ServerView.sentence(why)
    }

    func removeServerDevice(_ d: ServerDevice) {
        changeServer("Removing “\(d.name)”") { $0.devices.removeAll { $0.pin == d.pin } }
    }

    func removeOpenVPNClient(_ client: OpenVPNClient) {
        serverEdits.removeClient(client, done: { [weak self] in self?.serverEnded("Removing “\(client.name)”", $0) })
    }

    /// Adds an OpenVPN client. Its profile stays here until it is saved
    /// to a file: it exists nowhere else, and the sheet that shows it can
    /// go with the window. Returns the helper's complaint.
    func addOpenVPNClient(name: String, host: String, shown: SheetShown) async -> String? {
        newClient = NewClient(profile: nil)
        do {
            newClient?.profile = try await helper.addOpenVPNClient(name: name, host: host)
        } catch {
            newClient = nil
            let why = ServerView.sentence(error.localizedDescription)
            sheetRefused("“\(name)” was not added. \(why)", shown: shown)
            return why
        }
        await refreshServer()
        return nil
    }

    /// The server's part of a quit (see `saveShownAndWait`): the edits
    /// still waiting go out in one save. Holds the main thread.
    func saveServerAndWait(until end: DispatchTime) -> QuitSave {
        guard serverEdits.waiting > 0 else { return .done }
        let helper = helper
        let has: ServerConfig?
        switch Self.held(until: end, { try await helper.server() }) {
        case nil: return .unanswered
        case .failure(HelperError.refused(let why)): return .refused(why)
        case .failure: return .done // Not running or not readable: nothing to save to.
        case .success(let view): has = view.config
        }
        guard let left = serverEdits.unsent(on: has) else { return .done }
        let sent = Self.held(until: end) {
            do {
                _ = try await helper.setServer(left.config)
            } catch HelperError.refused(let why) {
                // Saved, though it could not start, is saved.
                guard try await helper.server().config == left.config else { throw HelperError.refused(why) }
            }
            for name in left.clients { _ = try await helper.removeOpenVPNClient(name: name) }
        }
        switch sent {
        case nil: return .unanswered
        case .failure(HelperError.refused(let why)): return .refused(why)
        default: return .done
        }
    }

    /// Runs a call to the helper while this thread waits for it, at most
    /// until `end` (nil then).
    private nonisolated static func held<T: Sendable>(until end: DispatchTime, _ call: @escaping @Sendable () async throws -> T) -> Result<T, Error>? {
        let done = DispatchSemaphore(value: 0)
        let box = HeldBox<T>()
        Task.detached {
            do { box.end = .success(try await call()) } catch { box.end = .failure(error) }
            done.signal()
        }
        // Read only after the task's signal, which comes after its write.
        return done.wait(timeout: end) == .success ? box.end : nil
    }
}

private final class HeldBox<T: Sendable>: @unchecked Sendable {
    var end: Result<T, Error>?
}

/// An OpenVPN client being added (no profile yet), or its profile, until
/// the person is done with it.
struct NewClient {
    var profile: OpenVPNProfile?
    /// Saved to a file: nothing is lost any more.
    var saved = false
}
