import CryptoKit
import Foundation

/// Tells whether the helper that is running is the one inside this app.
///
/// The helper reports the SHA-256 of its own program file (`build` in
/// its status). Installing copies the app's helper byte for byte, so
/// the two values are equal exactly when the installed helper is the
/// app's own. A hash cannot say which of two helpers is newer; the app
/// carries the helper it was built with, so that is the one to install.
public enum HelperUpdate {
    /// The SHA-256 of a file in hex, or nil when it cannot be read.
    public static func build(of file: URL) -> String? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether to offer the app's helper in place of the running one.
    ///
    /// - running: the status of the helper that answers, nil when none does.
    /// - bundled: the build of the helper inside the app, nil when the app has none.
    public static func needed(running: HelperStatus?, bundled: String?) -> Bool {
        guard let running, let bundled else { return false }
        // A helper from before this check does not say what it is.
        guard let build = running.build, !build.isEmpty else { return true }
        return build.lowercased() != bundled.lowercased()
    }
}
