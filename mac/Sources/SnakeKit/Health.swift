import Foundation

/// What the helper's checks of a tunnel found (snake-core daemon/health.go).
public struct TunnelHealth: Codable, Equatable, Sendable {
    public var checked: Date
    public var ok: Bool
    /// So many checks in a row got no answer that a policy's other tunnels
    /// go first.
    public var down: Bool?
    /// Why the last check got no answer.
    public var error: String?
    /// How long an answer takes, in milliseconds.
    public var rttMs: Double?
    /// How fast downloads through it are, in Mbit/s, while a policy goes by
    /// that.
    public var mbps: Double?
    /// How the internet sees the tunnel's connections: the address, and
    /// the country's code of two letters.
    public var exitIP: String?
    public var country: String?
    public var countryError: String?

    enum CodingKeys: String, CodingKey {
        case checked, ok, down, error, country, mbps
        case rttMs = "rtt_ms"
        case exitIP = "exit_ip"
        case countryError = "country_error"
    }

    public init(checked: Date = Date(), ok: Bool = true) {
        (self.checked, self.ok) = (checked, ok)
    }

    public static let olderHelper = tr("the running helper is older and cannot check a tunnel; update Snake there")

    /// One line for the tunnel's row.
    public var text: String {
        if let error, !error.isEmpty {
            // No fault: it leads to its server's own network alone.
            if error == "the tunnel does not lead to the internet" { return ServerView.sentence(error) }
            return down == true ? tr("Nothing answers through it: \(said(error))") : tr("No answer to the last check: \(said(error))")
        }
        var parts: [String] = []
        if let rttMs { parts.append(tr("Answers in \(max(1, Int(rttMs.rounded()))) ms")) }
        if let mbps, mbps > 0 {
            let shown = max(mbps, 0.1).formatted(.number.precision(.fractionLength(mbps < 9.95 ? 1 : 0)))
            parts.append(tr("downloads at \(shown) Mbit/s"))
        }
        if let country, !country.isEmpty {
            parts.append(tr("comes out in \(Country.name(country))") + (exitIP.map { " (\($0))" } ?? ""))
        } else if let countryError, !countryError.isEmpty {
            parts.append(tr("country not known"))
        }
        return parts.joined(separator: " · ")
    }
}

extension TunnelStatus {
    /// What to show of its health: nothing while it does not run or was
    /// not checked yet.
    public var healthText: String? {
        guard running, !isRestarting, let text = health?.text, !text.isEmpty else { return nil }
        return text
    }
}

/// Countries by their codes of two letters.
public enum Country {
    /// Its name in the app's language, or the code itself.
    public static func name(_ code: String, in locale: Locale = .current) -> String {
        locale.localizedString(forRegionCode: code) ?? code
    }

    /// All there are to choose from, by name. keeping is in it even if the
    /// system does not know it.
    public static func all(keeping: String? = nil) -> [(code: String, name: String)] {
        guard let keeping, !keeping.isEmpty, !known.contains(where: { $0.code == keeping }) else { return known }
        return known + [(keeping, name(keeping))]
    }

    /// Sorting them takes a while: once.
    private static let known = list(in: .current)

    static func list(in locale: Locale) -> [(code: String, name: String)] {
        Locale.Region.isoRegions.map(\.identifier).filter { $0.count == 2 && $0.allSatisfy { ("A"..."Z").contains($0) } }
            .map { ($0, name($0, in: locale)) }
            .sorted { $0.1.compare($1.1, locale: locale) == .orderedAscending }
    }
}
