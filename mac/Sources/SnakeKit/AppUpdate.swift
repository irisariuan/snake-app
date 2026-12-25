import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Whether the code on GitHub is newer than this app, for an app built by
/// hand: what counts is the commit it was built from (Info.plist
/// SnakeCommit, written by scripts/bundle.sh). A downloaded one updates
/// itself (AppRelease).
public struct AppUpdate: Codable, Equatable, Sendable {
    /// The commit this was found for.
    public var commit: String
    public var checked: Date
    /// So many changes on GitHub's main are not in this app.
    public var changes: Int

    public init(commit: String, checked: Date = Date(), changes: Int) {
        (self.commit, self.checked, self.changes) = (commit, checked, changes)
    }

    public static let repository = "irisariuan/snake-app"
    /// How often the app looks by itself.
    public static let every: TimeInterval = 24 * 3600

    /// A commit's full id, or nil for anything else: it becomes part of an
    /// address.
    public static func commit(_ text: String?) -> String? {
        guard let text, text.count == 40, text.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return text.lowercased()
    }

    /// Where a person reads what changed.
    public static func page(_ commit: String) -> URL {
        URL(string: "https://github.com/\(repository)/compare/\(commit)...main")!
    }

    /// The question to GitHub. Page 2: only the first page carries every
    /// changed file with its text, which can be megabytes.
    static func question(_ commit: String) -> URLRequest {
        var r = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/compare/\(commit)...main?per_page=1&page=2")!,
                           cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        return r
    }

    /// Throws unless GitHub answered with what was asked for.
    public static func check(_ status: Int) throws {
        switch status {
        case 200: break
        case 403, 429: throw Problem(text: tr("GitHub answers no more questions from this network for now. Try again in an hour."))
        default: throw Problem(text: tr("GitHub answered with an error (\(status))."))
        }
    }

    /// Reads GitHub's answer.
    static func read(_ data: Data, status: Int, commit: String, now: Date = Date()) throws -> AppUpdate {
        if status == 404 { throw Problem(text: tr("GitHub does not know the version this app was built from.")) }
        try check(status)
        struct Answer: Decodable { var ahead_by: Int }
        guard let a = try? JSONDecoder().decode(Answer.self, from: data), a.ahead_by >= 0 else {
            throw Problem(text: tr("GitHub's answer could not be read."))
        }
        return AppUpdate(commit: commit, checked: now, changes: a.ahead_by)
    }

    public struct Problem: LocalizedError {
        let text: String
        public var errorDescription: String? { text }
    }

    /// Asks GitHub, without an account, a cookie or anything kept.
    public static func look(_ commit: String) async throws -> AppUpdate {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: question(commit))
        return try read(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0, commit: commit)
    }

    /// Whether it is time to look again. A clock set back counts as time.
    public static func due(_ last: Date?, now: Date = Date()) -> Bool {
        guard let last else { return true }
        return last > now || now.timeIntervalSince(last) >= every
    }

    public var text: String {
        switch changes {
        case 0: tr("This app is up to date.")
        case 1: tr("A newer Snake is on GitHub, with 1 change.")
        default: tr("A newer Snake is on GitHub, with \(changes) changes.")
        }
    }
}
