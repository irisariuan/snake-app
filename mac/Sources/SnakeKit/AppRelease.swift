import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A version of the Mac app on the project's releases page, made by
/// .github/workflows/mac-dmg.yml. An app built by hand has none: it
/// compares commits instead (AppUpdate).
public struct AppRelease: Equatable, Sendable {
    /// When it was built, in UTC: "20261225.1130". It is the app's
    /// CFBundleVersion and, behind "mac-", the release's tag.
    public struct Number: Comparable, Sendable, CustomStringConvertible {
        let day, time: Int
        public let description: String

        /// nil for anything else: it becomes part of an address.
        public init?(_ text: String?) {
            guard let text else { return nil }
            let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].count == 8, parts[1].count == 4,
                  parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
                  let day = Int(parts[0]), let time = Int(parts[1]) else { return nil }
            (self.day, self.time, description) = (day, time, text)
        }

        public static func < (a: Number, b: Number) -> Bool { (a.day, a.time) < (b.day, b.time) }
    }

    public let number: Number

    static let file = "Snake.dmg"
    static let tag = "mac-"

    public var download: URL {
        URL(string: "https://github.com/\(AppUpdate.repository)/releases/download/\(Self.tag)\(number)/\(Self.file)")!
    }

    static var question: URLRequest {
        var r = URLRequest(url: URL(string: "https://api.github.com/repos/\(AppUpdate.repository)/releases?per_page=100")!,
                           cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        return r
    }

    /// The newest one in GitHub's answer; nil when there is none.
    static func read(_ data: Data, status: Int) throws -> AppRelease? {
        try AppUpdate.check(status)
        struct Entry: Decodable {
            struct Asset: Decodable { var name: String; var state: String }
            var tag_name: String
            var draft: Bool
            var prerelease: Bool
            var assets: [Asset]
        }
        guard let all = try? JSONDecoder().decode([Entry].self, from: data) else {
            throw AppUpdate.Problem(text: tr("GitHub's answer could not be read."))
        }
        return all.compactMap { e -> AppRelease? in
            guard !e.draft, !e.prerelease, e.tag_name.hasPrefix(tag),
                  e.assets.contains(where: { $0.name == file && $0.state == "uploaded" }),
                  let number = Number(String(e.tag_name.dropFirst(tag.count))) else { return nil }
            return AppRelease(number: number)
        }.max { $0.number < $1.number }
    }

    /// Asks GitHub, without an account, a cookie or anything kept.
    public static func newest() async throws -> AppRelease? {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: question)
        return try read(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
