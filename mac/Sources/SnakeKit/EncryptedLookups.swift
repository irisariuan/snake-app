import Foundation

/// The DNS server of a policy, a folder or the global settings as an
/// editor shows it: what is typed so far, which may not be a whole setting
/// yet (snake-core config.Leak: a server asked encrypted needs the name on
/// its certificate).
public struct DNSChoice: Equatable, Sendable {
    public enum Over: String, CaseIterable, Sendable {
        case plain = "", tls = "dot", https = "doh"
    }

    public var server = ""
    public var over = Over.plain
    /// The name on the server's certificate, and the path of DNS over
    /// HTTPS; empty: the usual one.
    public var name = ""
    public var path = ""

    public init() {}

    public init(_ l: Leak) {
        server = l.dnsServer ?? ""
        over = Over(rawValue: l.dnsProtocol ?? "") ?? .plain
        name = l.dnsTLSName ?? ""
        path = l.dnsDoHPath ?? ""
    }

    /// Certificate names of well-known servers (snake-core
    /// config.resolverNames): nobody needs to type these.
    static let names = [
        "9.9.9.9": "dns.quad9.net", "149.112.112.112": "dns.quad9.net", "9.9.9.11": "dns11.quad9.net",
        "1.1.1.1": "cloudflare-dns.com", "1.0.0.1": "cloudflare-dns.com",
        "8.8.8.8": "dns.google", "8.8.4.4": "dns.google",
        "94.140.14.14": "dns.adguard-dns.com", "94.140.15.15": "dns.adguard-dns.com",
        "208.67.222.222": "dns.opendns.com", "208.67.220.220": "dns.opendns.com",
        "194.242.2.2": "dns.mullvad.net",
    ]
    public var usualName: String? { Self.names[server] }

    /// Whether a server of one's own is named, which can be asked encrypted.
    public var hasServer: Bool { !server.isEmpty && server != "announced" }
    /// Encrypted is chosen, but its name is still to be typed.
    public var incomplete: Bool { hasServer && over != .plain && name.isEmpty && usualName == nil }

    /// Writes it into l, unencrypted while it is incomplete: a helper
    /// refuses half a setting.
    public func put(into l: inout Leak) {
        l.dnsServer = server.isEmpty ? nil : server
        let whole = hasServer && over != .plain && !incomplete
        l.dnsProtocol = whole ? over.rawValue : nil
        l.dnsTLSName = whole && !name.isEmpty ? name : nil
        l.dnsDoHPath = whole && over == .https && !path.isEmpty ? path : nil
    }

    /// What an editor shows for l: draft, unless l changed otherwise since
    /// (another copy was loaded, or a refused save undone).
    public static func shown(draft: DNSChoice?, _ l: Leak) -> DNSChoice {
        guard let draft else { return DNSChoice(l) }
        var with = l
        draft.put(into: &with)
        return with == l ? draft : DNSChoice(l)
    }

    /// "9.9.9.9 over TLS".
    public var text: String {
        switch over {
        case _ where !hasServer: tr("the tunnel's own")
        case .plain: server
        case .tls: tr("\(server) over TLS")
        case .https: tr("\(server) over HTTPS")
        }
    }
}
