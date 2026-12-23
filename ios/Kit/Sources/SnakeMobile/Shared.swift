@_exported import SnakeFocus
@_exported import SnakeKit
import Foundation

/// The resolvers direct name lookups go to when the system does not
/// say which ones the network uses (see PacketTunnelProvider).
public enum FallbackResolvers {
    public static let standard = ["1.1.1.1", "8.8.8.8"]

    /// "1.1.1.1, 9.9.9.9" gives the addresses; nil when a part is not an address.
    public static func parse(_ text: String) -> [String]? {
        var out: [String] = []
        for part in text.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            let s = String(part)
            guard isAddress(s) else { return nil }
            out.append(s)
        }
        return out
    }

    static func isAddress(_ s: String) -> Bool {
        var a4 = in_addr()
        var a6 = in6_addr()
        return inet_pton(AF_INET, s, &a4) == 1 || inet_pton(AF_INET6, s, &a6) == 1
    }
}
