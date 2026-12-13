import Foundation

extension HelperStatus {
    /// The mode in words, with where the Mac is in connected mode.
    public var modeText: String {
        if stopped == true { return "Routing Stopped" }
        guard mode == Mode.connected else { return "Isolated" }
        switch home?.state {
        case HomeStatus.home: return "Connected, at Home"
        case HomeStatus.found: return "Connected, Router Not Chosen Yet"
        default: return "Connected, Away from Home"
        }
    }
}

extension TunnelStatus {
    /// "Name (Type)", as tunnels are shown everywhere.
    public var label: String { "\(name) (\(Tunnel.kindName(type)))" }

    /// One word or short phrase for lists and menus.
    public var shortState: String {
        if let error, !error.isEmpty { return error }
        if !running { return "Off" }
        if lastHandshake == nil { return "Waiting for the Server" }
        return self.protocol.map { "Connected over \($0)" } ?? "Connected"
    }
}

/// What the menu bar item shows: a symbol for the state, one line that
/// says it in words, and a line per tunnel in use.
public struct MenuSummary: Equatable, Sendable {
    /// The symbol while everything that should route does.
    public static let routingSymbol = "checkmark.shield"

    public var symbol: String
    public var title: String
    public var tunnels: [String]

    public init(status: HelperStatus?) {
        guard let status else {
            symbol = "shield.slash"
            title = "Helper Not Running"
            tunnels = []
            return
        }
        title = status.modeText
        if status.stopped == true {
            symbol = "shield.slash"
            tunnels = []
            return
        }
        tunnels = status.tunnels.map { "\($0.label): \($0.shortState)" }
        if let p = status.paused {
            title = p.text
            symbol = "pause.circle"
            return
        }
        // At home the router carries the traffic, so a resting tunnel of
        // this Mac is no trouble there.
        let atHome = status.home?.state == HomeStatus.home
        let trouble = !atHome && status.tunnels.contains { !$0.running || ($0.error?.isEmpty == false) }
        symbol = trouble ? "exclamationmark.shield" : MenuSummary.routingSymbol
    }
}
