import Foundation

/// A browser whose extension starts the snake program ("native messaging").
/// It does so only when a file of the person's account names the program and
/// the extension: "Allow This Browser" writes that file, and takes it away.
public enum HostBrowser: String, CaseIterable, Identifiable, Sendable {
    case chrome = "Chrome"
    case firefox = "Firefox"

    public var id: String { rawValue }
    public static let host = "com.ariuan.snake"
    /// The extension's ids: browser/chrome-key.txt gives Chrome's first one,
    /// for the unpacked extension, the Chrome Web Store gave the second, and
    /// browser/src/manifest.json has Firefox's.
    static let chromeIDs = ["bmhhbcfmckkhlgfnnobenpkljklacjec", "bkbgmdopoafplhgkdnkjbgpejbajccko"]
    static let firefoxID = "snake@ariuan.com"

    /// Where each looks for the file: Chrome's and Mozilla's pages on native messaging.
    /// https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging
    /// https://developer.mozilla.org/docs/Mozilla/Add-ons/WebExtensions/Native_manifests
    public func file(home: URL) -> URL {
        let folder = switch self {
        case .chrome: "Google/Chrome"
        case .firefox: "Mozilla"
        }
        return home.appendingPathComponent("Library/Application Support/" + folder + "/NativeMessagingHosts/" + Self.host + ".json")
    }

    struct Manifest: Codable, Equatable {
        var name = HostBrowser.host
        var description = "Snake"
        var path: String
        var type = "stdio"
        var allowed_origins: [String]?
        var allowed_extensions: [String]?
    }

    func manifest(_ tool: URL) -> Manifest {
        let path = tool.path(percentEncoded: false)
        return switch self {
        case .chrome: Manifest(path: path, allowed_origins: Self.chromeIDs.map { "chrome-extension://\($0)/" })
        case .firefox: Manifest(path: path, allowed_extensions: [Self.firefoxID])
        }
    }

    public func allowed(home: URL) -> Bool { FileManager.default.fileExists(atPath: file(home: home).path(percentEncoded: false)) }

    public func allow(_ tool: URL, home: URL) throws {
        let file = file(home: home)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(manifest(tool)).write(to: file, options: .atomic)
    }

    public func forbid(home: URL) throws {
        do { try FileManager.default.removeItem(at: file(home: home)) } catch CocoaError.fileNoSuchFile {}
    }

    /// The app was moved or updated: allowed browsers find the program where it is now.
    public static func renew(_ tool: URL, home: URL) {
        // macOS runs a downloaded app that was not moved from a place that is gone later.
        guard !tool.path.contains("/AppTranslocation/") else { return }
        for browser in allCases where browser.allowed(home: home) {
            let data = try? Data(contentsOf: browser.file(home: home))
            let old = data.flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }
            if old != browser.manifest(tool) { try? browser.allow(tool, home: home) }
        }
    }
}
