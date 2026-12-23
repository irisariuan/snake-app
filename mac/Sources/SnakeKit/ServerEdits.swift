/// Shows changes of the server's setup at once and sends them to the
/// helper one after another.
///
/// A change is kept as an edit, not as a whole setup: when its turn
/// comes, the helper's setup is read and the edit made on top of that.
/// The helper changes the setup by itself too (a device that pairs is
/// added to it, and gets an address), and a whole setup from the app's
/// older reading would take the device out again. The setup goes back with
/// the revision it was read at, and where the helper changed it in
/// between, the edit is made again on the newer one.
///
/// So an edit must say what it wants, not how to get there from the
/// screen ("the switch is on", "no device with this pin"): it is made
/// several times, on different readings. A refused edit leaves the
/// screen; the ones made after it stay, because they do not carry it.
@MainActor
public final class ServerEdits {
    public typealias Edit = (inout ServerConfig) -> Void

    /// How an edit ended.
    public enum Outcome: Equatable {
        case saved
        /// Saved, but the helper could not start with it (a port that
        /// another program uses, for example).
        case trouble(String)
        /// Not saved; the screen shows the helper's setup again.
        case refused(String)
        /// Perhaps saved: no answer, and the helper could not be asked.
        case unknown(String)
    }

    private let show: (ServerView?) -> Void
    private let read: () async throws -> ServerView
    private let write: (ServerConfig, String?) async throws -> ServerView
    private let remove: (ServerVPN, String) async throws -> ServerView
    private let explain: (Error) -> String

    /// What the helper said last.
    private var base: ServerView?
    /// The edits on screen that the helper has not answered.
    private var pending: [(id: Int, edit: Edit, client: VPNClient?)] = []
    private var ids = 0
    /// Edits made and answered so far: a reading asked for before the
    /// newest of them is older than the screen.
    private var changes = 0
    private var asks = 0
    private var newestRead = 0
    /// As in EditLine.
    private let patience: Int
    private var misses = 0
    /// The edit made last; it ends when every edit before it has ended.
    public private(set) var last: Task<Void, Never>?
    /// Edits the helper has not answered yet.
    public var waiting: Int { pending.count }

    /// - Parameters:
    ///   - show: puts the helper's word, with the edits still waiting
    ///     made on it, on screen (nil: nothing is known).
    ///   - read: asks the helper (GET /v1/server).
    ///   - write: saves a setup made from this revision and answers the
    ///     new state (PUT).
    ///   - remove: removes a VPN app's client by name, which a saved
    ///     setup cannot do (DELETE).
    ///   - explain: the words for a refusal.
    ///   - patience: readings in a row that may fail before the setup
    ///     goes off the screen.
    public init(show: @escaping (ServerView?) -> Void, read: @escaping () async throws -> ServerView,
                write: @escaping (ServerConfig, String?) async throws -> ServerView,
                remove: @escaping (ServerVPN, String) async throws -> ServerView, explain: @escaping (Error) -> String, patience: Int = 0) {
        self.patience = patience
        self.show = show
        self.read = read
        self.write = write
        self.remove = remove
        self.explain = explain
    }

    /// Makes a change.
    public func add(_ edit: @escaping Edit, done: @escaping (Outcome) -> Void = { _ in }) {
        add(edit, client: nil, done: done)
    }

    /// Removes a client of the OpenVPN or the WireGuard server.
    public func removeClient(_ client: VPNClient, done: @escaping (Outcome) -> Void = { _ in }) {
        add({ $0.remove(client) }, client: client, done: done)
    }

    private func add(_ edit: @escaping Edit, client: VPNClient?, done: @escaping (Outcome) -> Void) {
        ids += 1
        changes += 1
        let id = ids
        pending.append((id, edit, client))
        showNow()
        let previous = last
        last = Task {
            await previous?.value
            let outcome: Outcome
            do {
                let answer: ServerView
                if let client {
                    answer = try await remove(client.vpn, client.name)
                } else {
                    answer = try await send(edit)
                }
                finish(id, answer)
                outcome = .saved
            } catch {
                let why = explain(error)
                // The helper saves first and starts then: a setup it
                // could not start with is there all the same.
                let has = try? await read()
                finish(id, has)
                if let c = has?.config, Self.holds(c, edit) {
                    outcome = .trouble(why)
                } else {
                    outcome = has == nil ? .unknown(why) : .refused(why)
                }
            }
            done(outcome)
        }
    }

    /// How often an edit is made at most while the setup changes under it.
    static let tries = 4

    private func send(_ edit: Edit) async throws -> ServerView {
        var left = Self.tries
        while true {
            left -= 1
            let has = try await read()
            var c = has.config ?? ServerConfig()
            edit(&c)
            do {
                return try await write(c, has.revision)
            } catch where left > 0 && HelperError.changedMeanwhile(error) {
                continue
            }
        }
    }

    /// The regular reading. It is not shown over a change made since it
    /// was asked for, nor over a newer reading. A reading that failed is
    /// as old as one that came back: it takes the setup off the screen,
    /// and throws, only where it would have been shown.
    public func refresh() async throws {
        let mark = changes
        asks += 1
        let ask = asks
        let answer: Result<ServerView, Error>
        do { answer = .success(try await read()) } catch { answer = .failure(error) }
        guard pending.isEmpty, changes == mark, ask > newestRead else { return }
        newestRead = ask
        if case .failure = answer {
            misses += 1
            if misses <= patience, base != nil { return }
        } else {
            misses = 0
        }
        base = try? answer.get()
        showNow()
        if case .failure(let error) = answer { throw error }
    }

    /// The VPN apps' clients the edits not answered yet remove.
    var clientsToRemove: [VPNClient] { pending.compactMap(\.client) }

    /// A setup with every edit not answered yet made on it.
    func shown(on has: ServerConfig?) -> ServerConfig {
        var c = has ?? ServerConfig()
        for p in pending { p.edit(&c) }
        return c
    }

    private func finish(_ id: Int, _ answer: ServerView?) {
        changes += 1
        pending.removeAll { $0.id == id }
        if let answer { base = answer }
        showNow()
    }

    private func showNow() {
        guard var v = base else {
            show(nil)
            return
        }
        if !pending.isEmpty {
            v.config = shown(on: v.config)
        }
        show(v)
    }

    /// The setup already is as the edit wants it.
    private static func holds(_ c: ServerConfig, _ edit: Edit) -> Bool {
        var again = c
        edit(&again)
        return again == c
    }
}
