import Foundation

/// How the filter tells its helper about a connection.
public enum LabMode: String, CaseIterable, Sendable {
    /// Lets it go on at once and only reports it.
    case report
    /// It waits for the helper when it opens.
    case askAtOpen
    /// It waits for the helper at its first data, when the filter knows
    /// its local port.
    case askAtData
}

/// Names the test app's four parts agree on. All are its own, so it
/// stands beside the real Snake app and shares nothing with it.
public enum Lab {
    public static let appID = "com.ariuan.snakelab"
    public static let tunnelID = "com.ariuan.snakelab.tunnel"
    public static let group = "group.com.ariuan.snakelab"
    public static let modeKey = "mode"

    #if canImport(Darwin)
    public static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }
    #else
    public static var folder: URL? { nil }
    #endif

    /// What the filter's helper and the test app write, and the tunnel reads.
    public static var notes: URL? { folder?.appendingPathComponent("notes.jsonl") }
    /// What the tunnel writes.
    public static var seen: URL? { folder?.appendingPathComponent("seen.jsonl") }

    /// Empties both files. Emptied, not deleted: a part that still runs
    /// has them open.
    public static func clear() {
        for url in [notes, seen].compactMap({ $0 }) where FileManager.default.fileExists(atPath: url.path) {
            truncate(url.path, 0)
        }
    }
}
