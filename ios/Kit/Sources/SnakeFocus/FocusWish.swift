import Foundation
import SnakeKit
import notify

/// What the Focus asks for now, left by the Focus filter's extension for
/// the tunnel extension, which has the routing core.
public struct FocusWish: Codable, Equatable, Sendable {
    /// ClientConfig.reference(of:) or automaticPick; nil: the Focus ended,
    /// or asks for no profile.
    public var profile: String?
    /// Tells two wishes for the same profile apart.
    public var id = UUID()

    public init(profile: String?) { self.profile = profile }

    private static let name = "com.ariuan.snake.focus"

    public static func file(_ directory: URL) -> URL { directory.appendingPathComponent("focus-wish.json") }

    public static func read(in directory: URL) -> FocusWish? {
        (try? Data(contentsOf: file(directory))).flatMap { try? JSONDecoder().decode(FocusWish.self, from: $0) }
    }

    /// Writes the wish and tells the tunnel extension. One that is not
    /// running reads it when the VPN starts.
    public func leave(in directory: URL) throws {
        try JSONEncoder().encode(self).write(to: Self.file(directory), options: .atomic)
        notify_post(Self.name)
    }

    /// Calls `changed` on the main queue after each wish that is left, for
    /// as long as this process runs.
    @MainActor
    public static func watch(_ changed: @escaping @MainActor () -> Void) {
        let first = watcher == nil
        watcher = changed
        guard first else { return }
        // Not CFNotificationCenter: that needs a run loop, which nobody
        // promises in the tunnel extension.
        var token: Int32 = 0
        notify_register_dispatch(name, &token, .main) { _ in
            Task { @MainActor in FocusWish.watcher?() }
        }
    }

    @MainActor private static var watcher: (@MainActor () -> Void)?
}

/// The profiles to choose from, read from the settings' file: the filter
/// is set up while neither the app nor the core may run.
public enum SavedProfiles {
    private struct Settings: Decodable {
        struct Profile: Decodable { var id: Int; var name: String; var uid: String? }
        /// Only this: the file also holds keys.
        var profiles: [Profile]?
    }

    /// As references (ClientConfig.reference(of:)).
    public static func references(in directory: URL) throws -> [String] {
        let data = try Data(contentsOf: directory.appendingPathComponent("client.json"))
        let settings = try JSONDecoder().decode(Settings.self, from: data)
        let config = ClientConfig()
        return (settings.profiles ?? []).map {
            var p = SnakeKit.Profile(id: $0.id, name: $0.name)
            p.uid = $0.uid
            return config.reference(of: p)
        }
    }
}
