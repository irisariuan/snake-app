import Foundation
@_exported import SnakeGlance

public extension Glance {
    /// The copy for the widgets, from what the core said.
    ///
    /// - status: nil when Snake is off or the core was not asked.
    /// - on: Snake's VPN is up (not: about to be).
    init(status: HelperStatus?, config: ClientConfig, on: Bool, taken: Date = .now) {
        self.init(on: on && status?.stopped != true, taken: taken)
        if self.on { pause = status?.paused.map { Pause(until: $0.until) } }
        let home = status?.home?.state == HomeStatus.home ? status?.home?.key : nil
        let running = config.profiles.first { $0.id == status?.profile?.id } ?? config.profileAt(router: home)
        func named(_ p: Profile) -> Named { Named(reference: config.reference(of: p), name: p.name) }
        profile = running.map(named)
        picked = config.profilePick != nil
        profiles = config.profiles.map(named)
        // A policy in a folder that is off does not run whatever its own
        // switch says, so its switch would mislead.
        policies = config.policies.filter(config.folderOn).map {
            Switch(policy: Named(reference: config.reference(of: $0), name: $0.name), on: config.isOn($0.id, in: running?.id))
        }
        guard self.on, let status else { return }
        tunnels = status.tunnels.map { Tunnel(name: $0.name, state: Tunnel.State($0)) }
    }
}

extension Glance.Tunnel.State {
    init(_ t: TunnelStatus) {
        if t.isConnected {
            self = .connected
        } else if t.isUnderWay {
            self = .connecting
        } else if t.error?.isEmpty == false || t.foundDead {
            self = .problem
        } else {
            self = t.running ? .connecting : .off
        }
    }
}
