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
        guard let why = Self.complaint(what, outcome) else { return }
        tell(why, draft: draft)
    }

    private static func complaint(_ what: String, _ outcome: ServerEdits.Outcome) -> String? {
        switch outcome {
        case .saved, .trouble: nil
        case .refused(let why): tr("\(what) was undone. \(ServerView.sentence(why))")
        case .unknown(let why): tr("\(what) may not have worked. \(ServerView.sentence(why))")
        }
    }

    /// The same for a sheet that stays open until the change is saved:
    /// returns the helper's complaint, or nil (see `save` for a sheet
    /// closed meanwhile).
    func saveServer(_ what: String, shown: SheetShown, _ edit: @escaping ServerEdits.Edit) async -> String? {
        let outcome = await withCheckedContinuation { answer in
            serverEdits.add(edit, done: { answer.resume(returning: $0) })
        }
        guard let told = Self.complaint(what, outcome) else { return nil }
        sheetRefused(told, shown: shown)
        if case .refused(let why) = outcome { return ServerView.sentence(why) }
        return told
    }

    func removeServerDevice(_ d: ServerDevice) {
        changeServer(tr("Removing “\(d.name)”")) { $0.devices.removeAll { $0.pin == d.pin } }
    }

    func removeVPNClient(_ client: VPNClient) {
        serverEdits.removeClient(client, done: { [weak self] in self?.serverEnded(tr("Removing “\(client.name)”"), $0) })
    }

    /// Adds a client of the OpenVPN or the WireGuard server. Its profile stays here until it is saved
    /// to a file: it exists nowhere else, and the sheet that shows it can
    /// go with the window. Returns the helper's complaint.
    func addVPNClient(_ vpn: ServerVPN, name: String, host: String, shown: SheetShown) async -> String? {
        newClient = NewClient(vpn: vpn, profile: nil)
        func isThere(_ c: ServerConfig?) -> Bool {
            c?.clients(of: vpn).contains { $0.name.caseInsensitiveCompare(name) == .orderedSame } ?? false
        }
        let was = isThere(serverConfig)
        do {
            newClient?.profile = try await helper.addVPNClient(vpn, name: name, host: host)
        } catch {
            // Its answer may be what got lost, and the profile with it.
            let why = ServerView.sentence(error.localizedDescription)
            let now = try? await helper.server()
            let told: String
            let refused = was || (now != nil && !isThere(now?.config))
            if refused {
                told = tr("“\(name)” was not added. \(why)")
            } else if now != nil {
                told = tr("“\(name)” was added, but its profile did not arrive. Remove it and add it again. \(why)")
            } else {
                told = tr("“\(name)” may have been added, but its profile did not arrive. If it is on the list, remove it and add it again. \(why)")
            }
            newClient = nil
            sheetRefused(told, shown: shown)
            return refused ? why : told
        }
        await refreshServer()
        return nil
    }
}

/// A VPN app's client being added (no profile yet), or its profile, until
/// the person is done with it.
struct NewClient {
    let vpn: ServerVPN
    var profile: VPNProfile?
    /// Saved to a file: nothing is lost any more.
    var saved = false
}
