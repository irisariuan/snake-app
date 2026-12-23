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
    private let core: CoreActions
    private var profiles: FocusProfiles?
    private var kept: Kept {
        didSet { try? JSONEncoder().encode(kept).write(to: Self.file(directory), options: .atomic) }
    }
    private var work: Task<Void, Never>?
    private(set) var pause: Task<Void, Never>?
    private var again = false
    private var stopped = false

    /// How long to wait before each new try.
    var pauses: [Double] = [2, 4, 8, 15, 30, 60]

    public init(core: any CoreTransport, directory: URL, log: @escaping (String) -> Void) {
        self.directory = directory
        self.log = log
        self.core = CoreActions(core)
        kept = (try? Data(contentsOf: Self.file(directory))).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
        profiles = FocusProfiles(model: self.core, stored: kept.memory) { [weak self] in self?.kept.memory = $0 }
    }

    private static func file(_ directory: URL) -> URL { directory.appendingPathComponent("focus-state.json") }

    /// Looks for a new wish and carries it out, trying again when that
    /// fails. Called when one was left, before the core starts and when
    /// the device woke up.
    public func check() {
        guard !stopped else { return }
        again = true
        pause?.cancel()
        guard work == nil else { return }
        work = Task { [weak self] in
            await self?.follow()
            self?.work = nil
        }
    }

    /// The tunnel stops: from here on the settings are the app's to change.
    public func stop() {
        stopped = true
        core.stopped = true
        pause?.cancel()
    }

    /// Waits until the wish was carried out or given up.
    public func settled() async { await work?.value }

    private func follow() async {
        var tries = 0
        while !stopped, again || tries > 0 {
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
                if profiles?.isDone == true {
                    // The profile is gone: trying again changes nothing.
                    if let wish { kept.handled = wish.id }
                    tries = 0
                    continue
                }
                // Stopped meanwhile: stop() had no pause to end yet.
                if again || stopped { continue }
                guard tries < pauses.count else { return }
                let wait = pauses[tries]
                pause = Task { try? await Task.sleep(for: .seconds(wait)) }
                await pause?.value
                pause = nil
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
    var stopped = false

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
        if stopped { throw CancellationError() }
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
