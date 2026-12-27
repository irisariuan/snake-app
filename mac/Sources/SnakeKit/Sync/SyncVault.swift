import Foundation

/// The tunnels that the person saves in iCloud, with their keys and sign-ins,
/// for the devices on which that is switched on. It lies in the document sealed (SyncSafe), also
/// in what a device keeps on disk; a device without the switch hands it on
/// as it is.
struct SyncVault: Codable, Equatable, Sendable {
    /// Made with it. In another vault nothing that a device remembers holds:
    /// it may have been filled by one that knew less.
    var id = ""
    /// By the document's id of the tunnel.
    var tunnels: [String: SyncFields] = [:]
    /// Tunnels deleted on a device, or taken out of iCloud: the others keep
    /// theirs, each for itself.
    var gone: Set<String> = []
    /// Made after the person took all tunnels out of iCloud: a device that
    /// slept through that puts none of them back.
    var renewed: Bool?

    static func read(_ data: Data) throws -> SyncVault {
        do { return try JSONDecoder().decode(SyncVault.self, from: data) } catch { throw SyncError.unreadable }
    }

    func data() throws -> Data { try JSONEncoder().encode(self) }
}

/// The vault as it lies in the document.
public struct SealedVault: Codable, Equatable, Sendable {
    /// The id of the key that opens it.
    public var key: String
    public var data: Data

    /// In the place of one that the person took out of iCloud: that ends it
    /// on every device, while none at all is no word about it.
    static let removed = SealedVault(key: "", data: Data())
}

/// What a device remembers of the vault.
struct VaultState: Codable, Equatable, Sendable {
    /// The vault (its id) that the next two are about.
    var vault = ""
    /// The document's tunnels that are the same here, and which one it is.
    var shared: [String: String] = [:]
    /// Those that this device has its own for (its id), or deleted one: it
    /// takes nothing from iCloud for them and puts that one not there.
    var own: [String: String] = [:]
    /// The vault after the last round that could open it.
    var last: SealedVault?
    /// The document's tunnels that were taken out, though iCloud has them
    /// again: to be said once more.
    var gone: Set<String>?
    /// There was one in iCloud, though it may not have been opened here.
    var seen = false
    /// The person switched it on since the last round.
    var fresh = false
    /// What holds if the last upload arrived without an answer (one or none).
    var sent: [VaultState] = []
}

/// This device's tunnels and those in the vault become the same.
struct VaultRound {
    private(set) var tunnels: [Tunnel]
    private(set) var links: [String: String]
    private(set) var vault: SyncVault
    /// To keep once the tunnels are saved, and once the vault is in iCloud.
    var pulled = VaultState()
    var done = VaultState()
    private(set) var notices: [SyncNotice] = []
    /// This device's tunnels that are in iCloud now.
    private(set) var saved: Set<String>

