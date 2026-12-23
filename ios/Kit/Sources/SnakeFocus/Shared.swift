import Foundation

/// Names the app and its extensions agree on.
public enum SnakeShared {
    public static let appBundleID = "com.ariuan.snake"
    public static let tunnelBundleID = "com.ariuan.snake.tunnel"
    /// The app group both belong to: the configuration file lives in
    /// its container, where the extension can read it while the app is
    /// not running.
    public static let appGroup = "group.com.ariuan.snake"

    /// Keys of the VPN configuration's providerConfiguration.
    public static let fallbackResolversKey = "fallback_resolvers"

    /// The folder of the core's files (client.json). The group
    /// container when the app has the app group, otherwise the app's
    /// own folder (a build without the entitlement; the extension then
    /// cannot see the file).
    public static func coreDirectory() -> URL {
        let fm = FileManager.default
        let base = fm.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Library/Application Support/Snake", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// True when the app group's container exists for this build.
    public static var hasGroupContainer: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) != nil
    }
}
