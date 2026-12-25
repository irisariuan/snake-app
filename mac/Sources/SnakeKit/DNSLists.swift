import Foundation

/// The lists behind "block DNS over HTTPS" and the canary names, for the whole
/// device (config.DNSLists in snake-core). A list that is nil is the built-in
/// one, which grows with new versions of Snake; an empty one has nothing. An
/// entry a line; one that starts with # is a comment, or switched off.
public struct DNSLists: Codable, Equatable, Sendable {
    public var dohDomains: [String]?
    public var dohAddresses: [String]?
    public var canaryDomains: [String]?

    enum CodingKeys: String, CodingKey {
        case dohDomains = "doh_domains"
        case dohAddresses = "doh_addresses"
        case canaryDomains = "canary_domains"
    }

    public init() {}

    public var isEmpty: Bool { self == DNSLists() }

    /// One of the three.
    public enum Kind: CaseIterable, Sendable {
        case names, addresses, canary

        public var path: WritableKeyPath<DNSLists, [String]?> & Sendable {
            switch self {
            case .names: \.dohDomains
            case .addresses: \.dohAddresses
            case .canary: \.canaryDomains
            }
        }
    }
}

/// The lists in an editor, as text.
public struct DNSListsDraft: Equatable, Sendable {
    public var texts: [DNSLists.Kind: String]
    private let opened: [DNSLists.Kind: String]
    private let preset: [DNSLists.Kind: String]

    public init(_ saved: DNSLists?, preset: DNSLists) {
        func text(_ l: DNSLists, _ k: DNSLists.Kind) -> String? { l[keyPath: k.path].map { $0.joined(separator: "\n") } }
        self.preset = Dictionary(uniqueKeysWithValues: DNSLists.Kind.allCases.map { ($0, text(preset, $0) ?? "") })
        texts = self.preset
        for k in DNSLists.Kind.allCases { if let mine = saved.flatMap({ text($0, k) }) { texts[k] = mine } }
        opened = texts
    }

    public func isPreset(_ k: DNSLists.Kind) -> Bool { texts[k] == preset[k] }
    public mutating func usePreset(_ k: DNSLists.Kind) { texts[k] = preset[k] }

    /// How many entries count.
    public func count(_ k: DNSLists.Kind) -> Int {
        (texts[k] ?? "").split(whereSeparator: \.isNewline).count {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return !line.isEmpty && !line.hasPrefix("#")
        }
    }

    /// The lists that were changed here, for the helper to check; nil when none was.
    public var changed: DNSLists? {
        var l = DNSLists()
        for k in DNSLists.Kind.allCases where texts[k] != opened[k] {
            l[keyPath: k.path] = (texts[k] ?? "").split(whereSeparator: \.isNewline).map(String.init)
        }
        return l.isEmpty ? nil : l
    }

    /// Puts what the helper made of `changed` in the settings. The other lists
    /// stay as they are there, also when they were changed elsewhere meanwhile.
    public static func put(_ checked: DNSLists, of changed: DNSLists, in c: inout ClientConfig) {
        var l = c.dnsLists ?? DNSLists()
        for k in DNSLists.Kind.allCases where changed[keyPath: k.path] != nil { l[keyPath: k.path] = checked[keyPath: k.path] }
        c.dnsLists = l.isEmpty ? nil : l
    }
}

extension HelperAPI {
    /// The built-in lists.
    public func presetDNSLists() async throws -> DNSLists {
        try JSONDecoder().decode(DNSLists.self, from: await interceptionCall("GET", "/v1/dns/lists", body: nil))
    }

    /// The lists as the settings keep them: checked, and without those that
    /// are the built-in ones. Nothing is saved.
    public func checkDNSLists(_ l: DNSLists) async throws -> DNSLists {
        try JSONDecoder().decode(DNSLists.self, from: await interceptionCall("POST", "/v1/dns/lists", body: JSONEncoder().encode(l)))
    }
}
