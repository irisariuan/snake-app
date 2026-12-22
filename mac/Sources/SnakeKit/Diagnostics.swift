import Foundation

/// One thing the helper reported (GET /v1/logs).
public struct LogLine: Codable, Equatable, Sendable, Identifiable {
    /// Larger for a later line, also after the helper started again.
    public var seq: Int64
    public var time: Date
    public var text: String

    public var id: Int64 { seq }

    public init(seq: Int64, time: Date, text: String) {
        self.seq = seq
        self.time = time
        self.text = text
    }
}

/// The newest lines of the helper's log, the oldest first.
public struct HelperLog: Equatable, Sendable {
    public static let olderHelper = tr("the running helper is older and does not show its log; update Snake there")
    static let most = 500

    /// Whether a refusal says that the helper does not know the call; one
    /// that is managed from here words it as something not allowed.
    public static func isOlder(_ why: String) -> Bool {
        why.contains("404") || why.contains("only be done on the computer itself")
    }

    public private(set) var lines: [LogLine] = []

    public init() {}

    /// The line after which to ask for more.
    public var last: Int64 { lines.last?.seq ?? 0 }

    /// Takes the lines the helper answered to `last`.
    public mutating func add(_ new: [LogLine]) {
        guard let first = new.first else { return }
        // A helper whose clock was set back answers from its start.
        if first.seq <= last { lines = [] }
        lines += new
        if lines.count > Self.most { lines.removeFirst(lines.count - Self.most) }
    }

    /// The log as text, to send to somebody: the times as numbers, so
    /// everybody reads the same.
    public var text: String {
        lines.map { "\($0.time.formatted(.iso8601)) \($0.text)" }.joined(separator: "\n")
    }
}

/// A question for DNS (POST /v1/lookup).
public struct LookupQuestion: Codable, Equatable, Sendable {
    /// The kinds of record the helper can ask for.
    public static let types = ["A", "AAAA", "HTTPS", "CNAME", "MX", "TXT", "NS", "SOA", "SRV", "PTR", "CAA"]
    /// The way that goes past the tunnels.
    public static let direct = "direct"

    /// A name, or an address to find the name of.
    public var name: String
    public var type: String
    /// "": where the policies send it; `direct`; or a tunnel's id.
    public var via: String
    /// The DNS server's address; "": the network's, or the tunnel's own.
    public var server: String

    public init(name: String = "", type: String = "A", via: String = "", server: String = "") {
        self.name = name
        self.type = type
        self.via = via
        self.server = server
    }

    /// Without what was typed around the name: a pasted link asks for its
    /// site.
    public var trimmed: LookupQuestion {
        var q = self
        q.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.name.contains("://"), let host = URL(string: q.name)?.host(percentEncoded: false), !host.isEmpty {
            q.name = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        }
        q.server = server.trimmingCharacters(in: .whitespacesAndNewlines)
        return q
    }
}

/// What DNS answered.
public struct LookupAnswer: Codable, Equatable, Sendable {
    public static let olderHelper = tr("the running helper is older and cannot look up a name; update Snake there")

    public struct Entry: Codable, Equatable, Sendable {
        /// "answer" or "authority" (who to ask instead).
        public var section: String
        public var name: String
        public var type: String
        public var ttl: UInt32
        public var data: String

        public init(section: String = "answer", name: String, type: String, ttl: UInt32, data: String) {
            self.section = section
            self.name = name
            self.type = type
            self.ttl = ttl
            self.data = data
        }
    }

    public var name: String
    public var type: String
    public var server: String?
    /// "direct", a tunnel's id, "block" when Snake answered it itself, or
    /// "" when it could not be sent.
    public var via: String?
    public var policyName: String?
    public var rcode: String?
    public var tookMs: Double
    @NullAsEmpty public var records: [Entry] = []
    public var error: String?

    enum CodingKeys: String, CodingKey {
        case name, type, server, via, rcode, records, error
        case policyName = "policy_name"
        case tookMs = "took_ms"
    }

    public init(name: String, type: String, server: String? = nil, via: String? = nil, policyName: String? = nil,
                rcode: String? = nil, tookMs: Double = 0, records: [Entry] = [], error: String? = nil) {
        self.name = name
        self.type = type
        self.server = server
        self.via = via
        self.policyName = policyName
        self.rcode = rcode
        self.tookMs = tookMs
        self.records = records
        self.error = error
    }

    /// The records that answer the question.
    public var answers: [Entry] { records.filter { $0.section == "answer" } }

    /// Why there are none, for the person; nil when there are.
    public var problem: String? {
        if let error, !error.isEmpty { return said(error).capitalizedStart }
        switch rcode {
        case "NOERROR", nil: return answers.isEmpty ? tr("The name exists, but it has no record of this type.") : nil
        case "NXDOMAIN": return tr("There is no such name.")
        case "SERVFAIL": return tr("The DNS server could not find it out.")
        case "REFUSED": return tr("The DNS server refused to answer.")
        case let code?: return tr("The DNS server answered \(code).")
        }
    }

    /// Which way the question went, for the person.
    public func way(tunnelName: (String) -> String) -> String {
        var parts: [String] = []
        switch via ?? "" {
        case "": parts.append(tr("Not sent"))
        case "block": parts.append(tr("Answered by Snake itself"))
        case LookupQuestion.direct: parts.append(tr("Sent directly"))
        case let id: parts.append(tr("Sent through “\(tunnelName(id))”"))
        }
        if let server, !server.isEmpty, let via, !via.isEmpty { parts.append(tr("DNS server \(server)")) }
        if let policyName, !policyName.isEmpty { parts.append(tr("policy “\(policyName)”")) }
        if tookMs > 0 { parts.append(tr("\(Int(tookMs.rounded())) ms")) }
        return parts.joined(separator: " · ")
    }
}

extension LookupAnswer.Entry {
    /// How long the answer may be kept.
    public var keep: String { tr("keep \(Int(ttl)) s") }
}

private extension String {
    var capitalizedStart: String { prefix(1).uppercased() + dropFirst() }
}
