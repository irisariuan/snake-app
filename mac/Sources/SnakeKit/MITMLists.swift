import CryptoKit
import Foundation

#if canImport(Observation)
import Observation
#endif

/// MITM rule lists: named lines for sites, as in a policy's MITM tab, that
/// several policies can use. One can follow a web address. What that has later
/// waits for the person's yes (`waiting`), unless they accept all that comes in:
/// such a list decides whose traffic Snake opens, and what it changes in it.
public struct MITMList: Codable, Equatable, Sendable {
    public var name: String
    public var description: String?
    public var source: String?
    @NullAsEmpty public var lines: [String] = []
    /// What the address has now, when that is something else.
    public var waiting: MITMUpdate?
    /// The mark of what the person did not want: it is not offered again.
    public var skipped: String?
    /// Kept on this device (Sync/OnlyHere.swift).
    public var onlyHere: Bool?

    enum CodingKeys: String, CodingKey {
        case name, description, source, lines, waiting, skipped
        case onlyHere = "only_here"
    }

    public init(name: String, lines: [String] = []) {
        self.name = name
        self.lines = lines
    }

    /// Its rules: comments do not count.
    public var count: Int { lines.count { !$0.hasPrefix("#") } }
    public var text: String { lines.joined(separator: "\n") }
    public var tooLongToEdit: Bool { lines.count > RuleList.editMax }

    /// Where it came from, short: the site of its address.
    public var site: String? {
        guard let source, let host = URL(string: source)?.host(), !host.isEmpty else { return nil }
        return host
    }

    /// Has a new version wait for the person's yes, and reports whether it
    /// does: not when it is the one in use, or was turned down
    /// (config.MITMList.Offer in snake-core).
    @discardableResult
    public mutating func offer(_ new: MITMUpdate) -> Bool {
        waiting = nil
        if new.lines == lines {
            skipped = nil
            return false
        }
        if new.mark == skipped { return false }
        waiting = new
        return true
    }

    /// The person's yes to what waits, or their no.
    public mutating func answer(_ yes: Bool) {
        guard let new = waiting else { return }
        if yes { (lines, skipped) = (new.lines, nil) } else { skipped = new.mark }
        waiting = nil
    }

    /// What `waiting` would change.
    public var changes: MITMChanges { MITMChanges(from: lines, to: waiting?.lines ?? lines) }
}

/// A version of a list that waits.
public struct MITMUpdate: Codable, Equatable, Sendable {
    @NullAsEmpty public var lines: [String] = []
    /// Tells it apart from others. The core makes it.
    public var mark: String

    public init(lines: [String], mark: String) {
        self.lines = lines
        self.mark = mark
    }

    /// The mark of these lines, as the core makes it (config.LinesMark).
    static func mark(of lines: [String]) -> String {
        SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// How two versions of a list differ.
public struct MITMChanges: Equatable, Sendable {
    public var added: [String]
    public var removed: [String]
    /// What stays is in another order, or there more or less often. The first
    /// line that fits counts, so this matters too.
    public var reordered: Bool

    init(from old: [String], to new: [String]) {
        let was = Set(old), now = Set(new)
        added = new.filter { !was.contains($0) }
        removed = old.filter { !now.contains($0) }
        reordered = old.filter { now.contains($0) } != new.filter { was.contains($0) }
    }

    /// Sites that were left alone and no longer are.
    public var opened: Int { removed.count { $0.hasPrefix("!") } }
}

/// What the helper read from a text (config.ReadMITM).
public struct MITMListImport: Codable, Equatable, Sendable {
    public var list: MITMList
    public var mark: String
    @NullAsEmpty public var leftOut: [RuleListImport.LeftOut] = []
    public var leftOutCount: Int

    enum CodingKeys: String, CodingKey {
        case list, mark
        case leftOut = "left_out"
        case leftOutCount = "left_out_count"
    }

    public init(list: MITMList, mark: String) {
        self.list = list
        self.mark = mark
        leftOutCount = 0
    }

    /// What was left out, for the person: nil when nothing was.
    public var note: String? { RuleListImport(list: RuleList(name: ""), leftOut: leftOut, leftOutCount: leftOutCount).note }
}

/// A list in an editor.
public struct MITMListDraft: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public var list: MITMList
    /// The saved list it changes; nil: a new one.
    public var old: String?
    /// What was left out when it was read.
    public var note: String?

    public init(list: MITMList, old: String? = nil, note: String? = nil) {
        self.list = list
        self.old = old
        self.note = note
    }

    /// A new list from an address, the one the person typed and not one that
    /// the text names, or from a file (nil).
    public init(_ read: MITMListImport, name: String, source: String?) {
        var list = read.list
        if list.name.isEmpty { list.name = name }
        list.source = source
        self.init(list: list, note: read.note)
    }
}

extension HelperAPI {
    /// Reads the text of a MITM rule list. Nothing is saved.
    public func readMITMList(_ text: String) async throws -> MITMListImport {
        do {
            let data = try await interceptionCall("POST", "/v1/mitm/lists/read", body: JSONEncoder().encode(["text": text]))
            return try JSONDecoder().decode(MITMListImport.self, from: data)
        } catch HelperError.refused(let why) where HelperError.isOlder(why) {
            throw HelperError.refused(RuleList.olderHelper)
        }
    }
}

extension MITMList {
    /// It came with other lines while a version waited in `was`, or with the
    /// version that was turned down there: accepting all that comes in is no yes
    /// to these.
    func isUndecided(after was: MITMList) -> Bool {
        was.waiting != nil && was.lines != lines || was.skipped == MITMUpdate.mark(of: lines)
    }
}

extension ClientConfig {
    public func policies(usingMITMList name: String) -> [Policy] { policies.filter { $0.mitmLists.contains(name) } }

