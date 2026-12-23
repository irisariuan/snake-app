import Foundation

/// Runs the profile a Focus asks for (FocusWish). It lives in the tunnel
/// extension: that one runs whenever Snake routes, also on a locked device
/// and without the app, so nothing else has to change the settings.
@MainActor
public final class FocusFollower {
    private struct Kept: Codable {
        /// The last wish that was carried out.
        var handled: UUID?
        /// FocusProfiles' own notes.
        var memory: Data?
    }

    private let directory: URL
    private let log: (String) -> Void
    private var profiles: FocusProfiles?
    private var kept: Kept {
        didSet { try? JSONEncoder().encode(kept).write(to: file, options: .atomic) }
    }
    private var file: URL { directory.appendingPathComponent("focus-state.json") }
    private var work: Task<Void, Never>?
    private var again = false

    /// How long to wait before each new try.
    var pauses: [Double] = [2, 4, 8, 15, 30, 60]

    public init(core: any CoreTransport, directory: URL, log: @escaping (String) -> Void) {
        self.directory = directory
        self.log = log
        let file = directory.appendingPathComponent("focus-state.json")
        kept = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
        profiles = FocusProfiles(model: CoreActions(core), stored: kept.memory) { [weak self] in self?.kept.memory = $0 }
    }

    /// Looks for a new wish and carries it out, trying again when that
    /// fails. Called when one was left, when the core started and when the
    /// device woke up.
    public func check() {
        again = true
        guard work == nil else { return }
        work = Task { [weak self] in
            await self?.follow()
            self?.work = nil
        }
    }

    /// For the tests.
    func settled() async { await work?.value }

    private func follow() async {
        var tries = 0
        while again || tries > 0 {
            if again { tries = 0 }
            again = false
            let wish = FocusWish.read(in: directory)
            do {
                if let wish, wish.id != kept.handled {
                    try await profiles?.changed(to: wish.profile)
                    kept.handled = wish.id
                } else {
                    try await profiles?.lookFailed()
                }
                tries = 0
            } catch {
                log(error.localizedDescription)
                guard tries < pauses.count else { return }
                try? await Task.sleep(for: .seconds(pauses[tries]))
                tries += 1
            }
        }
    }
}

/// The core as the actions want it (SnakeKit Actions.swift), for a process
/// without the app's model.
@MainActor
final class CoreActions: ActionModel {
    private let helper: TransportHelper

    init(_ core: any CoreTransport) { helper = TransportHelper(transport: core) }

    func actionState() async throws -> ActionState { ActionState(routing: true, status: try await helper.status()) }

    func actionSettings() async throws -> ClientConfig {
        var c = try await helper.config()
        c.moveOldRouter()
        c.movePoliciesToRouters()
        c.adoptProfileSwitches()
        return c
    }

    func change(_ edit: (inout ClientConfig) throws -> Void) async throws -> String? {
        var c = try await helper.config()
        try edit(&c)
        do {
            _ = try await helper.setConfig(c)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func actionRestart(tunnel id: String) async throws -> HelperStatus { try await helper.restartTunnel(id: id) }
}
