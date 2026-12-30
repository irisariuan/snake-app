import Foundation
import Observation

// Any Mac can join what is in iCloud with what the person's Windows and
// Android devices keep at their home device. The helper joins the two
// documents and has the key of the home device's (snake-core
// shared/homesync/link.go). Only the app reaches iCloud: it hands over what
// is there, and puts back what comes of it (PolicySync.joinHome).

/// How that goes (snake-core homesync.View).
public struct HomeLinkView: Codable, Equatable, Sendable {
    /// Something the person should know: both sides changed the same thing.
    public struct Note: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var at: Date?
        public var kind: String
        public var name: String?
        public var copy: String?

        public init(id: String, at: Date?, kind: String, name: String? = nil, copy: String? = nil) {
            (self.id, self.at, self.kind, self.name, self.copy) = (id, at, kind, name, copy)
        }

        public var text: String {
            let name = (name ?? "").escapingControls, copy = (copy ?? "").escapingControls
            return switch kind {
            case "policy_twice": tr("“\(name)” was changed in iCloud and on a Windows or Android device at the same time. The version from iCloud is used, and the other one is kept as “\(copy)”, switched off.")
            case "list_twice": tr("The rule list “\(name)” was changed in iCloud and on a Windows or Android device at the same time. The version from iCloud is used, and the other one is kept as “\(copy)”.")
            case "extension_twice": tr("The extension “\(name)” was changed in iCloud and on a Windows or Android device at the same time. The version from iCloud is used, and the other one is kept as “\(copy)”.")
            case "folder": SyncNotice.folder(name: name).text
            case "exit": SyncNotice.exit(name: name).text
            case "defaults": SyncNotice.defaults.text
            case "order": SyncNotice.order.text
            default: tr("Something changed on two devices at the same time. Update Snake to see what.")
            }
        }
    }

    public enum Need: Equatable, Sendable {
        /// Another device has to hand over its key, or the person begins anew.
        case key
        /// Only beginning anew helps.
        case new
        /// The home device does not let this Mac in any more.
        case pairing
        /// An older app wrote to iCloud: only the device that joined last goes on
        /// (`linkName`), and this Mac is not that one.
        case link
    }

    /// The home device's name; "": there is none.
    public var home = ""
    public var addr: String?
    public var on = false
    public var busy = false
    /// This Mac can open what is there, and hand over its key.
    public var hasKey = false
    /// When the two were joined last, and why not since.
    public var last: Date?
    public var problem: String?
    public var needs: String?
    /// Another device waits to hand over its key.
    public var keyFrom: String?
    /// Another device that joined last.
    public var linkName: String?
    /// The home device has something for iCloud, or the other way round.
    public var waiting = false
    /// The home device is this Mac.
    public var here = false
    public var notes: [Note] = []
    /// What the helper remembers of it cannot be read.
    public var fileError: String?

    enum CodingKeys: String, CodingKey {
        case home, addr, on, busy, last, problem, needs, waiting, here, notes
        case hasKey = "has_key"
        case keyFrom = "key_from"
        case linkName = "link_name"
        case fileError = "file_error"
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        home = try c.value(.home, or: "")
        addr = try c.decodeIfPresent(String.self, forKey: .addr)
        on = try c.value(.on, or: false)
        busy = try c.value(.busy, or: false)
        hasKey = try c.value(.hasKey, or: false)
        last = try c.decodeIfPresent(Date.self, forKey: .last)
        problem = try c.decodeIfPresent(String.self, forKey: .problem)
        needs = try c.decodeIfPresent(String.self, forKey: .needs)
        keyFrom = try c.decodeIfPresent(String.self, forKey: .keyFrom)
        linkName = try c.decodeIfPresent(String.self, forKey: .linkName)
        waiting = try c.value(.waiting, or: false)
        here = try c.value(.here, or: false)
        notes = try c.value(.notes, or: [])
        fileError = try c.decodeIfPresent(String.self, forKey: .fileError)
    }

    public var need: Need? {
        guard on else { return nil }
        return switch needs {
        case "key": .key
        case "new": .new
        case "pairing": .pairing
        case "link": .link
        default: nil
        }
    }

    /// This Mac joins the two, as far as the person is concerned.
    public var isLinked: Bool { on && !home.isEmpty }
}

/// What comes of joining: what iCloud should have now.
struct HomeJoined: Sendable {
    var view: HomeLinkView
    /// It went through; otherwise the view says why not.
    var joined: Bool
    /// nil: iCloud has it already.
    var doc: SyncDoc?
    var version: String
}

private struct HomeJoinQuestion: Encodable { var doc: SyncDoc, saved: [String], anew: Bool }
private struct HomeJoinAnswer: Decodable { var joined: Bool?, doc: SyncFields?, version: String? }

