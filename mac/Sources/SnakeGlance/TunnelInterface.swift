#if canImport(Darwin)
import Darwin

/// Snake's own network interface, which exists exactly while its core
/// routes: the system takes it away with the VPN, also when the program
/// behind it ended without a word. Any process may look at the list of
/// interfaces, so the widget sees this for itself.
public enum TunnelInterface {
    /// The core's address on it (snake-core platform.Addr6; SnakeMobile's
    /// TunnelSettings). The IPv4 one, 198.18.0.1, is common to other VPN
    /// apps.
    public static let address = "fd53:6e61:6b65::1"

    /// nil when the list cannot be read.
    public static func isUp() -> Bool? {
        var wanted = in6_addr()
        guard inet_pton(AF_INET6, address, &wanted) == 1 else { return nil }
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var next = list
        while let entry = next?.pointee {
            next = entry.ifa_next
            guard entry.ifa_flags & UInt32(IFF_UP) != 0, let at = entry.ifa_addr, at.pointee.sa_family == UInt8(AF_INET6) else { continue }
            var own = at.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
            if memcmp(&own, &wanted, MemoryLayout<in6_addr>.size) == 0 { return true }
        }
        return false
    }
}
#endif