    /// The policy with the lines of its lists behind its own, as the core
    /// counts them.
    func withListLines(_ p: Policy) -> Policy {
        guard !p.mitmLists.isEmpty else { return p }
        var all = p
        all.mitm += listLines(p.mitmLists)
        return all
    }

    /// The lines of the lists with these names.
    func listLines(_ names: [String]) -> [String] {
        names.flatMap { name in mitmLists.first { $0.name == name }?.lines ?? [] }
    }

    /// The lists whose new version waits for a yes.
    public var updatesWaiting: [String] { mitmLists.filter { $0.waiting != nil }.map(\.name) }

    /// Saves a list in the place of the one named `old` (nil: a new one); the
    /// policies follow a new name. Returns why it cannot be, and then changes
    /// nothing.
    public mutating func saveMITMList(_ new: MITMList, replacing old: String?) -> String? {
        var list = new
        list.name = list.name.trimmingCharacters(in: .whitespacesAndNewlines)
        list.source = list.source?.trimmingCharacters(in: .whitespacesAndNewlines)
        if list.source?.isEmpty == true { list.source = nil }
        if list.name.isEmpty { return tr("The list needs a name.") }
        if let source = list.source, RuleListDownload.address(source) == nil {
            return tr("The web address must start with https://.")
        }
        if list.name != old, mitmLists.contains(where: { $0.name == list.name }) {
            return tr("There is a rule list named “\(list.name)” already.")
        }
        guard let old, let i = mitmLists.firstIndex(where: { $0.name == old }) else {
            (list.waiting, list.skipped) = (nil, nil)
            mitmLists.append(list)
            return nil
        }
        // What waits, and what was turned down, is about the address.
        let was = mitmLists[i]
        (list.waiting, list.skipped) = list.source == was.source ? (was.waiting, was.skipped) : (nil, nil)
        if let waiting = list.waiting { list.offer(waiting) }
        mitmLists[i] = list
        if old != list.name {
            for p in policies.indices { policies[p].mitmLists = policies[p].mitmLists.map { $0 == old ? list.name : $0 } }
        }
        return nil
    }

    /// Offers what was downloaded from the address of the list `name`, or uses
    /// it at once where the person said so for all that comes in. Not while an
    /// earlier version waits: that one is still theirs to look at.
    public mutating func offerMITMList(_ name: String, from source: String, _ read: MITMListImport) -> RuleListRefresh {
        guard let i = mitmLists.firstIndex(where: { $0.name == name && $0.source == source }) else { return .otherList }
        let was = mitmLists[i]
        let waits = mitmLists[i].offer(MITMUpdate(lines: read.list.lines, mark: read.mark))
        if intercepts.acceptsIncoming {
            if waits, was.waiting == nil { mitmLists[i].answer(true) }
            // It would come back without a question.
            if mitmLists[i].skipped == nil { mitmLists[i].skipped = was.skipped }
        }
        return waits && was != mitmLists[i] ? .changed : .same
    }

    /// The person's yes or no to the version `mark` of a list. false: that
    /// one no longer waits, so nothing was changed.
    public mutating func answerMITMList(_ name: String, mark: String, yes: Bool) -> Bool {
        guard let i = mitmLists.firstIndex(where: { $0.name == name && $0.waiting?.mark == mark }) else { return false }
        mitmLists[i].answer(yes)
        return true
    }

    /// Takes a list away. One a policy uses stays: it may say which sites are
    /// left alone.
    public mutating func removeMITMList(_ name: String) -> Bool {
        guard policies(usingMITMList: name).isEmpty else { return false }
        mitmLists.removeAll { $0.name == name }
        return true
    }
}

extension Policy {
    public mutating func use(_ on: Bool, mitmList name: String) {
        mitmLists.removeAll { $0 == name }
        if on { mitmLists.append(name) }
        settleHold()
    }
}

/// When the lists' addresses were last looked at. It is kept on this device
/// and not in the settings: each device looks for itself.
public struct MITMListTimes: Codable, Equatable, Sendable {
    private struct Look: Codable, Equatable {
        var next: Date
        /// Looks in a row that did not reach the address.
        var failed = 0
    }