/// The helper's calls about it, under /v1/sync. They work also while Snake is
/// off, but for `linkHere`.
public protocol HomeLinkAPI: Sendable {
    func homeLinkCall(_ method: String, _ path: String, body: Data?, timeout: Int) async throws -> Data
}

extension HomeLinkAPI {
    public func homeLinkCall(_ method: String, _ path: String, body: Data?, timeout: Int) async throws -> Data {
        throw HelperError.refused(tr("devices cannot sync through this one"))
    }

    private func ask<T: Decodable>(_ method: String, _ path: String, body: Data? = nil, timeout: Int = 15) async throws -> T {
        let said = try await homeLinkCall(method, path, body: body, timeout: timeout)
        do {
            return try GoTime.decoder().decode(T.self, from: said)
        } catch {
            throw HelperError.badReply("\(error)")
        }
    }

    public func homeLink() async throws -> HomeLinkView { try await ask("GET", "") }

    public func setHomeLink(on: Bool) async throws -> HomeLinkView { try await ask("PUT", "", body: JSONEncoder().encode(["on": on])) }

    /// Where the home device is now.
    public func moveHomeLink(to addr: String) async throws -> HomeLinkView { try await ask("PUT", "", body: JSONEncoder().encode(["addr": addr])) }

    /// Forgets the home device and the key.
    public func endHomeLink() async throws -> HomeLinkView { try await ask("DELETE", "") }

    public func clearHomeLinkNotes() async throws -> HomeLinkView { try await ask("POST", "/notes/clear") }

    /// This Mac goes on where only one can (`Need.link`).
    /// - Parameter other: the name of the one whose place it takes; "": there is none.
    public func takeHomeLink(over other: String) async throws -> HomeLinkView {
        try await ask("PUT", "/link", body: JSONEncoder().encode(["over": other]), timeout: 40)
    }

    /// This Mac's own home device is the one.
    public func linkHere(name: String) async throws -> HomeLinkView { try await ask("POST", "/here", body: JSONEncoder().encode(["name": name])) }

    public func syncHomesNearby() async throws -> [PairServer] {
        let list: [PairServer]? = try await ask("GET", "/nearby")
        return list ?? []
    }

    /// Greets a home device, or the device that hands over its key (where nil).
    public func homeLinkPair(where place: String?, deviceName: String) async throws -> PairJoin {
        try await ask("POST", place == nil ? "/key/take" : "/pair", body: JSONEncoder().encode(PairJoinRequest(where: place ?? "", name: deviceName)), timeout: 40)
    }

    /// Returns how the link goes with it, or throws why nothing came of it.
    public func homeLinkPairAnswer(id: String, key: Bool, _ answer: PairAnswer) async throws -> HomeLinkView {
        let said = try await homeLinkCall("POST", (key ? "/key/take/" : "/pair/") + pathSegment(id) + "/answer", body: JSONEncoder().encode(answer), timeout: 60)
        if let why = (try? JSONDecoder().decode(HelperSaid.self, from: said))?.error { throw HelperError.refused(why) }
        do {
            return try GoTime.decoder().decode(HomeLinkView.self, from: said)
        } catch {
            throw HelperError.badReply("\(error)")
        }
    }

    /// Waits for a device to hand the key to.
    public func homeKeyGiveStart() async throws -> ServerPairing { try await ask("POST", "/key/give", body: JSONEncoder().encode(PairWaitRequest())) }

    public func homeKeyGiveStatus() async throws -> ServerPairing { try await ask("GET", "/key/give") }

    public func homeKeyGiveCancel(id: String) async throws { let _: ServerPairing = try await ask("POST", "/key/give/\(pathSegment(id))/cancel") }

    /// Joins what is in iCloud with what is at the home device.
    /// - Parameters:
    ///   - saved: the tunnels saved in iCloud, by the document's id. Each side
    ///     keeps its own.
    ///   - anew: what cannot be opened there is replaced.
    func joinHome(_ doc: SyncDoc, saved: [String], anew: Bool) async throws -> HomeJoined {
        // The home device may be slow to answer; the helper stops before this.
        let said = try await homeLinkCall("POST", "/link/join", body: JSONEncoder().encode(HomeJoinQuestion(doc: doc, saved: saved, anew: anew)), timeout: 40)
        do {
            let a = try JSONDecoder().decode(HomeJoinAnswer.self, from: said)
            let new = try a.doc.map { try SyncDoc.read(JSONEncoder().encode($0)) }
            return HomeJoined(view: try GoTime.decoder().decode(HomeLinkView.self, from: said), joined: a.joined == true, doc: new, version: a.version ?? "")
        } catch {
            throw HelperError.badReply("\(error)")
        }
    }

    /// iCloud has what came of it.
    func homeLinkArrived(_ version: String) async throws -> HomeLinkView { try await ask("POST", "/link/arrived", body: JSONEncoder().encode(["version": version])) }
}

