import Foundation

extension HelperStatus {
    /// The mode in words, with where the Mac is in connected mode.
    public var modeText: String {
        if stopped == true { return tr("Routing Stopped") }
        guard mode == Mode.connected else { return tr("Alone") }
        switch home?.state {
        case HomeStatus.home: return tr("With My Router, at Home")
        case HomeStatus.found: return tr("With My Router, Not Chosen Yet")
        default: return tr("With My Router, Away from Home")
        }
    }
}

extension TunnelStatus {
    /// "Name (Type)", as tunnels are shown everywhere.
    public var label: String { "\(name) (\(Tunnel.kindName(type)))" }

    /// One word or short phrase for lists and menus.
    public var shortState: String {
        if isRestarting { return tr("Restarting") }
        if let error, !error.isEmpty { return said(error) }
        if !running { return tr("Off") }
        if lastHandshake == nil { return tr("Waiting for the Server") }
        return self.protocol.map { tr("Connected over \($0)") } ?? tr("Connected")
    }
}

/// What the menu bar item shows: a symbol for the state, one line that
/// says it in words, and a line per tunnel in use.
public struct MenuSummary: Equatable, Sendable {
    /// The symbol while everything that should route does.
    public static let routingSymbol = "checkmark.shield"

    /// The state the menu bar icon shows (MenuGlyph draws one per state).
    public enum State: String, CaseIterable, Sendable {
        /// Policies apply, every tunnel in use is connected.
        case routing
        /// Connected mode at home: the router carries the traffic.
        case atHome
        /// A tunnel is up but has not heard from its server yet.
        case connecting
        /// A tunnel is off or reports an error.
        case trouble
        /// Paused: everything goes out directly for a while.
        case paused
        /// Routing turned off (Snake quit, or Turn Off Snake).
        case off
        /// The helper does not answer.
        case noHelper

        /// Faint snake: nothing of this Mac is routed now.
        public var dimmed: Bool { self == .paused || self == .off || self == .noHelper }
    }

    public var state: State
    public var symbol: String
    public var title: String
    public var tunnels: [String]

    public init(status: HelperStatus?) {
        guard let status else {
            state = .noHelper
            symbol = "shield.slash"
            title = tr("Helper Not Running")
            tunnels = []
            return
        }
        title = status.modeText
        if status.stopped == true {
            state = .off
            symbol = "shield.slash"
            tunnels = []
            return
        }
        tunnels = status.tunnels.map { "\($0.label): \($0.shortState)" }
        if let p = status.paused {
            title = p.text
            state = .paused
            symbol = "pause.circle"
            return
        }
        // In connected mode the router carries the traffic at home, so a
        // resting tunnel of this Mac is no trouble there.
        let atHome = status.mode == Mode.connected && status.home?.state == HomeStatus.home
        let trouble = !atHome && status.tunnels.contains { !$0.isRestarting && (!$0.running || ($0.error?.isEmpty == false)) }
        symbol = trouble ? "exclamationmark.shield" : MenuSummary.routingSymbol
        let waiting = !atHome && status.tunnels.contains { $0.isRestarting || ($0.running && $0.lastHandshake == nil) }
        state = trouble ? .trouble : atHome ? .atHome : waiting ? .connecting : .routing
    }
}
