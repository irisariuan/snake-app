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

extension ClientConfig {
    /// Only what a Glance is made of. The iPhone's tunnel extension may
    /// use little memory, and the rules can be long, so they are left
    /// out. Never to be saved.
    public static func outline(_ data: Data) throws -> ClientConfig {
        struct Outline: Decodable {
            struct Item: Decodable { var id: Int, uid: String?, name: String, enabled: Bool, folder: String? }
            struct Holder: Decodable { var name: String, off: Bool?, parent: String? }
            var policies: [Item]?
            var folders: [Holder]?
            var profiles: [Profile]?
            var defaultProfile: Int?
            var profilePick: Int?
            var profileSwitches: Bool?

            enum CodingKeys: String, CodingKey {
                case policies, folders, profiles
                case defaultProfile = "default_profile"
                case profilePick = "profile_pick"
                case profileSwitches = "profile_switches"
            }
        }
        let read = try JSONDecoder().decode(Outline.self, from: data)
        var c = ClientConfig()
        c.policies = (read.policies ?? []).map {
            var p = Policy(id: $0.id, name: $0.name, enabled: $0.enabled)
            p.uid = $0.uid
            p.folder = $0.folder
            return p
        }
        c.folders = (read.folders ?? []).map {
            var f = Folder(name: $0.name)
            f.off = $0.off
            f.parent = $0.parent
            return f
        }
        c.profiles = read.profiles ?? []
        c.defaultProfile = read.defaultProfile
        c.profilePick = read.profilePick
        c.profileSwitches = read.profileSwitches
        return c
    }
}
