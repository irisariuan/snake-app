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
            serverProblem = error.localizedDescription
        }
    }

    /// The setup on screen (an empty one when nothing was set up yet).
    var serverConfig: ServerConfig { server?.config ?? ServerConfig() }

    /// Shows a change of the server at once and saves it behind the
    /// scenes. A refusal undoes it with an alert. A setup that was saved
    /// but did not start gives no alert: the part that has the trouble
    /// says so on the page for as long as it lasts, also when it is not
    /// the part that was changed.
    func changeServer(_ what: String, draft: EditDraft? = nil, send: (() async throws -> ServerView)? = nil,
                      _ edit: @escaping ServerEdits.Edit) {
        serverEdits.add(edit, send: send, done: { [weak self] outcome in
            if case .refused(let why) = outcome {
                self?.tell("\(what) was undone. \(ServerView.sentence(why))", draft: draft)
            }
        })
    }

    /// The same for a sheet that stays open until the change is saved:
    /// returns the helper's complaint, or nil. A sheet closed meanwhile
    /// cannot show it, so it becomes an alert.
    func saveServer(_ what: String, shown: SheetShown, _ edit: @escaping ServerEdits.Edit) async -> String? {
        let outcome = await withCheckedContinuation { answer in
            serverEdits.add(edit, done: { answer.resume(returning: $0) })
        }
        guard case .refused(let why) = outcome else { return nil }
        if !shown.isShown { tell("\(what) was undone. \(ServerView.sentence(why))") }
        return ServerView.sentence(why)
    }

    func removeServerDevice(_ d: ServerDevice) {
        changeServer("Removing “\(d.name)”") { $0.devices.removeAll { $0.pin == d.pin } }
    }

    func removeOpenVPNClient(_ client: OpenVPNClient) {
        changeServer("Removing “\(client.name)”", send: { [helper] in
            try await helper.removeOpenVPNClient(name: client.name)
        }) { $0.openVPN.clients.removeAll { $0.cn == client.cn } }
    }
}
