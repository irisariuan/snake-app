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
        /// How many changes were made so far (SaveQueue.changes).
        let changes: () -> Int

        public init(ready: @escaping () async -> Ready, read: @escaping () async throws -> ClientConfig,
                    change: @escaping (_ edit: (inout ClientConfig) throws -> Void) async throws -> String?, changes: @escaping () -> Int) {
            self.ready = ready
            self.read = read
            self.change = change
            self.changes = changes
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
    /// This device shares tunnels, with their keys and sign-ins: those that
    /// are saved in iCloud.
    public private(set) var withTunnels: Bool
    /// The tunnels of this device that are, or will be with the next round.
    private var saved: Set<String>
    /// What the policies (uids) share, where it is not the usual.
    private var shares: [String: PolicyTunnels]
    /// Which policies are on is the same as on the other devices.
    public private(set) var withSwitches: Bool
    /// The encrypted DNS settings are the same as on the other devices.
    public private(set) var withDNS: Bool
    /// On all devices again, as soon as iCloud's version is here.
    private var taking: Set<SyncedItem>
    /// What the other devices have, as it looks here (`isThere`).
    private var there: SyncLocal
    /// Why they did not, while the rest did.
    public private(set) var tunnelProblem: String?
    /// Why what extensions stored did not go along, and whether that is because
    /// this device cannot open what is there.
    public private(set) var storageProblem: String?
    public private(set) var storagesLocked = false
    /// A round is under way.
    public private(set) var busy = false
    /// The last round that went through.
    public private(set) var last: Date?
    /// Why the last one did not.
    public private(set) var problem: String?
    /// This device cannot use what is in iCloud: it lacks its key, or that is
    /// not sealed any more (`startOver`).
    public private(set) var isLocked = false
    public private(set) var notes: [Note]

    /// What stays on this device between two runs of the app.
    private struct Kept: Codable, Equatable, Sendable {
        var on = false
        var account: String?
        var state = SyncState()
        /// The version of iCloud's copy that `state` comes from.
        var tag: CloudTag?
        var last: Date?
        var notes: [Note]? = nil
        /// The person wants the tunnels taken out of iCloud.
        var removeTunnels: Bool? = nil
        /// What was known when the tunnels were switched off here: with it
        /// they go on from there.
        var paused: VaultState? = nil
        /// Tunnels switched on (or off) for iCloud that no round has taken in
        /// yet.
        var wishes: [String: Bool]? = nil
        /// What was chosen for policies (uids) the same way.
        var shares: [String: PolicyTunnels]? = nil

        /// Which policies are on is up to this device.
        var ownSwitches: Bool? = nil
        /// So are the encrypted DNS settings.
        var ownDNS: Bool? = nil
        /// What is only on this device from now on and is to go from the others,
        /// and what is on all again, as they have it. No round has taken it in yet.
        var removing: Set<SyncedItem>? = nil
        var taking: Set<SyncedItem>? = nil
        /// What is only on this device from now on, while the others go on with
        /// their version, whatever becomes of the one here.
        var staying: Set<SyncedItem>? = nil
        /// The home device's policies are not for this iCloud account until the
        /// person says so: the helper is still to hear of it.
        var leavesLink: Bool? = nil

        /// What the policies share as of now.
        var allShares: [String: PolicyTunnels] {
            (state.base?.shares ?? [:]).merging(shares ?? [:]) { _, new in new }.filter { $0.value != .saved }
        }
    }

    private struct Moved: Error {}
    private struct NotYet: Error {}
    /// What the person reads when the core does not take what came. Rules of a
    /// newer version of Snake are the usual reason, and the core's words do not
    /// say so.
    public static func refused(_ why: String) -> String {
        // It may have taken them, and only the answer was lost.
        why.hasPrefix(SaveLine.unsure) ? why : tr("This device cannot use the policies from iCloud. If Snake is older here than on your other devices, update it here. The reason: \(why)")
    }

    private struct Refused: LocalizedError {
        let errorDescription: String?
    }

    @ObservationIgnored private let cloud: any SyncCloud
    @ObservationIgnored private let safe: any SyncSafe
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let storages: StorageSync?
    /// Joins iCloud with the home device of Windows and Android devices; nil:
    /// this device does not do that.
    @ObservationIgnored public var link: HomeLink?
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private let wait: Duration
    @ObservationIgnored private let listen: () -> Void
    @ObservationIgnored private var kept: Kept
    /// The settings after the last round: nothing to do while they and
    /// iCloud's copy are the same.
    @ObservationIgnored private var settled: ClientConfig?
    /// What was refused here is not tried again for half an hour unless
    /// something changes: it would show for a moment each time.
    @ObservationIgnored private var refused: (tag: CloudTag?, config: ClientConfig, why: Refused, until: Date)?
    /// Tunnels chosen by the person that no round has taken in yet.
    @ObservationIgnored private var picks: [String: String] = [:]
    private var wishes: [String: Bool] {
        get { kept.wishes ?? [:] }
        set { kept.wishes = newValue.isEmpty ? nil : newValue }
    }
    @ObservationIgnored private var watching = false
    /// The state on disk, once `writing` is through.
    @ObservationIgnored private var written: Kept
    @ObservationIgnored private var writing: Task<Void, Never>?
    @ObservationIgnored private var round: Task<Void, Never>?
    @ObservationIgnored private var again = false
    /// Rounds in a row that found the helper without exits.
    @ObservationIgnored private var unmade = 0
    @ObservationIgnored private var soon: Task<Void, Never>?
    @ObservationIgnored private var loop: Task<Void, Never>?

    /// - Parameters:
    ///   - safe: seals the tunnels, when they go along.
    ///   - storages: takes what extensions stored along.
    ///   - file: where to keep the state; nil: only while the app runs.
    ///   - wait: from a change to the round that shares it.
    ///   - listen: starts taking the system's notices of a change.
    public init(cloud: any SyncCloud, safe: any SyncSafe, settings: Settings, storages: StorageSync? = nil, file: URL?, wait: Duration = .seconds(3), listen: @escaping () -> Void = {}) {
        self.cloud = cloud
        self.safe = safe
        self.settings = settings
        self.storages = storages
        self.file = file
        self.wait = wait
        self.listen = listen
        let k = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
        (kept, written) = (k, k)
        // The app before shared them all: what is in iCloud stays there.
        let was = k.state.vault ?? k.paused
        saved = k.state.saved ?? Set((was.map { [$0] + $0.sent } ?? []).flatMap(\.shared.values))
        shares = k.allShares
        isOn = k.on
        withTunnels = k.state.vault != nil
        withSwitches = k.ownSwitches != true
        withDNS = k.ownDNS != true
        taking = k.taking ?? []
        there = k.state.local
        last = k.last
        notes = k.notes ?? []
        kept.state.saved = saved
    }

    // MARK: When

    /// Syncs now and then every few minutes, in case no word of a change
    /// came through.
    public func start() {
        link?.start { [weak self] in await self?.sync() }
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sync()
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }

    public func stop() {
        link?.stop()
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
            var joins = 0
            repeat {
                again = false
                let over = startsAnew
                do {
                    try await self.sync(tries: 8)
                    unmade = 0
                    if isOn { (problem, last, isLocked) = (nil, Date(), false) }
                    kept.last = last
                    if over { startsAnew = false }
                    if isOn { await syncStorages() }
                    // They agree after one or two; with more, later.
                    if joins < 5, await joinHome() { (joins, again) = (joins + 1, true) }
                } catch let e as SafeError where e.passes {
                    // The next round finds it open.
                } catch is NotYet {
                    changed()
                } catch SyncError.exitsPending where unmade < 10 {
                    // The helper is at it.
                    unmade += 1
                    changed()
                } catch {
                    if over { startsAnew = false }
                    failed(error)
                }
                save()
                // In here: whoever asks for a round meanwhile gets one.
                await writing?.value
            } while again && isOn
        }
        round = task
        await task.value
    }

    private func syncStorages() async {
        guard let storages else { return }
        let fresh = startsOver, urgent = storagesUrgent
        (startsOver, storagesUrgent) = (false, false)
        do {
            try await storages.round(fresh: fresh, urgent: urgent) { [weak self] in self?.isOn == true }
            (storageProblem, storagesLocked) = (nil, false)
        } catch {
            if urgent { storagesUrgent = true }
            // What passes by itself is not worth a word: what was said stays.
            guard isOn, !StorageSync.passes(error) else { return }
            (storageProblem, storagesLocked) = (error.localizedDescription, StorageSync.cannotOpen(error))
        }
    }

    /// What is in iCloud and at the home device becomes the same. True: iCloud
    /// has something new by that, which another round brings to this device.
    private func joinHome() async -> Bool {
        guard isOn, let link else { return false }
        if kept.leavesLink == true {
            await leaveLink()
            return false
        }
        guard link.mayJoin(kept.tag) else { return false }
        let known = kept.state.base?.byExits == true
        do {
            for _ in 0..<4 {
                guard isOn, let copy = try await cloud.read(), try await isSameAccount() else { return false }
                let (there, saved) = try await Task.detached { [safe] in
                    let there = try SyncDoc.open(copy.data, with: safe, known: known)
                    return (there, try there.doc.vault.map { try $0 == .removed ? [] : SyncVault.read(safe.open($0)).tunnels.keys.sorted() } ?? [])
                }.value
                // One from before exits is written anew first.
                guard there.doc.byExits, let new = try await link.join(there.doc, saved: saved) else { return false }
                guard let doc = new.doc else {
                    await link.finished(copy.tag)
                    return false
                }
                let sealed = try await Task.detached { [safe] in try doc.sealed(with: safe, key: there.key) }.value
                // Switched off meanwhile: the helper goes on from there the next time.
                guard try await isSameAccount(), isOn, link.view?.isLinked == true else { return false }
                do {
                    await link.finished(try await cloud.write(sealed, over: copy.tag), version: new.version)
                    return true
                } catch CloudError.changed {
                    continue
                }
            }
            throw CloudError.changed
        } catch let e as SafeError where e.passes {
            return false
        } catch {
            if isOn { link.failed(error) }
            return false
        }
    }

    /// Otherwise the next round finds out (`check`).
    private func isSameAccount() async throws -> Bool { try await cloud.account() == kept.account }

    private func leaveLink() async {
        guard await link?.leave() == true else { return }
        kept.leavesLink = nil
        save()
    }

    /// The next round replaces the storages in iCloud, or uploads them although
    /// it did a moment ago.
    @ObservationIgnored private var startsOver = false
    @ObservationIgnored private var storagesUrgent = false

    /// The button when this device cannot open what extensions stored in
    /// iCloud: what is on this device goes there instead. The other devices add
    /// theirs with their next round.
    public func startStoragesOver() async {
        guard isOn else { return }
        startsOver = true
        await sync()
        startsOver = false
    }

    /// The next round that can do it does.
    @ObservationIgnored private var startsAnew = false

    /// Puts what this device has in the place of what it cannot open in
    /// iCloud. The others keep what they have, and add it.
    public func startOver() async {
        guard isOn else { return }
        startsAnew = true
        // Were that not to work, it is still locked.
        settled = nil
        await sync()
    }

    /// A storage was emptied, or an extension may use one from now on.
    private func storagesChanged() {
        storagesUrgent = true
        changed()
    }

    /// Shows the switch on at once. Returns why it went off again, or nil;
    /// without a network it stays on.
    public func turnOn() async -> String? {
        guard !isOn else { return nil }
        isOn = true
        (problem, first, refused) = (nil, true, nil)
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
        startsAnew = false
        (storageProblem, storagesLocked) = (nil, false)
        (problem, isLocked) = (nil, false)
        soon?.cancel()
        soon = nil
        save()
    }

    /// The tunnels saved in iCloud come to this device. None of its own goes
    /// there before the person says so (`setSaved`).
    public func addTunnels() async {
        guard isOn, !withTunnels else { return }
        startTunnels()
        save()
        await sync()
    }

    /// Whether this tunnel of the device is saved in iCloud.
    public func isSaved(_ tunnel: String) -> Bool { withTunnels && saved.contains(tunnel) }

    /// Whether it was put there, also while this device's tunnels are not synced.
    public func isInICloud(_ tunnel: String) -> Bool { saved.contains(tunnel) }

    /// Saves a tunnel in iCloud with its key and sign-in, or takes it out;
    /// every device keeps the tunnels it has.
    public func setSaved(_ tunnel: String, _ on: Bool) async {
        guard isOn, on != isSaved(tunnel) else { return }
        wish([tunnel], on)
        save()
        await sync()
    }

    /// Saves more of them in iCloud: the person said yes to these.
    public func saveInICloud(_ tunnels: Set<String>) async {
        let new = tunnels.filter { !isSaved($0) }
        guard isOn, !new.isEmpty else { return }
        wish(new, true)
        save()
        await sync()
    }

    private func wish(_ tunnels: Set<String>, _ on: Bool) {
        if !withTunnels { startTunnels() }
        for t in tunnels { wishes[t] = on }
        if on { saved.formUnion(tunnels) } else { saved.subtract(tunnels) }
        kept.state.saved = saved
        settled = nil
    }

    /// Exits say which tunnels are shared, not policies.
    public var sharesByExit: Bool { kept.state.base?.byExits == true }

    /// Which tunnels of an exit or policy (its uid) the devices share.
    public func tunnelsShared(of policy: String) -> PolicyTunnels { shares[policy] ?? .saved }

    /// What to ask about before `new` is saved in the place of `old`: tunnels
    /// added to a policy that shares its whole list, but not saved in iCloud.
    /// - Parameter policy: only this one; nil: all.
    public func toAsk(_ new: ClientConfig, since old: ClientConfig, policy: Int? = nil) -> [Tunnel] {
        guard isOn else { return [] }
        if sharesByExit {
            var added: Set<String> = []
            for e in new.exits where e.onlyHere != true {
                guard let uid = e.uid, tunnelsShared(of: uid) == .all else { continue }
                added.formUnion(Set(e.tunnels).subtracting(old.exits.first { $0.uid == uid }?.tunnels ?? []))
            }
            return new.tunnels.filter { added.contains($0.id) && !isInICloud($0.id) }
        }
        func used(_ c: ClientConfig, _ p: Policy) -> Set<String> { Set(c.ways(p).flatMap(\.tunnels)) }
        var added: Set<String> = []
        for p in new.policies where p.from == nil && !new.isOnlyHere(p) && (policy ?? p.id) == p.id {
            guard let uid = p.uid, tunnelsShared(of: uid) == .all else { continue }
            added.formUnion(used(new, p).subtracting(old.policies.first { $0.uid == uid }.map { used(old, $0) } ?? []))
        }
        return new.tunnels.filter { added.contains($0.id) && !isInICloud($0.id) }
    }

    /// When less is shared, every device keeps the tunnels it has there. When
    /// more is, the others take over the list of this device.
    /// - Parameter saving: tunnels that the person also wants saved in iCloud;
    ///   by the choice alone no key goes there.
    public func setTunnelsShared(of policy: String, _ new: PolicyTunnels, saving: Set<String> = []) async {
        let more = saving.filter { !isSaved($0) }
        guard isOn, new != tunnelsShared(of: policy) || !more.isEmpty else { return }
        if !more.isEmpty { wish(more, true) }
        kept.shares = (kept.shares ?? [:]).merging([policy: new]) { _, new in new }
        shares = kept.allShares
        settled = nil
        save()
        await sync()
    }

    /// From now on this device neither sends nor takes which policies are on.
    /// Nothing changes by that, here or elsewhere.
    public func keepSwitches() async {
        guard isOn, withSwitches else { return }
        setSwitches(false)
        await sync()
    }

    /// What `takeSwitches` changes on this device, after a look at iCloud.
    /// nil: iCloud could not be asked.
    public func switchesToTake() async -> [SwitchChange]? {
        let before = last
        await sync()
        guard isOn, problem == nil, last != before else { return nil }
        return await switchesThere()?.changes
    }

    /// Syncs again which policies are on, from what the devices have in iCloud.
    /// - Parameter shown: what the person said yes to.
    /// Returns [] when that is done, or what is still to change when that is
    /// more: the person has to say yes to it first. nil: it could not be done.
    public func takeSwitches(_ shown: [SwitchChange]) async -> [SwitchChange]? {
        for _ in 0..<5 {
            await round?.value
            guard isOn, !withSwitches, let there = await switchesThere() else { return nil }
            guard Set(there.changes).isSubset(of: shown) else { return there.changes }
            do {
                if !there.changes.isEmpty, let why = try await settings.change({ c in
                    guard c.same(as: there.old) else { throw Moved() }
                    let (revision, newer) = (c.revision, c.newer)
                    c = there.new
                    (c.revision, c.newer) = (revision, newer)
                    c.olderWords = !there.base.byExits
                    c.synced = true
                }) {
                    problem = why
                    return nil
                }
            } catch is Moved {
                continue
            } catch {
                return nil
            }
            // A round came between.
            guard isOn, kept.state.base == there.base else { continue }
            // As iCloud has them: what is switched from now on is a change.
            setSwitches(true)
            await sync()
            return []
        }
        return nil
    }

    // MARK: What is only on this device

    /// Whether things can be kept here: they are marked in the settings, which
    /// needs a helper that knows the marks.
    public func canKeepHere(_ helper: HelperStatus?) -> Bool { isOn && sharesByExit && helper?.knows("only_here") == true }

    /// Something was kept here at the last round. A helper that does not know
    /// the marks loses them with its first save: then nothing is synced, or it
    /// all went to iCloud.
    public var keepsSomething: Bool { kept.state.keeps == true }

    /// It is only here, and stays so.
    public func isOnlyHere(_ item: SyncedItem, in config: ClientConfig) -> Bool { config.isOnlyHere(item) && !taking.contains(item) }

    /// It is on all devices again once their version is here.
    public func isTaking(_ item: SyncedItem) -> Bool { taking.contains(item) }

    /// The other devices have a version of it.
    public func isThere(_ item: SyncedItem) -> Bool { there.has(item) && kept.removing?.contains(item) != true }

    /// Their version is not as the one here.
    public func differs(_ item: SyncedItem, in config: ClientConfig) -> Bool {
        var c = config
        c.setOnlyHere(item, false)
        c.policies = c.policies.map(\.withoutHere)
        let here = SyncLocal(c, byExits: true)
        return config.within(item).contains { i in
            guard let a = there[i], let b = here[i] else { return false }
            // A place in the list is no version.
            let less: Set<String> = withSwitches ? ["at"] : ["at", "enabled", "off", "policies"]
            return a.without(less) != b.without(less)
        }
    }

    /// The other devices' policies that use it.
    public func usedThere(_ item: SyncedItem) -> [String] {
        there.policies.filter { p in
            switch item {
            case .exit(let u): p.exitsNamed.contains(u)
            case .list(let n): p.texts("lists").contains(n)
            case .mitmList(let n): p.texts("mitm_lists").contains(n)
            case .script(let n): ClientConfig.asks(extension: n)(p.texts("domains"), p.texts("mitm"))
            case .policy, .profile, .folder: false
            }
        }.compactMap { $0.text("name") }
    }

    /// Why the others keep the version of this policy that they have.
    public func problems(of p: Policy, in config: ClientConfig) -> [SyncProblem] {
        guard isOn, config.keepsSomething else { return [] }
        return config.syncProblems(p, there: isThere)
    }

    /// The same for a policy as it is saved. A list asks for each row, each time
    /// it is drawn.
    func problems(ofSaved p: Policy, in config: ClientConfig) -> [SyncProblem] {
        guard isOn, config.keepsSomething else { return [] }
        let now = SeenProblems(config: config, there: there, removing: kept.removing)
        if seen.map({ $0.there == now.there && $0.removing == now.removing && $0.config == now.config }) != true { seen = now }
        if let known = seen?.found[p.id] { return known }
        let found = config.syncProblems(p, there: isThere)
        seen?.found[p.id] = found
        return found
    }

    private struct SeenProblems {
        let config: ClientConfig, there: SyncLocal, removing: Set<SyncedItem>?
        var found: [Int: [SyncProblem]] = [:]
    }
    @ObservationIgnored private var seen: SeenProblems?

    /// `item` is marked now in the saved settings (or on its way there): the
    /// others lose it, or keep their version.
    /// - Parameter was: what it was called until then.
    public func kept(_ item: SyncedItem, was: SyncedItem? = nil, in config: ClientConfig, removing: Bool) {
        let all = Set(config.within(item)).union([item, was ?? item])
        kept.removing = removing ? (kept.removing ?? []).union(all) : kept.removing?.subtracting(all)
        // Also when it is deleted or gets another name before the next round.
        kept.staying = removing ? kept.staying?.subtracting(all) : (kept.staying ?? []).union(all.filter(isThere))
        setTaking((kept.taking ?? []).subtracting(all))
        chose()
    }

    /// It is on all devices again, as it is here. With a new name, the old one is
    /// gone everywhere.
    public func shared(_ item: SyncedItem, was: SyncedItem? = nil, in config: ClientConfig) {
        let all = Set(config.within(item)).union([item])
        kept.removing = kept.removing?.subtracting(all)
        kept.staying = kept.staying?.subtracting(all)
        if let was, was != item, isThere(was) { kept.removing = (kept.removing ?? []).union([was]) }
        setTaking((kept.taking ?? []).subtracting(all))
        chose()
    }

    /// It is on all devices again, as the others have it.
    public func take(_ item: SyncedItem, in config: ClientConfig) {
        setTaking((kept.taking ?? []).union(config.within(item).filter(isThere)))
        chose()
    }

    private func setTaking(_ new: Set<SyncedItem>) {
        kept.taking = new.isEmpty ? nil : new
        taking = new
    }

    private func chose() {
        if kept.removing?.isEmpty == true { kept.removing = nil }
        if kept.staying?.isEmpty == true { kept.staying = nil }
        settled = nil
        save()
        changed()
    }

    /// The encrypted DNS settings of the other devices are not those here.
    public func differsInDNS(_ config: ClientConfig) -> Bool { SyncFields.dns(of: config) != there.dns ?? [:] }

    /// From now on they are this device's own; true: they are the same again
    /// everywhere, as they are here.
    public func setSyncsDNS(_ on: Bool) {
        withDNS = on
        kept.ownDNS = on ? nil : true
        chose()
    }

    /// The same again, as the others have them. Returns why not.
    public func takeDNS() async -> String? {
        let dns = there.dns ?? [:]
        do {
            if let why = try await settings.change({ try dns.putDNS(in: &$0) }) { return why }
        } catch {
            return error.localizedDescription
        }
        setSyncsDNS(true)
        return nil
    }

    private func setSwitches(_ synced: Bool) {
        withSwitches = synced
        kept.ownSwitches = synced ? nil : true
        settled = nil
        save()
    }

    /// This device's settings, and how they are with the switches of the last
    /// round's document. What that does not know stays as it is.
    private func switchesThere() async -> (old: ClientConfig, new: ClientConfig, base: SyncDoc, changes: [SwitchChange])? {
        guard let base = kept.state.base, let c = try? await settings.read() else { return nil }
        return await Task.detached { [local = kept.state.local] in
            let new = c.withSwitches(of: base, base: nil, local: local, keeping: true).keepingSwitchesHere(of: c)
            return (c, new, base, c.switchChanges(to: new))
        }.value
    }

    private func startTunnels() {
        withTunnels = true
        tunnelProblem = nil
        kept.state.vault = kept.paused ?? VaultState()
        kept.state.vault?.fresh = true
        kept.paused = nil
        // `removeTunnels` stays: what was to leave iCloud does so first.
        settled = nil
    }

    /// The tunnels stay here, and on the other devices.
    /// - Parameter removing: takes them out of iCloud, which ends this on the
    ///   other devices as well.
    public func leaveTunnels(removing: Bool) async {
        guard withTunnels else { return }
        let was = kept.state.vault, chosen = saved
        noTunnels()
        if removing {
            kept.removeTunnels = true
        } else {
            kept.paused = was
            (saved, kept.state.saved) = (chosen, chosen)
        }
        settled = nil
        save()
        if removing { await sync() }
    }

    private func noTunnels() {
        withTunnels = false
        tunnelProblem = nil
        kept.state.vault = nil
        kept.paused = nil
        (saved, kept.state.saved, wishes) = ([], [], [:])
    }

    private func failed(_ error: Error) {
        // Switched off meanwhile.
        guard isOn else { return }
        problem = error.localizedDescription
        // Its key may come at any time.
        isLocked = [.locked, .inTheOpen].contains(error as? SyncError)
        let why = error as? CloudError
        if why == .erased || first && why?.passes != true && !isLocked {
            let text = problem
            if why == .erased {
                // Deleted there on purpose: the keys do not go back.
                noTunnels()
            }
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
        // Set once iCloud, from before exits, and this device are the same.
        var upgrades = false
        for _ in 0..<tries where isOn {
            var copy: CloudCopy?, erased = false
            do {
                copy = try await cloud.read()
            } catch CloudError.erased where first {
                // Switched on again after that: this device's go there.
                erased = true
                noTunnels()
            }
            // Before the settings: a mark that they do not have yet comes with a
            // choice after this, and then the round runs again.
            let removing = kept.removing, taking = kept.taking, staying = kept.staying, dns = withDNS
            let config = try await settings.read()
            if let settled, kept.removeTunnels != true, copy != nil, copy?.tag == kept.tag, config.same(as: settled) { return await watch() }
            let state = kept.state, data = copy?.data, picked = picks, wished = wishes, chosen = kept.shares, remove = kept.removeTunnels == true, switches = withSwitches, over = startsAnew
            /// The person chose something else since.
            func moved() -> Bool { removing != kept.removing || taking != kept.taking || staying != kept.staying || dns != withDNS }
            let byExits = upgrades && copy?.tag == kept.tag ? true : nil
            upgrades = false
            let (round, new, removed) = try await Task.detached { [safe, erased] in
                let there = try data.flatMap { d -> (doc: SyncDoc, key: String?)? in
                    do {
                        return try SyncDoc.open(d, with: safe, known: state.base?.byExits == true)
                    } catch let e as SyncError where e == .locked || e == .inTheOpen {
                        // What this device has could not be locked.
                        guard config.useExits == true else { throw SyncError.noExits }
                        guard over else { throw e }
                        return nil
                    }
                }
                var theirs = there?.doc, state = state
                let had = theirs?.vault.map { $0 != .removed } ?? false
                // Another device took the tunnels out: that ends it here too.
                let removed = state.vault?.seen == true && state.vault?.fresh == false && theirs?.vault == .removed
                if removed { state.vault = nil }
                if remove, had { theirs?.vault = .removed }
                if let staying { state.here = (state.here ?? []).union(staying) }
                let r = try SyncRound(config, state: state, cloud: theirs, wished: Set(wished.filter(\.value).keys), shares: chosen ?? [:],
                                      switches: switches, dns: dns, removing: removing ?? [], taking: taking ?? [], byExits: byExits, key: there?.key, safe: safe)
                var doc = r.doc
                // For the devices that did not hear of it.
                if erased || remove && data != nil && there == nil { doc.vault = .removed }
                // More than the round knows of.
                if remove, had, !r.uploads, doc.byExits { doc.count = (doc.count ?? 0) + 1 }
                return (r, r.uploads || erased || remove && had ? try doc.sealed(with: safe, key: there?.key) : nil, removed)
            }.value
            // Switched off meanwhile.
            guard isOn else { return }
            guard withTunnels == (state.vault != nil), remove == (kept.removeTunnels == true), wished == wishes, chosen == kept.shares, switches == withSwitches, !moved() else { continue }
            var pulled = round.pulled, done = round.done
            if !round.config.same(as: config) {
                if let refused, refused.tag == copy?.tag, refused.config.same(as: config), Date() < refused.until { throw refused.why }
                var mark = 0
                do {
                    let why = try await settings.change { [settings] c in
                        // Another change was faster: with that one, again.
                        guard c.same(as: config), !moved() else { throw Moved() }
                        let (revision, newer) = (c.revision, c.newer)
                        c = round.config
                        (c.revision, c.newer) = (revision, newer)
                        c.olderWords = !round.doc.byExits
                        c.synced = true
                        mark = settings.changes()
                    }
                    if let why {
                        let said = Refused(errorDescription: Self.refused(why))
                        // Not when only the answer was lost.
                        if !why.hasPrefix(SaveLine.unsure) { refused = (copy?.tag, config, said, Date() + 1800) }
                        throw said
                    }
                } catch is Moved {
                    continue
                }
                // Not what the person changed since.
                if let now = try? await settings.read(), settings.changes() == mark + 1 {
                    pulled.took(now, waiting: round.waiting)
                    done.took(now)
                }
            }
            if removed {
                noTunnels()
                note([.tunnelsRemoved])
            } else if withTunnels {
                tunnelProblem = round.vaultProblem
            }
            keep(pulled)
            kept.tag = copy?.tag
            // Until all of it is in iCloud.
            settled = nil
            note(round.notices)
            save()
            // On disk before iCloud has it.
            await writing?.value
            guard isOn else { return }
            guard withTunnels == (state.vault != nil && !removed), remove == (kept.removeTunnels == true), removed || wished == wishes,
                  chosen == kept.shares, switches == withSwitches, !moved() else { continue }
            if let new, copy != nil || !round.doc.isEmpty || erased || link?.view?.isLinked == true {
                do {
                    kept.tag = try await cloud.write(new, over: copy?.tag)
                } catch {
                    if kept.shares == chosen, let chosen, round.shares != chosen {
                        kept.shares = round.shares
                        save()
                    }
                    if case CloudError.changed = error { continue }
                    throw error
                }
                // A new copy may be in a new zone, which nobody watches yet.
                if copy == nil { watching = false }
            }
            for (uid, c) in chosen ?? [:] where kept.shares?[uid] == c { kept.shares?[uid] = nil }
            if kept.shares?.isEmpty == true { kept.shares = nil }
            keep(done)
            if removing == kept.removing { kept.removing = nil }
            if staying == kept.staying { kept.staying = nil }
            if taking == kept.taking { (kept.taking, self.taking) = (nil, []) }
            if remove { kept.removeTunnels = nil }
            for (ref, t) in picked where picks[ref] == t { picks[ref] = nil }
            if round.vaultProblem == nil { for (id, on) in wished where wishes[id] == on { wishes[id] = nil } }
            if config.useExits == true, !round.doc.byExits {
                // Then it is written anew, with the exits.
                upgrades = new == nil && round.config.same(as: config)
                continue
            }
            // Its key may come at any time.
            let same = withTunnels == (state.vault != nil && !removed) && kept.removeTunnels != true && wishes.isEmpty && kept.shares == nil && switches == withSwitches && !moved()
            settled = round.vaultProblem == nil && same ? round.config : nil
            return await watch()
        }
        if isOn { throw CloudError.changed }
    }

    /// With what was chosen since the round began.
    private func keep(_ state: SyncState) {
        let vault = kept.state.vault
        kept.state = state
        // The switches may have been used since.
        if withTunnels != (state.vault != nil) {
            kept.state.vault = vault
        } else if withTunnels {
            var now = state.saved ?? []
            for (id, on) in wishes { if on { now.insert(id) } else { now.remove(id) } }
            if now != saved { saved = now }
        }
        kept.state.saved = saved
        if there != state.local { there = state.local }
        if kept.allShares != shares { shares = kept.allShares }
        kept.state.links.merge(picks) { _, new in new }
        kept.state.picked.merge(picks) { _, new in new }
    }

    /// Another person's iCloud never gets these policies by itself, and this
    /// device not theirs.
    private func check(account: String) throws {
        if let old = kept.account, old != account {
            forget()
            kept.account = nil
            if link != nil {
                kept.leavesLink = true
                Task { await leaveLink() }
            }
            if !first {
                turnOff()
                problem = tr("This device uses another iCloud account now, so the sync was switched off. Switch it on to share the policies through that account.")
                throw CancellationError()
            }
        }
        kept.account = account
    }

    private func forget() {
        noTunnels()
        kept.removeTunnels = nil
        kept.state = SyncState()
        kept.state.saved = []
        (kept.shares, shares) = (nil, [:])
        (kept.ownDNS, withDNS) = (nil, true)
        (kept.removing, kept.taking, kept.staying, taking, there) = (nil, nil, nil, [], SyncLocal())
        picks = [:]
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

    /// The settings with `tunnel` of this device in the place of one that it
    /// lacks. Later rounds keep to that.
    public func use(_ tunnel: String, for missing: Missing, in config: ClientConfig) -> ClientConfig {
        guard let ref = missing.id else { return config }
        picks[ref] = tunnel
        kept.state.links[ref] = tunnel
        kept.state.picked[ref] = tunnel
        settled = nil
        save()
        let links = kept.state.links, doc = kept.state.base
        /// In the document's order, or it would change on the other devices.
        func fill(_ tunnels: inout [String], _ list: inout [Missing]?, _ item: SyncFields?) {
            guard list?.contains(where: { $0.kind == Missing.tunnel && $0.id == ref }) == true else { return }
            list?.removeAll { $0.kind == Missing.tunnel && $0.id == ref }
            if list?.isEmpty == true { list = nil }
            let order = item?.texts("tunnels") ?? []
            let behind = Set(order.drop { $0 != ref }.compactMap { links[$0] }).subtracting([tunnel])
            let at = tunnels.firstIndex(where: behind.contains) ?? tunnels.count
            if let i = tunnels.firstIndex(of: tunnel) {
                if i < at { return }
                tunnels.remove(at: i)
            }
            tunnels.insert(tunnel, at: at)
        }
        var c = config
        c.policies = c.policies.map { p in
            var p = p, tunnels = p.tunnels
            fill(&tunnels, &p.missing, doc?.policies.first { $0.text("uid") == p.uid })
            p.tunnels = tunnels
            return p
        }
        c.folders = c.folders.map { f in
            var f = f, tunnels = f.tunnels ?? []
            fill(&tunnels, &f.missing, doc?.folders.first { $0.text("name") == f.name })
            f.tunnels = tunnels.isEmpty ? nil : tunnels
            return f
        }
        c.exits = c.exits.map { e in
            var e = e, tunnels = e.tunnels
            fill(&tunnels, &e.missing, doc?.exits.first { $0.text("uid") == e.uid })
            e.tunnels = tunnels
            return e
        }
        if var g = c.global {
            var tunnels = g.tunnels ?? []
            fill(&tunnels, &g.missing, doc?.global)
            g.tunnels = tunnels.isEmpty ? nil : tunnels
            c.global = g
        }
        return c
    }

    /// The button: also what was refused before.
    public func syncNow() async {
        storagesUrgent = true
        refused = nil
        await sync()
    }

    /// The settings after an edit made here, before they are shown.
    public func prepared(_ new: ClientConfig) -> ClientConfig {
        guard isOn else { return new }
        var c = new
        c.fillUIDs()
        c.markWithin()
        return c
    }

    /// Deletes a tunnel here. The policies on the other devices keep theirs;
    /// here they say that one is missing.
    public func delete(_ tunnel: Tunnel, from config: inout ClientConfig) {
        let refs = kept.state.links.filter { $0.value == tunnel.id }.keys.sorted()
        let there = kept.state.base?.items ?? [:]
        config.removeTunnel(id: tunnel.id) { item in
            // Only where the others use it: in no other policy of theirs.
            let named = there[item]?.texts("tunnels") ?? []
            return refs.first(where: named.contains).map { Missing(kind: Missing.tunnel, id: $0, name: tunnel.name, type: tunnel.type) } ?? .elsewhere
        }
    }

    /// Away from the main thread, one after another: long rule lists make it large.
    private func save() {
        guard let file else { return }
        kept.on = isOn && !first
        kept.notes = notes
        guard kept != written else { return }
        written = kept
        writing = Task.detached { [kept, before = writing] in
            await before?.value
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(kept).write(to: file, options: .atomic)
        }
    }

    /// For tests.
    func onDisk() async { await writing?.value }
}

extension PolicySync {
    /// The app's: through iCloud, or with sample data only in memory. nil: this
    /// build cannot use iCloud.
    public static func make(demo: Bool, file: URL, settings: Settings, helper: @escaping @MainActor () -> (any HelperAPI)?, listen: @escaping () -> Void) -> PolicySync? {
        if demo {
            let safe = MemorySafe()
            return PolicySync(cloud: MemoryCloud(copy: sample(safe)), safe: safe, settings: settings, file: nil)
        }
        #if canImport(CloudKit)
        guard let cloud = ICloud(), let stored = ICloud(record: "extension-storages") else { return nil }
        let sync = PolicySync(cloud: cloud, safe: KeychainSafe(), settings: settings,
                              storages: StorageSync(cloud: stored, safe: KeychainSafe(), helper: helper), file: file, listen: listen)
        NotificationCenter.default.addObserver(forName: .extensionStorages, object: nil, queue: .main) { [weak sync] _ in
            Task { @MainActor in sync?.storagesChanged() }
        }
        // Kept for the app's life, as the sync is.
        NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak sync] _ in
            Task { @MainActor in await sync?.sync() }
        }
        return sync
        #else
        return nil
        #endif
    }

    /// Sample data: a policy of another device, with a tunnel of its own.
    private static func sample(_ safe: MemorySafe) -> Data? {
        var c = ClientConfig()
        c.tunnels = [Tunnel(id: "office", name: "Office", type: TunnelType.wireGuard, conf: "")]
        var p = Policy(id: 1, name: "Office Files")
        p.domains = ["files.example.com"]
        p.exit = "e1"
        c.policies = [p]
        var e = Exit(id: "e1", name: "Office")
        e.tunnels = ["office"]
        c.exits = [e]
        c.useExits = true
        return try? SyncRound(c, state: SyncState(), cloud: nil).doc.sealed(with: safe, key: nil)
    }
}
