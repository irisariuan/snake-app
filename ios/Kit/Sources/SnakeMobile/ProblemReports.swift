import Foundation

/// What the app tells its tunnel extension about notifications, in the
/// app group's settings: the extension watches (the app may be closed),
/// the app asks for the permission and knows the words in its language.
public struct ProblemReports {
    private let store: UserDefaults?

    public init() { self.init(store: UserDefaults(suiteName: SnakeShared.appGroup)) }

    init(store: UserDefaults?) { self.store = store }

    /// The person's switch.
    public var isOn: Bool {
        get { store?.object(forKey: "notifyAboutProblems") as? Bool ?? true }
        nonmutating set { store?.set(newValue, forKey: "notifyAboutProblems") }
    }

    /// The system allows it, as the app last saw. The extension leaves
    /// the system's notification center alone until then.
    public var isAllowed: Bool {
        get { store?.bool(forKey: "notificationsAllowed") ?? false }
        nonmutating set { if newValue != isAllowed { store?.set(newValue, forKey: "notificationsAllowed") } }
    }

    /// Snake stopped by itself, and the notification about it is out or waiting.
    public var stopTold: Bool {
        get { store?.bool(forKey: "stopTold") ?? false }
        nonmutating set { if newValue != stopTold { store?.set(newValue, forKey: "stopTold") } }
    }

    public var watch: ProblemWatch {
        get { read("problemWatch") ?? ProblemWatch() }
        nonmutating set { store?.set(try? JSONEncoder().encode(newValue), forKey: "problemWatch") }
    }

    /// The app writes the words down in its language: the extension's
    /// bundle has no translations.
    public func writeWords() {
        var all: [String: ProblemWords] = ["off": .off]
        for kinds in Self.sets { all[Self.name(kinds)] = ProblemWords(kinds) }
        guard read("problemWords") != all else { return }
        store?.set(try? JSONEncoder().encode(all), forKey: "problemWords")
    }

    public func words(_ kinds: Set<ProblemWatch.Kind>) -> ProblemWords { written(Self.name(kinds)) ?? ProblemWords(kinds) }
    public var offWords: ProblemWords { written("off") ?? .off }

    private func written(_ name: String) -> ProblemWords? {
        let all: [String: ProblemWords]? = read("problemWords")
        return all?[name]
    }

    private func read<T: Decodable>(_ key: String) -> T? {
        store?.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    /// Every set of problems the extension can meet.
    static let sets: [Set<ProblemWatch.Kind>] = [ProblemWatch.Kind.direct, .blocked, .backup, .extension]
        .reduce([[]]) { all, kind in all + all.map { $0.union([kind]) } }
        .filter { !$0.isEmpty }

    static func name(_ kinds: Set<ProblemWatch.Kind>) -> String { kinds.map(\.rawValue).sorted().joined(separator: "+") }
}

extension ProblemWords {
    /// The VPN went off, and not by the person.
    static var off: ProblemWords {
        ProblemWords(title: tr("Snake Has Stopped"), text: tr("Your policies and tunnels do not work until it is on again."))
    }
}