    /// - Parameters:
    ///   - saved: this device's tunnels that belong in iCloud; no other goes
    ///     there.
    ///   - wished: those of them that the person switched on since the last
    ///     round.
    ///   - renewed: the tunnels were taken out of iCloud before.
    ///   - last: the vault after the last round.
    ///   - theirs: the one in iCloud; nil: none.
    init(_ tunnels: [Tunnel], links: [String: String], picked: [String: String] = [:], saved: Set<String>, wished: Set<String> = [],
         state: VaultState, last: SyncVault?, theirs: SyncVault?, renewed: Bool = false, newID: () -> String) throws {
        self.tunnels = tunnels
        self.links = links
        vault = theirs ?? SyncVault(id: newID(), renewed: renewed ? true : nil)
        done.vault = vault.id
        let same = theirs?.id == state.vault
        // Taken out before, and back with an old copy or a device that did not
        // hear of it.
        let out = (last?.gone ?? []).union(state.gone ?? []), there = Set(vault.tunnels.keys)
        let back = vault.renewed == true && !same ? [] : out.intersection(there)
        for ref in back { vault.tunnels[ref] = nil }
        // Also in a new vault: saved again, such a tunnel is another one, as the
        // others would take this one out.
        vault.gone.formUnion(back.union(out.subtracting(there)))
        done.own = state.own.filter { same || !there.contains($0.key) }
        let last = same ? last : nil
        let shared = same ? state.shared : [:]
        // Switched on again here, and the one in iCloud was removed since:
        // what was chosen for that one does not go back by itself.
        self.saved = (state.fresh || vault.renewed == true) && !state.vault.isEmpty && !same ? saved.intersection(wished) : saved
        var deleted = Set<String>(), taken = Set<String>()

        func at(_ id: String?) -> Int? { id.flatMap { id in self.tunnels.firstIndex { $0.id == id } } }

        // Deleted or taken out elsewhere.
        for (ref, id) in state.shared where vault.gone.contains(ref) {
            done.own[ref] = id
            if !wished.contains(id) { self.saved.remove(id) }
        }
        // One that stands for a tunnel there is not another one's too.
        for (ref, id) in shared where vault.tunnels[ref] != nil && links[ref] == id && self.saved.contains(id) { taken.insert(id) }
        // Those with a link first: the others may look the same.
        let refs = vault.tunnels.keys.sorted { (at(links[$0]) == nil ? 1 : 0, $0) < (at(links[$1]) == nil ? 1 : 0, $1) }
        for ref in refs {
            guard let fields = vault.tunnels[ref] else { continue }
            guard let there = Tunnel(shared: fields) else { throw SyncError.unreadable }
            if let id = shared[ref] {
                // Another one may stand for it now: that is no edit of it.
                guard let i = at(id), links[ref] == id else {
                    vault.tunnels[ref] = nil
                    vault.gone.insert(ref)
                    deleted.insert(ref)
                    continue
                }
                // Taken out of iCloud here.
                guard self.saved.contains(id) else {
                    vault.tunnels[ref] = nil
                    vault.gone.insert(ref)
                    deleted.insert(ref)
                    done.own[ref] = id
                    continue
                }
                taken.insert(self.tunnels[i].id)
                let was = last?.tunnels[ref].flatMap(Tunnel.init(shared:))
                merge(ref, i, was: was, there: there)
                done.shared[ref] = id
            } else if done.own[ref] == nil {
                let i = at(links[ref]) ?? self.tunnels.firstIndex { !taken.contains($0.id) && $0.opensTheSame(there) }
                    ?? self.tunnels.firstIndex { !taken.contains($0.id) && $0.isNamed(as: there) }
                if let i {
                    let id = self.tunnels[i].id
                    // Only chosen in its place.
                    if picked[ref] == id, !self.tunnels[i].opensTheSame(there) { continue }
                    self.links[ref] = id
                    if self.tunnels[i].opensTheSame(there), !taken.contains(id) {
                        merge(ref, i, was: nil, there: there)
                        done.shared[ref] = id
                        self.saved.insert(id)
                    } else {
                        done.own[ref] = id
                        // Chosen just now, it goes there as one more.
                        if !wished.contains(id), !taken.contains(id) {
                            self.saved.remove(id)
                            notices.append(.tunnelApart(name: self.tunnels[i].name))
                        }
                    }
                    taken.insert(id)
                } else {
                    var new = there
                    new.id = newID()
                    new.name = free(there.name, type: there.type, but: new.id)
                    self.tunnels.append(new)
                    self.links[ref] = new.id
                    taken.insert(new.id)
                    if new.name != there.name { put(new, since: there, at: ref) }
                    done.shared[ref] = new.id
                    self.saved.insert(new.id)
                }
            }
        }
        self.saved.formIntersection(self.tunnels.map(\.id))
        let has = Set(done.shared.values)
        for t in self.tunnels where self.saved.contains(t.id) && !has.contains(t.id) {
            let known = self.links.filter { $0.value == t.id }.keys.sorted()
            let ref = known.first { r in
                vault.tunnels[r] == nil && !vault.gone.contains(r) && done.own[r] != t.id && (picked[r] != t.id || shared[r] == t.id)
            } ?? newID()
            self.links[ref] = t.id
            vault.tunnels[ref] = t.shared
            done.shared[ref] = t.id
        }
        pulled = done
        // Not one that was saved again since.
        let unsaid = out.subtracting(theirs?.gone ?? []).subtracting(vault.renewed == true && !same ? there : [])
        pulled.gone = unsaid.isEmpty ? nil : unsaid
        // An empty vault may not go to iCloud.
        done.gone = vault.tunnels.isEmpty && !vault.gone.isEmpty ? vault.gone : nil
        for ref in deleted { pulled.shared[ref] = shared[ref] }
        pulled.shared = pulled.shared.filter { theirs?.tunnels[$0.key] != nil }
    }

    /// One that this device and iCloud have. Whether it is switched on is up
    /// to each device.
    private mutating func merge(_ ref: String, _ i: Int, was: Tunnel?, there: Tunnel) {
        let mine = tunnels[i], base = was ?? there
        func changed(_ a: Tunnel, _ b: Tunnel) -> Bool { !a.opensTheSame(b) || a.fastHop != b.fastHop }
        // How it connects is one part: a key belongs to its address.
        if changed(there, mine) {
            if changed(there, base) || was == nil {
                if changed(mine, base) { notices.append(.tunnel(name: mine.name)) }
                (tunnels[i].type, tunnels[i].conf, tunnels[i].fastHop) = (there.type, there.conf, there.fastHop)
                (tunnels[i].username, tunnels[i].password) = (there.username, there.password)
            }
        }
        if there.name != mine.name, there.name != base.name || was == nil {
            tunnels[i].name = free(there.name, type: tunnels[i].type, but: mine.id)
        }
        put(tunnels[i], since: there, at: ref)
    }

    /// What `t` has other than `there`; the rest stays as iCloud has it, also
    /// what this app does not know.
    private mutating func put(_ t: Tunnel, since there: Tunnel, at ref: String) {
        let new = t.shared, old = there.shared
        for k in Set(new.keys).union(old.keys) where k != "enabled" && new[k] != old[k] { vault.tunnels[ref]?[k] = new[k] }
    }

    /// Two tunnels of a kind never have the same name.
    private func free(_ name: String, type: String, but id: String) -> String {
        var out = name, n = 2
        while tunnels.contains(where: { $0.id != id && $0.type == type && Tunnel.nameKey($0.name) == Tunnel.nameKey(out) }) {
            out = "\(name) \(n)"
            n += 1
        }
        return out
    }
}

extension Tunnel {
    fileprivate var shared: SyncFields { SyncFields(of: self).without(["id"]) }

    fileprivate init?(shared: SyncFields) {
        guard let t = try? shared.merging(["id": .string("")], uniquingKeysWith: { _, new in new }).decoded(Tunnel.self) else { return nil }
        self = t
    }

    fileprivate func isNamed(as t: Tunnel) -> Bool {
        type == t.type && Tunnel.nameKey(name) == Tunnel.nameKey(t.name)
    }

    fileprivate func opensTheSame(_ t: Tunnel) -> Bool {
        type == t.type && conf == t.conf && (username ?? "") == (t.username ?? "") && (password ?? "") == (t.password ?? "")
    }
}
