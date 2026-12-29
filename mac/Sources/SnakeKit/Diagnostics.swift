import Foundation

/// One thing the helper reported (GET /v1/logs).
public struct LogLine: Codable, Equatable, Sendable, Identifiable {
    /// Larger for a later line, also after the helper started again.
    public var seq: Int64
    public var time: Date
    public var text: String

    public var id: Int64 { seq }

    /// The text without what could pass for another line or turn the
    /// writing around: part of it can come from elsewhere.
    public var shown: String { text.escapingControls }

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

    public private(set) var lines: [LogLine] = []
    /// The log as text, to send to somebody: the times as numbers, so
    /// everybody reads the same. Kept, as a page asks for it often.
    public private(set) var text = ""

    public init() {}

    /// The line after which to ask for more.
    public var last: Int64 { lines.last?.seq ?? 0 }

    /// Takes the lines the helper answered to `after`, unless others came
    /// meanwhile.
    public mutating func add(_ new: [LogLine], after: Int64) {
        guard after == last, let first = new.first else { return }
        // A helper whose clock was set back answers from its start.
        if first.seq <= last { lines = [] }
        lines += new
        if lines.count > Self.most { lines.removeFirst(lines.count - Self.most) }
        text = lines.map { "\($0.time.formatted(.iso8601)) \($0.shown)" }.joined(separator: "\n")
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

    /// What the choice of way means, before it is asked.
    public var footer: String {
        switch via {
        case "": tr("Asked as a program Snake does not know would ask: rules for single apps do not count. So a name can go out directly here that goes through a tunnel from the app itself.")
        case Self.direct: tr("Sent past your tunnels: the network and its DNS server see the name.")
        default: tr("Sent through this tunnel only.")
        }
    }

    /// Without what was typed around the name: a pasted link asks for its
    /// site, and a name in other letters for the form DNS knows.
    public var trimmed: LookupQuestion {
        var q = self
        q.name = Self.host(name.trimmingCharacters(in: .whitespacesAndNewlines))
        q.server = server.trimmingCharacters(in: .whitespacesAndNewlines)
        return q
    }

    private static func host(_ typed: String) -> String {
        var name = typed
        if let scheme = name.range(of: "://") {
            name = String(name[scheme.upperBound...])
        } else if name.lowercased().hasSuffix(".arpa") || name.lowercased().hasSuffix(".arpa.") {
            // A part of a network's reverse zone has a "/" in its name (RFC 2317).
            return name
        }
        name = String(name.prefix { !"/?#".contains($0) })
        if let user = name.lastIndex(of: "@") { name = String(name[name.index(after: user)...]) }
        if name.hasPrefix("["), let end = name.firstIndex(of: "]") {
            name = String(name[name.index(after: name.startIndex)..<end])
        } else {
            // One colon: a port. An IPv6 address has more.
            let parts = name.split(separator: ":", omittingEmptySubsequences: false)
            if parts.count == 2, parts[1].allSatisfy(\.isNumber) { name = String(parts[0]) }
        }
        guard !name.allSatisfy(\.isASCII),
              let dns = URLComponents(string: "https://" + name)?.encodedHost, !dns.isEmpty, !dns.contains("%"),
              dns.allSatisfy(\.isASCII) else { return name }
        return dns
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
    /// There is more than `records` holds, or a part that cannot be read.
    public var cut: Bool?
    public var error: String?

    enum CodingKeys: String, CodingKey {
        case name, type, server, via, rcode, records, cut, error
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
    /// Those that say which server knows the names there.
    public var others: [Entry] { records.filter { $0.section != "answer" } }

    /// Why there are none, for the person; nil when there are.
    public var problem: String? {
        if let error, !error.isEmpty { return said(error).capitalizedStart }
        if via == "block", rcode == "NXDOMAIN" { return tr("Snake itself answered that there is no such name.") }
        switch rcode {
        case "NOERROR", nil:
            guard answers.isEmpty else { return nil }
            return cut == true ? tr("The answer could not be read.") : tr("The name exists, but it has no record of this type.")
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
    public var shownName: String { name.escapingControls }
    public var shownData: String { data.escapingControls }
}

private extension String {
    var capitalizedStart: String { prefix(1).uppercased() + dropFirst() }
}

extension String {
    /// Line breaks and other characters that do not show, written out.
    public var escapingControls: String {
        let odd: (Unicode.Scalar) -> Bool = {
            switch $0.properties.generalCategory {
            // What joins emoji, and letters of Persian, belongs to the text.
            case .format where $0.value == 0x200C || $0.value == 0x200D: false
            case .control, .format, .lineSeparator, .paragraphSeparator: true
            default: false
            }
        }
        guard unicodeScalars.contains(where: odd) else { return self }
        return unicodeScalars.map { odd($0) ? "\\u{" + String($0.value, radix: 16) + "}" : String($0) }.joined()
    }
}
