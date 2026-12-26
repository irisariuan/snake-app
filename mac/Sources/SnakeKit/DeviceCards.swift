import Foundation

/// One other device, with everything it is to this one: a router whose
/// policies and tunnels exits use, a computer that is managed from here, and
/// a server that a tunnel leads to. Each was set up by itself, so the same
/// device can be all three.
public struct DeviceCard: Equatable, Identifiable, Sendable {
    public var router: RouterLink?
    public var computer: Computer?
    /// The tunnels of this device that lead to it.
    public var tunnels: [Tunnel] = []

    public var id: String { ids[0] }
    /// All that a page of it is found by. One of the two can go while the page
    /// is open: the page keeps them, and finds it with `cards.card(_:)`.
    public var ids: [String] {
        let all = [computer.map { Self.id(computer: $0.id) }, router.map { Self.id(router: $0.key) }].compactMap { $0 }
        return all.isEmpty ? [""] : all
    }
    public static func id(computer: String) -> String { "computer:" + computer }
    public static func id(router: String) -> String { "router:" + router }

    public var isRouter: Bool { router != nil || computer?.isRouter == true }

    public var name: String {
        if let name = router?.name, !name.isEmpty { return name }
        return computer?.name ?? router?.title ?? ""
    }

    /// What kind of device it is.
    public var kind: String {
        if isRouter { return tr("Router") }
        switch computer?.system {
        case "darwin": return tr("Mac")
        case "windows": return tr("Windows PC")
        case "linux": return tr("Linux computer")
        default: return tr("Computer")
        }
    }

    public var symbol: String {
        if isRouter { return "wifi.router" }
        return computer?.system == "darwin" ? "desktopcomputer" : "pc"
    }

    /// The router's group and tags.
    public var labels: String? {
        let all = ([router?.group ?? ""] + (router?.tags ?? [])).filter { !$0.isEmpty }
        return all.isEmpty ? nil : all.joined(separator: " · ")
    }

    /// The router of this network.
    public func isHere(_ status: HelperStatus?) -> Bool {
        guard let router, let home = status?.home else { return false }
        return home.key == router.key && home.state == HomeStatus.home
    }

    /// What it is to this device, in a line: "Router · here now · policies followed".
    public func line(_ status: HelperStatus?, _ config: ClientConfig) -> String {
        var words = [kind]
        if isHere(status) { words.append(tr("here now")) }
        if let router {
            if status?.following(router.key) != nil { words.append(tr("policies followed")) }
            if config.exits.contains(where: { $0.router == router.key }) { words.append(tr("used by exits")) }
        }
        if !tunnels.isEmpty { words.append(tr("used as a tunnel")) }
        if computer != nil { words.append(tr("you manage it")) }
        return words.joined(separator: " · ")
    }

    /// Whether the search field's text finds it.
    public func matches(_ search: String) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        if q.isEmpty || router?.matches(q) == true { return true }
        return ([name, computer?.name ?? ""] + tunnels.map(\.name)).contains { $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// The saved routers, then the computers that are none of them. Tunnels
    /// to a server that is neither have no card: they are exits only.
    public static func all(_ config: ClientConfig, _ computers: [Computer]) -> [DeviceCard] {
        var rest = computers
        var cards = config.routers.map { r in
            var card = DeviceCard(router: r)
            if let i = rest.firstIndex(where: { $0.routerKey == r.key }) { card.computer = rest.remove(at: i) }
            return card
        }
        cards += rest.map { DeviceCard(computer: $0) }
        let servers = config.tunnels.map { (tunnel: $0, pin: $0.snakeyServerPin) }
        for i in cards.indices {
            let (own, pin) = (cards[i].router?.tunnel, cards[i].computer?.serverPin)
            cards[i].tunnels = servers.filter { $0.tunnel.id == own || ($0.pin != nil && $0.pin == pin) }.map(\.tunnel)
        }
        return cards
    }
}

extension [DeviceCard] {
    /// The card with one of these ids, the first ones before the others.
    public func card(_ ids: [String]) -> DeviceCard? {
        for id in ids { if let card = first(where: { $0.ids.contains(id) }) { return card } }
        return nil
    }
}

/// A device that comes to this one: through its Snake Server, to manage it,
/// or both. The two are paired apart, so the name is what they have in common.
public struct DeviceVisitor: Equatable, Identifiable, Sendable {
    public var name: String
    public var server: ServerDevice?
    public var client: [VPNClient] = []
    public var controller: ControlView.Controller?

