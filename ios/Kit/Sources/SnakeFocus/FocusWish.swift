import Foundation
import SnakeKit

/// What the Focus asks for now, left by the Focus filter's extension for
/// the tunnel extension, which has the routing core.
public struct FocusWish: Codable, Equatable, Sendable {
    /// ClientConfig.reference(of:) or automaticPick; nil: the Focus ended,
    /// or asks for no profile.
    public var profile: String?
    /// Tells two wishes for the same profile apart.
    public var id = UUID()

    public init(profile: String?) { self.profile = profile }

    private static let name = "com.ariuan.snake.focus" as CFString

    public static func file(_ directory: URL) -> URL { directory.appendingPathComponent("focus-wish.json") }

    public static func read(in directory: URL) -> FocusWish? {
        (try? Data(contentsOf: file(directory))).flatMap { try? JSONDecoder().decode(FocusWish.self, from: $0) }
    }

    /// Writes the wish and tells the tunnel extension. One that is not
    /// running reads it when the VPN starts.
    public func leave(in directory: URL) throws {
        try JSONEncoder().encode(self).write(to: Self.file(directory), options: .atomic)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(Self.name), nil, nil, true)
    }

    /// Calls `changed` on the main queue after each wish that is left, for
    /// as long as this process runs.
    @MainActor
    public static func watch(_ changed: @escaping @MainActor () -> Void) {
        let first = watcher == nil
        watcher = changed
        guard first else { return }
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            Task { @MainActor in FocusWish.watcher?() }
        }, name, nil, .deliverImmediately)
    }

    @MainActor private static var watcher: (@MainActor () -> Void)?
}

/// The profiles to choose from, read from the settings' file: the filter
/// is set up while neither the app nor the core may run.
public enum SavedProfiles {
    private struct Settings: Decodable {
        struct Profile: Decodable { var id: Int; var name: String }
        /// Only this: the file also holds keys.
        var profiles: [Profile]?
    }

    /// As references (ClientConfig.reference(of:)).
    public static func references(in directory: URL) throws -> [String] {
        let data = try Data(contentsOf: directory.appendingPathComponent("client.json"))
        let settings = try JSONDecoder().decode(Settings.self, from: data)
        let config = ClientConfig()
        return (settings.profiles ?? []).map { config.reference(of: SnakeKit.Profile(id: $0.id, name: $0.name)) }
    }
}
