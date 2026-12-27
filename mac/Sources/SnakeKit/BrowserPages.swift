import Foundation

// What pages load, as Snake's browser extension tells it once the person has
// switched that on in the extension (snake-core daemon/browserpages.go).

public struct BrowserPages: Codable, Equatable, Sendable {
    /// The page that loaded last first.
    @NullAsEmpty public var pages: [BrowserPage] = []
    /// An extension sends full requests while live traffic is on.
    public var full: Bool?
}

public struct BrowserPage: Codable, Equatable, Identifiable, Sendable {
    public var id: UInt64
    public var page: String
    public var app: AppInfo
    /// When it last loaded something.
    public var time: Date
    public var servers: Int
    /// How many of them did not answer.
    public var failed: Int
    /// The servers; a list leaves them out.
    public var asked: [BrowserServer]?

    /// "Safari · 12 servers · 1 failed"
    public var detail: String {
        var parts = app.shownName.isEmpty ? [] : [app.shownName]
        parts.append(servers == 1 ? tr("1 server") : tr("\(servers) servers"))
        if failed > 0 { parts.append(tr("\(failed) failed")) }
        return parts.joined(separator: " · ")
    }
}

/// A server that a page asked, and how the browser's connections to it go now.
public struct BrowserServer: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    public var ip: String?
    public var count: Int
    /// The browser's word for what went wrong with the last request.
    public var error: String?
    /// One of PolicyWay's states, and its phrase.
    public var state: String
    public var text: String
    public var policyID: Int?
    public var policy: String?
    public var rule: String?
    /// Snake's own reason for the error, if the way there failed.
    public var why: String?

    enum CodingKeys: String, CodingKey {
        case name, ip, count, error, state, text, policy, rule, why
        case policyID = "policy_id"
    }

    public var id: String { name }

    /// "Blocked · Work", "Not tunnelled".
    public var way: String {
        let way = text.isEmpty ? tr("Paused") : said(text)
        return policy.map { $0.isEmpty ? way : way + " · " + $0 } ?? way
    }

    /// Why it failed, Snake's own reason first. nil: it did not.
    public var problem: String? {
        guard let error, !error.isEmpty else { return nil }
        if state == "block" { return tr("Snake blocked it.") }
        if let why, !why.isEmpty { return said(why).escapingControls }
        return tr("The browser says: \(error.escapingControls)")
    }

    /// The same as a connection, for "Add … to…": only its site or address.
    public func record(of page: BrowserPage) -> FlowRecord {
        let address = name.contains(":") || name.split(separator: ".").count == 4 && name.allSatisfy { $0.isNumber || $0 == "." }
        return FlowRecord(time: page.time, network: "tcp", app: AppInfo(), dst: address ? (name.contains(":") ? "[\(name)]:443" : "\(name):443") : "",
                          name: address ? nil : name,
                          verdict: Verdict(action: state, policy: policyID, policyName: policy, rule: rule, matched: policyID != nil || state == "block"),
                          via: "")
    }
}

extension HelperAPI {
    private func ask<T: Decodable>(_ method: String, _ path: String) async throws -> T {
        let said = try await extensionCall(method, "/v1/browser/pages" + path, body: nil)
        do { return try GoTime.decoder().decode(T.self, from: said) } catch { throw HelperError.badReply("\(error)") }
    }

    public func browserPages() async throws -> BrowserPages { try await ask("GET", "") }
    public func browserPage(_ id: UInt64) async throws -> BrowserPage { try await ask("GET", "/\(id)") }
    public func clearBrowserPages() async throws -> BrowserPages { try await ask("DELETE", "") }
}
