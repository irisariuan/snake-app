import Foundation
import NetworkExtension

/// The virtual interface of the tunnel extension, matching the core's
/// platform package (Addr4, Addr6, DNS4, DNS6, MTU).
///
/// Everything is routed in (the default routes) and the system's
/// resolver is the core, so the core sees every connection and every
/// name lookup and decides each one by the policies. The local network
/// stays outside: Apple's "Routing your VPN network traffic" says the
/// system routing table, which holds the local network, supersedes
/// includedRoutes.
public enum TunnelSettings {
    public static let address4 = "198.18.0.1"
    public static let mask4 = "255.255.255.252"
    public static let address6 = "fd53:6e61:6b65::1"
    public static let prefix6 = 126
    public static let mtu = 1500

    public static func make() -> NEPacketTunnelNetworkSettings {
        // There is no single server: the address is a placeholder, as
        // in Apple's own example.
        let s = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        let v4 = NEIPv4Settings(addresses: [address4], subnetMasks: [mask4])
        v4.includedRoutes = [NEIPv4Route.default()]
        s.ipv4Settings = v4
        let v6 = NEIPv6Settings(addresses: [address6], networkPrefixLengths: [NSNumber(value: prefix6)])
        v6.includedRoutes = [NEIPv6Route.default()]
        s.ipv6Settings = v6
        let dns = NEDNSSettings(servers: SystemResolvers.tunnel)
        // The empty string makes these the resolvers for every name.
        dns.matchDomains = [""]
        s.dnsSettings = dns
        s.mtu = NSNumber(value: mtu)
        return s
    }

    /// AF_INET or AF_INET6 for an IP packet, from its version field.
    public static func family(of packet: Data) -> Int32 {
        guard let first = packet.first else { return AF_INET }
        return first >> 4 == 6 ? AF_INET6 : AF_INET
    }
}