    /// By address.
    private var looks: [String: Look] = [:]

    public init() {}

    public static let pause: TimeInterval = 24 * 3600
    /// After a look that did not reach the address; twice as long each time.
    public static let again: TimeInterval = 3600

    /// The lists to look at now. A time further away than the pause is from
    /// a clock that was wrong.
    public func due(_ lists: [MITMList], now: Date) -> [MITMList] {
        lists.filter { l in
            guard let source = l.source, RuleListDownload.address(source) != nil else { return false }
            guard let t = looks[source]?.next else { return true }
            return t <= now || t > now.addingTimeInterval(Self.pause)
        }
    }

    /// - Parameter answered: the address said something, also when it was
    ///   nothing of use.
    public mutating func looked(_ l: MITMList, answered: Bool, now: Date) {
        guard let source = l.source else { return }
        let failed = answered ? 0 : min((looks[source]?.failed ?? 0) + 1, 10)
        let wait = answered ? Self.pause : min(Self.again * Double(1 << (failed - 1)), Self.pause)
        looks[source] = Look(next: now.addingTimeInterval(wait), failed: failed)
    }

    /// Forgets the addresses that are gone.
    public mutating func keep(_ lists: [MITMList]) {
        let used = Set(lists.compactMap(\.source))
        looks = looks.filter { used.contains($0.key) }
    }
}

extension HelperStatus {
    /// Connections go by the policies now.
    var routes: Bool { stopped != true && offline != true && paused == nil }
}

#if canImport(SwiftUI)
/// Looks at the lists' addresses, by hand and about once a day while the app
/// is open. The app downloads, not the helper, so it follows the person's
/// policies as any other connection does.
@MainActor @Observable
public final class MITMListChecks {
    /// The lists that are being looked at, and how the last look went.
    public private(set) var working: Set<String> = []
    public var said: [String: String] = [:]
    /// The lines that were taken at once; other ones: that was refused.
    private var taken: [String: [String]] = [:]
    @ObservationIgnored private var times: MITMListTimes
    @ObservationIgnored private var round: Task<Void, Never>?
    private static let kept = "MITMListTimes"

    public init() {
        times = UserDefaults.standard.data(forKey: Self.kept).flatMap { try? JSONDecoder().decode(MITMListTimes.self, from: $0) } ?? MITMListTimes()
    }

    /// How the last look at the list went.
    func words(for list: MITMList) -> String? {
        if let lines = taken[list.name], lines != list.lines { return nil }
        return said[list.name]
    }

    /// Looks at what is due, while connections go by the policies: a look
    /// nobody asked for must not go past them. It costs nothing when nothing
    /// is due, so it can be called with each reading of the state.
    public func lookIfDue(_ host: any FollowHost) {
        guard round == nil, let s = host.status, s.routes, s.knows("mitm_lists"), !times.due(host.config.mitmLists, now: .now).isEmpty else { return }
        round = Task { [weak self, weak host] in
            defer { self?.round = nil }
            guard let self, let host else { return }
            // One after another: none of them is urgent.
            for l in self.times.due(host.config.mitmLists, now: .now) where host.status?.routes == true { await self.look(at: l, host) }
        }
    }

    public func look(at list: MITMList, _ host: any FollowHost) async {
        guard let source = list.source, let url = RuleListDownload.address(source), working.insert(list.name).inserted else { return }
        let name = list.name
        (said[name], taken[name]) = (nil, nil)
        defer { working.remove(name) }
        var answered = false
        do {
            let got = try await host.helper.readMITMList(try await RuleListDownload.text(from: url))
            answered = true
            // The settings as they are now, not as they were when it began.
            var c = host.config
            let before = c
            switch c.offerMITMList(name, from: source, got) {
            case .changed:
                // The row says when it waits.
                let now = c.mitmLists.first { $0.name == name }
                if now?.waiting == nil { taken[name] = now?.lines }
                said[name] = got.note ?? (now?.waiting != nil ? nil : tr("Refreshed"))
            case .same: said[name] = tr("Nothing new")
            case .otherList: said[name] = tr("Not refreshed: the list was changed meanwhile")
            }
            if c != before { host.change(tr("Refreshing “\(name)”")) { _ = $0.offerMITMList(name, from: source, got) } }
        } catch {
            if case HelperError.refused = error { answered = true }
            said[name] = tr("Not refreshed: \(error.localizedDescription)")
        }
        times.keep(host.config.mitmLists)
        times.looked(list, answered: answered, now: .now)
        if let data = try? JSONEncoder().encode(times) { UserDefaults.standard.set(data, forKey: Self.kept) }
    }
}
#endif
