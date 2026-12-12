import CSnakeSystem
import Foundation

/// The resolvers the system uses right now.
///
/// The tunnel points the system's resolver at the core, so every name
/// lookup is seen. Lookups that then leave directly must go to the
/// resolvers of the real network, and those have to be read before the
/// tunnel's own settings replace them. Apple has no call for this in
/// its frameworks; the BSD resolver library answers it.
public enum SystemResolvers {
    public static func read() -> [String] {
        var buf = [CChar](repeating: 0, count: 1024)
        let n = snake_resolvers(&buf, Int32(buf.count))
        guard n > 0 else { return [] }
        return String(cString: buf).split(separator: "\n").map(String.init)
    }

    /// The addresses the tunnel gives the system as its resolver (the
    /// core's platform.DNS4 and DNS6).
    public static let tunnel = ["198.18.0.2", "fd53:6e61:6b65::2"]

    /// What to hand the core: the system's resolvers without the
    /// tunnel's own, or the fallback when nothing else is left.
    public static func usable(system: [String], fallback: [String]) -> [String] {
        let real = system.filter { !tunnel.contains($0.lowercased()) }
        return real.isEmpty ? fallback : real
    }
}