    public var id: String { name.lowercased() }

    /// What it may do here, in a line.
    public func line(_ server: ServerView?) -> String {
        var words: [String] = []
        if let device = self.server {
            words.append(server?.session(of: device) == nil ? tr("may connect") : tr("connected"))
        }
        for c in client {
            let connected = (c.vpn == .openVPN ? server?.openVPN : server?.wireGuard)?.connected.contains { $0.name == c.name } == true
            words.append(connected ? tr("connected with \(c.vpn.name)") : tr("may connect with \(c.vpn.name)"))
        }
        if controller != nil { words.append(tr("may manage")) }
        return words.joined(separator: " · ").capitalizedStart
    }

    public static func all(_ server: ServerConfig?, _ control: ControlView?) -> [DeviceVisitor] {
        var all: [DeviceVisitor] = []
        func put(_ name: String, _ set: (inout DeviceVisitor) -> Void) {
            let i = all.firstIndex { $0.id == name.lowercased() } ?? all.count
            if i == all.count { all.append(DeviceVisitor(name: name)) }
            set(&all[i])
        }
        for d in server?.devices ?? [] { put(d.name) { $0.server = d } }
        for vpn in [ServerVPN.openVPN, .wireGuard] {
            for c in server?.clients(of: vpn) ?? [] { put(c.name) { $0.client.append(c) } }
        }
        for c in control?.controllers ?? [] { put(c.name) { $0.controller = c } }
        return all
    }
}

private extension String {
    var capitalizedStart: String { prefix(1).uppercased() + dropFirst() }
}

extension ClientConfig {
    /// Saves the router that a managed computer turned out to be, with this
    /// device's tunnel to its server. One that is saved stays as it is: a
    /// computer may say what it likes.
    public mutating func use(router key: String, of c: Computer) {
        guard savedRouter(key: key) == nil else { return }
        var r = RouterLink(key: key, name: c.name, group: routerGroups.first ?? oldRouterGroup)
        if let pin = c.serverPin { r.tunnel = tunnels.first { $0.snakeyServerPin == pin }?.id }
        mode = Mode.connected
        saveRouter(r)
    }

    /// What forgetting a router does, for the question.
    public func whatForgettingDoes(_ r: RouterLink) -> String {
        let via = exits.filter { $0.router == r.key }.map(\.name).joined(separator: ", ")
        let own = useExits == true ? "" : policies.filter { $0.awayAction == .via && $0.via == r.key }.map(\.name).joined(separator: ", ")
        return tr("Nothing goes through it any more, until you save it again.")
            + (via.isEmpty ? "" : tr(" These exits go through it: \(via). Each then uses its own tunnels. The policies of one without any go out directly, or are blocked if they may not leave without a tunnel."))
            + (own.isEmpty ? "" : tr(" These policies go via it: \(own). Each changes to its own tunnels. One without any then goes out directly, or is blocked if it may not leave without a tunnel."))
            + (policies(from: r.key).isEmpty ? "" : tr(" The policies followed from it stay, as your own."))
    }
}

extension ServerConfig {
    /// A device that connects with these keys, by a name that is free here.
    public func newDevice(_ name: String, _ made: SnakeyImport) -> ServerDevice {
        var free = name, n = 2
        while nameTaken(free) { (free, n) = ("\(name) \(n)", n + 1) }
        return ServerDevice(name: free, pin: made.pin, mambaKey: made.mambaKey ?? "")
    }
}
