import Foundation
import Observation
#if canImport(CloudKit)
import CloudKit
#endif

/// Keeps this device's policies the same as those in the person's iCloud:
/// when it syncs, and what the settings page shows about it. What a round
/// does is in SyncRound.
@MainActor
@Observable
public final class PolicySync {
    /// The app's settings, as the sync reads and changes them.
    public struct Settings {
        /// Whether they can be synced now.
        let ready: () async -> Ready
        /// The saved settings, once no change is on its way.
        let read: () async throws -> ClientConfig
        /// Changes them on top of what is saved; the reason of a refusal.
        let change: (_ edit: (inout ClientConfig) throws -> Void) async throws -> String?

        public init(ready: @escaping () async -> Ready, read: @escaping () async throws -> ClientConfig,
                    change: @escaping (_ edit: (inout ClientConfig) throws -> Void) async throws -> String?) {
            self.ready = ready
            self.read = read
            self.change = change
        }
    }

    public enum Ready: Equatable, Sendable {
        case yes, notYet
        /// Why not.
        case no(String)
    }

    /// Something the person should know: two devices changed the same thing.
    public struct Note: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID()
        public var date = Date()
        public var what: SyncNotice
    }

    public private(set) var isOn: Bool
    /// A round is under way.
    public private(set) var busy = false
    /// The last round that went through.
    public private(set) var last: Date?
    /// Why the last one did not.
    public private(set) var problem: String?
    public private(set) var notes: [Note]

    /// What stays on this device between two runs of the app.
    private struct Kept: Codable {
        var on = false
        var account: String?
        var state = SyncState()
        /// The version of iCloud's copy that `state` comes from.
        var tag: Data?
        var last: Date?
        var notes: [Note]? = nil
    }

    private struct Moved: Error {}
    private struct NotYet: Error {}
    private struct Refused: LocalizedError {
        let errorDescription: String?
    }

    @ObservationIgnored private let cloud: any SyncCloud
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private let wait: Duration
    @ObservationIgnored private let listen: () -> Void
    @ObservationIgnored private var kept: Kept
    /// The settings after the last round: nothing to do while they and
    /// iCloud's copy are the same.
    @ObservationIgnored private var settled: ClientConfig?
    /// What was refused here is not tried again until something changes: it
    /// would show for a moment each time.
    @ObservationIgnored private var refused: (tag: Data?, config: ClientConfig, why: Refused)?
    @ObservationIgnored private var watching = false
    @ObservationIgnored private var round: Task<Void, Never>?
    @ObservationIgnored private var again = false
    @ObservationIgnored private var soon: Task<Void, Never>?
    @ObservationIgnored private var loop: Task<Void, Never>?

    /// - Parameters:
    ///   - file: where to keep the state; nil: only while the app runs.
    ///   - wait: from a change to the round that shares it.
    ///   - listen: starts taking the system's notices of a change.
    public init(cloud: any SyncCloud, settings: Settings, file: URL?, wait: Duration = .seconds(3), listen: @escaping () -> Void = {}) {
        self.cloud = cloud
        self.settings = settings
        self.file = file
        self.wait = wait
        self.listen = listen
        let k = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
        kept = k
        isOn = k.on
        last = k.last
        notes = k.notes ?? []
    }

    // MARK: When

    /// Syncs now and then every few minutes, in case no word of a change
    /// came through.
    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sync()
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
    }

    /// The settings changed here: shared in a moment, so that quick changes
    /// go together.
    public func changed() {
        guard isOn else { return }
        soon?.cancel()
        soon = Task { [weak self, wait] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            self?.soon = nil
            await self?.sync()
        }
    }

    /// Something still has to go to iCloud, or is on its way.
    public var pending: Bool { soon != nil || round != nil }

    /// Syncs now. Returns when this device and iCloud are the same or it
    /// failed.
    public func sync() async {
        guard isOn else { return }
        soon?.cancel()
        soon = nil
        if let round {
            // It may have read the settings already.
            again = true
            return await round.value
        }
        // Its own task: whoever asked for it may be cancelled.
        let task = Task {
            busy = true
            defer {
                busy = false
                round = nil
            }
            repeat {
                again = false
                do {
                    try await self.sync(tries: 5)
                    if isOn { (problem, last) = (nil, Date()) }
                    kept.last = last
                } catch is NotYet {
                    changed()
                } catch {
                    failed(error)
                }
                save()
            } while again && isOn
        }
        round = task
        await task.value
    }

    /// Shows the switch on at once. Returns why it went off again, or nil;
    /// without a network it stays on.
    public func turnOn() async -> String? {
        guard !isOn else { return nil }
        isOn = true
        (problem, first) = (nil, true)
        await sync()
        first = false
        if isOn {
            save()
            return nil
        }
        return problem
    }

    /// This is the round of `turnOn`: a failure that does not pass turns it
    /// off again.
    @ObservationIgnored private var first = false

    /// The policies stay, here and in iCloud.
    public func turnOff() {
        isOn = false
        problem = nil
        soon?.cancel()
        soon = nil
        save()
    }

    private func failed(_ error: Error) {
        // Switched off meanwhile.
        guard isOn else { return }
        problem = error.localizedDescription
        let why = error as? CloudError
        if why == .erased || first && why?.passes != true {
            let text = problem
            turnOff()
            problem = text
        }
    }

    // MARK: One round

    private func sync(tries: Int) async throws {
        switch await settings.ready() {
        case .yes: break
        case .notYet: throw NotYet()
        case .no(let why): throw Refused(errorDescription: why)
        }
        try await check(account: cloud.account())
        for _ in 0..<tries where isOn {
            var copy: CloudCopy?, erased = false
            do {
                copy = try await cloud.read()
            } catch CloudError.erased where first {
                // Switched on again after that: this device's go there.
                erased = true
            }
            let config = try await settings.read()
            if let settled, copy != nil, copy?.tag == kept.tag, config.same(as: settled) { return await watch() }
            let state = kept.state
            let data = copy?.data
            let round = try await Task.detached {
                try SyncRound(config, state: state, cloud: data.map(SyncDoc.read))
            }.value
            // Switched off meanwhile.
            guard isOn else { return }
            if !round.config.same(as: config) {
                if let refused, refused.tag == copy?.tag, refused.config.same(as: config) { throw refused.why }
                do {
                    let why = try await settings.change { c in
                        // Another change was faster: with that one, again.
                        guard c.same(as: config) else { throw Moved() }
                        let (revision, newer) = (c.revision, c.newer)
                        c = round.config
                        (c.revision, c.newer) = (revision, newer)
                    }
                    if let why {
                        let said = Refused(errorDescription: tr("The policies from iCloud were refused on this device: \(why)"))
                        refused = (copy?.tag, config, said)
                        throw said
                    }
                } catch is Moved {
                    continue
                }
            }
            kept.state = round.pulled
            kept.tag = copy?.tag
            note(round.notices)
            save()
            guard isOn else { return }
            if round.uploads && (copy != nil || !round.doc.isEmpty) || erased {
                do {
                    kept.tag = try await cloud.write(round.doc.data(), over: copy?.tag)
                } catch CloudError.changed {
                    continue
                }
                // A new copy may be in a new zone, which nobody watches yet.
                if copy == nil { watching = false }
            }
            kept.state = round.done
            settled = round.config
            return await watch()
        }
        if isOn { throw CloudError.changed }
    }

    /// Another person's iCloud never gets these policies by itself, and this
    /// device not theirs.
    private func check(account: String) throws {
        if let old = kept.account, old != account {
            forget()
            kept.account = nil
            if !first {
                turnOff()
                problem = tr("This device uses another iCloud account now, so the sync was switched off. Switch it on to share the policies through that account.")
                throw CancellationError()
            }
        }
        kept.account = account
    }

    private func forget() {
        kept.state = SyncState()
        kept.tag = nil
        settled = nil
    }

    private func watch() async {
        guard !watching else { return }
        // Without it, the rounds every few minutes find the changes.
        watching = (try? await cloud.watch()) != nil
        if watching { listen() }
    }

    // MARK: What the person sees and does

    private func note(_ new: [SyncNotice]) {
        guard !new.isEmpty else { return }
        notes = Array((new.map { Note(what: $0) } + notes.filter { !new.contains($0.what) }).prefix(20))
    }

    public func clearNotes() {
        notes = []
        save()
    }

    /// This device's tunnel for one of the document's that it lacks.
    public func use(_ tunnel: String, for missing: Missing) {
        guard let ref = missing.id else { return }
        kept.state.links[ref] = tunnel
        settled = nil
        save()
        Task { await sync() }
    }

    /// The settings after an edit made here, before they are shown.
    public func prepared(_ new: ClientConfig) -> ClientConfig {
        guard isOn else { return new }
        var c = new
        c.fillUIDs()
        return c
    }

    /// Deletes a tunnel here. The policies on the other devices keep theirs;
    /// here they say that it is missing.
    public func delete(_ tunnel: Tunnel, from config: inout ClientConfig) {
        let refs = kept.state.links.filter { $0.value == tunnel.id }.keys.sorted()
        let ref = refs.first { kept.state.base?.tunnels[$0] != nil } ?? refs.first ?? tunnel.id
        config.removeTunnel(id: tunnel.id, leaving: Missing(kind: Missing.tunnel, id: ref, name: tunnel.name, type: tunnel.type))
    }

    private func save() {
        guard let file else { return }
        kept.on = isOn && !first
        kept.notes = notes
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(kept).write(to: file, options: .atomic)
    }
}

extension PolicySync {
    /// The app's: through iCloud, or with sample data only in memory. nil: this
    /// build cannot use iCloud.
    public static func make(demo: Bool, file: URL, settings: Settings, listen: @escaping () -> Void) -> PolicySync? {
        if demo { return PolicySync(cloud: MemoryCloud(copy: sample), settings: settings, file: nil) }
        #if canImport(CloudKit)
        guard let cloud = ICloud() else { return nil }
        let sync = PolicySync(cloud: cloud, settings: settings, file: file, listen: listen)
        // Kept for the app's life, as the sync is.
        NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak sync] _ in
            Task { @MainActor in await sync?.sync() }
        }
        return sync
        #else
        return nil
        #endif
    }

    /// Sample data: a policy of another device, with a tunnel this one lacks.
    private static var sample: Data? {
        var c = ClientConfig()
        c.tunnels = [Tunnel(id: "office", name: "Office", type: TunnelType.wireGuard, conf: "")]
        var p = Policy(id: 1, name: "Office Files")
        p.domains = ["files.example.com"]
        p.tunnels = ["office"]
        c.policies = [p]
        return try? SyncRound(c, state: SyncState(), cloud: nil).doc.data()
    }
}