/// The app's part of it. PolicySync asks it after each round with iCloud.
@MainActor
@Observable
public final class HomeLink {
    /// nil: not read yet, or the helper has none of this.
    public private(set) var view: HomeLinkView?
    /// Why the helper did not say.
    public private(set) var unread: String?
    /// Why the last joining did not get to its end, where that was not at the
    /// home device (`view.problem`).
    public private(set) var problem: String?

    @ObservationIgnored private let helper: any HomeLinkAPI
    /// The person's changes, shown at once.
    @ObservationIgnored public private(set) lazy var line = EditLine<HomeLinkView>(
        show: { [weak self] in
            guard let self, self.view != $0 else { return }
            self.view = $0
        },
        read: { [helper] in try await helper.homeLink() })
    @ObservationIgnored private var loop: Task<Void, Never>?
    /// iCloud's copy as this Mac's sync knows it, and as it was joined last.
    @ObservationIgnored private var seen: CloudTag?
    @ObservationIgnored private var joined: CloudTag?
    @ObservationIgnored private var anew = false
    /// Counts what the person did about it, and how far the joining under way
    /// knows of that.
    @ObservationIgnored private var presses = 0
    @ObservationIgnored private var heeded = 0
    /// After a failure the next tries come further and further apart.
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var notBefore = Date.distantPast

    public init(helper: any HomeLinkAPI) { self.helper = helper }

    /// Looks every few seconds: the helper hears of a change at the home device
    /// at once, and only asks this Mac's helper.
    /// While that does not help, such as without a network, it looks less often.
    /// - Parameter sync: a round with iCloud, which joins at its end.
    func start(every pause: Duration = .seconds(10), _ sync: @escaping @MainActor () async -> Void) {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            var tries = 0, next = ContinuousClock.now
            while !Task.isCancelled {
                await self?.refresh()
                if self?.isDue != true {
                    (tries, next) = (0, .now)
                } else if .now >= next {
                    await sync()
                    tries += 1
                    next = .now + min(.seconds(300), pause * (1 << min(tries, 8)))
                }
                try? await Task.sleep(for: pause, tolerance: pause / 5)
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    public func refresh() async {
        do {
            try await line.refresh()
            unread = nil
        } catch HelperError.refused(let why) where HelperError.isOlder(why) {
            unread = tr("This helper is older, and devices cannot sync through it; update it on the Helper page.")
        } catch {
            unread = error.localizedDescription
        }
    }

    /// The person did something about it: no more waiting.
    public func retry() {
        (failures, notBefore, problem) = (0, .distantPast, nil)
        presses += 1
        // Also what is the same as the last time.
        joined = nil
    }

    /// The next joining replaces what this Mac cannot open at the home device.
    public func beginAnew() {
        retry()
        anew = true
    }

    /// Off, without the person: another iCloud account (PolicySync.leaveLink).
    /// Returns whether the helper has it.
    func leave() async -> Bool {
        joined = nil
        do {
            var v = try await helper.homeLink()
            if v.isLinked { v = try await helper.setHomeLink(on: false) }
            line.took(v)
            return !v.isLinked
        } catch {
            return false
        }
    }

    private var isDue: Bool {
        guard let view, view.isLinked, Date() >= notBefore else { return false }
        return view.waiting || seen != joined || anew
    }

    /// Whether to join now, with this copy in iCloud.
    func mayJoin(_ tag: CloudTag?) -> Bool {
        seen = tag
        return isDue
    }

    /// nil: the home device could not be reached, or something is in the way
    /// there. `view` says which.
    func join(_ doc: SyncDoc, saved: [String]) async throws -> HomeJoined? {
        heeded = presses
        let new = try await helper.joinHome(doc, saved: saved, anew: anew)
        line.took(new.view)
        guard new.joined else {
            if heeded == presses { anew = false }
            problem = nil
            wait()
            return nil
        }
        return new
    }

    /// Both have the same now.
    /// - Parameters:
    ///   - tag: iCloud's copy.
    ///   - version: of what came of it, if that was put there.
    func finished(_ tag: CloudTag, version: String? = nil) async {
        // Were that lost, the helper finds out at the next joining.
        if let version, let new = try? await helper.homeLinkArrived(version) { line.took(new) }
        (failures, notBefore, problem) = (0, .distantPast, nil)
        if heeded == presses { (joined, anew) = (tag, false) }
    }

    /// - Parameter error: of iCloud, or the helper could not be asked.
    func failed(_ error: Error) {
        problem = error.localizedDescription
        wait()
    }

    private func wait() {
        // The person wants another try now.
        guard heeded == presses else { return }
        failures += 1
        notBefore = Date() + min(300, 5 * pow(2, Double(min(failures, 10))))
    }
}
