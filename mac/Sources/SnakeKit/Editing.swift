import Foundation

extension ClientConfig {
    /// Removes a tunnel and the links to it that would make the helper
    /// refuse the save: saved routers ending at it, the tunnel for other
    /// lookups. Policies keep naming it (the app asks to take it out of
    /// them first).
    ///
    /// `leaving` takes its place in what uses it: that traffic is blocked and
    /// never goes out directly.
    public mutating func removeTunnel(id: String, leaving missing: Missing? = nil) {
        removeTunnel(id: id, leaving: missing.map { m in { _ in m } })
    }

    /// - Parameter missing: what to leave in a policy, folder or the global
    ///   settings.
    mutating func removeTunnel(id: String, leaving missing: ((OwnTunnels.Item) -> Missing)?) {
        if let missing {
            // One that reached a router through it has no other way, and does
            // not name it: it would go out directly.
            let stranded = keepers(of: id).filter { !$0.tunnels.contains(id) && $0.viaFallback != "block" }.map(\.id)
            defer {
                for i in policies.indices where stranded.contains(policies[i].id) && (effective(policies[i]).missing ?? []).isEmpty {
                    policies[i].missing = [Missing(kind: Missing.choice)]
                }
            }
            func left(_ tunnels: [String]?, _ list: [Missing]?, _ item: OwnTunnels.Item) -> [Missing]? {
                let missing = missing(item)
                return tunnels?.contains(id) == true && list?.contains(missing) != true ? (list ?? []) + [missing] : list
            }
            for i in policies.indices {
                policies[i].missing = left(policies[i].tunnels, policies[i].missing, .policy(policies[i].uid ?? ""))
                policies[i].tunnels.removeAll { $0 == id }
            }
            for i in folders.indices { folders[i].missing = left(folders[i].tunnels, folders[i].missing, .folder(folders[i].name)) }
            if let g = global { global?.missing = left(g.tunnels, g.missing, .global) }
        }
        takeFromExits(tunnel: id, leaving: missing)
        tunnels.removeAll { $0.id == id }
        for i in routers.indices where routers[i].tunnel == id {
            routers[i].tunnel = nil
        }
        if otherDNS == id { otherDNS = nil }
        global?.tunnels?.removeAll { $0 == id }
        for i in folders.indices { folders[i].tunnels?.removeAll { $0 == id } }
        if global?.tunnels?.isEmpty == true { global?.tunnels = nil }
    }

    /// The next free policy id.
    public var nextPolicyID: Int { (policies.map(\.id).max() ?? 0) + 1 }

    /// A new, empty policy. Its kill switch starts on: traffic of a
    /// tunnel policy should not leave without a tunnel unless the
    /// person chooses so. intercepts: the sites that need interception are
    /// opened by themselves, which only the device itself may set.
    public func newPolicy(intercepts: Bool = false) -> Policy {
        var p = Policy(id: nextPolicyID, name: "")
        p.mitmAuto = intercepts
        if useExits == true { p.exit = usualExit }
        p.killSwitch = true
        // As the router's new policies: DNS over TLS and known DNS over
        // HTTPS refused, so programs fall back to plain DNS, and calls
        // go the way of the site they belong to.
        p.leak = .usual
        return p
    }

    /// A tunnel id made from a name: lower case letters, digits and
    /// dashes, not used by another tunnel.
    public func tunnelID(for name: String) -> String {
        var slug = ""
        for ch in name.lowercased().unicodeScalars {
            if ("a"..."z").contains(ch) || ("0"..."9").contains(ch) {
                slug.unicodeScalars.append(ch)
            } else if !slug.isEmpty, !slug.hasSuffix("-") {
                slug += "-"
            }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        if slug.isEmpty { slug = "tunnel" }
        // The helper reads these two as the way out without a tunnel and no
        // way at all.
        let taken = Set(tunnels.map(\.id)).union(["direct", "block"])
        if !taken.contains(slug) { return slug }
        var n = 2
        while taken.contains("\(slug)-\(n)") { n += 1 }
        return "\(slug)-\(n)"
    }

    /// Whether another tunnel of this type already has this name (case
    /// and surrounding spaces aside): the helper refuses two alike.
    public func tunnelNameTaken(_ name: String, type: String, except id: String? = nil) -> Bool {
        let key = Tunnel.nameKey(name)
        guard !key.isEmpty else { return false }
        return tunnels.contains { $0.id != id && $0.type == type && Tunnel.nameKey($0.name) == key }
    }

    /// The name, or the name with the first free number ("Tokyo 2").
    public func freeTunnelName(_ name: String, type: String) -> String {
        let base = name.trimmingCharacters(in: .whitespaces)
        guard tunnelNameTaken(base, type: type) else { return base }
        var n = 2
        while tunnelNameTaken("\(base) \(n)", type: type) { n += 1 }
        return "\(base) \(n)"
    }

    /// Names of the policies whose traffic can go through a tunnel: by their
    /// own list, their folder, the Default page or a saved router.
    public func policies(using tunnelID: String) -> [String] {
        policies.filter { p in ways(p).contains { ways(of: $0).contains { $0.contains(tunnelID) } } }.map(\.name)
    }

    /// The policies that keep a tunnel from being deleted: those that name it,
    /// and those left without any tunnel that is on, at some place, when it
    /// goes. Their traffic would leave unprotected (or be blocked) without a
    /// word: the helper takes the tunnel out of a router by itself.
    /// byName: every one of them names it in its own list, and nothing else
    /// leads to it.
    public func policies(keeping tunnelID: String) -> (names: [String], byName: Bool) {
        let kept = keepers(of: tunnelID)
        return (kept.map(\.name), kept.allSatisfy { $0.tunnels.contains(tunnelID) } && !routers.contains { $0.tunnel == tunnelID })
    }

    private func keepers(of tunnelID: String) -> [Policy] {
        let on = Set(tunnels.filter(\.enabled).map(\.id)).subtracting([tunnelID])
        // Those with an exit: exits(keeping:).
        let through = policies.filter { ($0.exit ?? "").isEmpty }.compactMap { p -> (Policy, [[String]])? in
            let ways = self.ways(of: p).filter { $0.contains(tunnelID) }
            return ways.isEmpty ? nil : (p, ways)
        }
        return through.filter { p, ways in p.tunnels.contains(tunnelID) || ways.contains { on.isDisjoint(with: $0) } }.map(\.0)
    }

    /// The tunnels a policy goes through, for each place where it uses some.
    private func ways(of p: Policy) -> [[String]] {
        let own = (p.exit ?? "").isEmpty ? effective(p).tunnels : p.tunnels
        // Via the router whose network the device is on is the router's own way.
        let there = (p.atRouters ?? [:]).filter { $0.value.via != $0.key }.map(\.value)
        return ([Place(action: p.awayAction, via: p.via), p.otherRouters ?? Place()] + there).compactMap { pl in
            switch pl.kind {
            case .tunnel: return own
            case .via: return [savedRouter(key: pl.via ?? "")?.tunnel].compactMap { $0 } + (p.viaFallback == "block" ? [] : own)
            default: return nil
            }
        }
    }

    /// A followed policy is among them: its tunnels are chosen for its router.
    public func follows(using tunnelID: String) -> Bool {
        policies.contains { $0.from != nil && $0.tunnels.contains(tunnelID) }
    }

    /// Adds a tunnel from an imported file (.conf is WireGuard, .ovpn is OpenVPN).
    public mutating func addTunnel(fileName: String, text: String) -> Tunnel {
        let url = URL(fileURLWithPath: fileName)
        let name = url.deletingPathExtension().lastPathComponent
        let type = url.pathExtension.lowercased() == "ovpn" ? TunnelType.openVPN : TunnelType.wireGuard
        return addTunnel(name: name, type: type, text: text)
    }

    /// Adds a tunnel from pasted text: the text says which kind it is.
    public mutating func addTunnel(name: String, text: String) -> Tunnel {
        addTunnel(name: name.trimmingCharacters(in: .whitespaces), type: TunnelProfile.type(of: text), text: TunnelProfile.tidied(text))
    }

    private mutating func addTunnel(name: String, type: String, text: String) -> Tunnel {
        let unique = freeTunnelName(name, type: type)
        let t = Tunnel(id: tunnelID(for: unique), name: unique, type: type, conf: text)
        tunnels.append(t)
        return t
    }
}

/// What the helper makes from a snakey server's invite: the tunnel's
/// settings (with this device's new key inside) and the device's pin,
/// which the server's owner has to allow.
public struct SnakeyImport: Codable, Equatable, Sendable {
    public var conf: String
    public var pin: String
    /// This device's Mamba public key, when the server offers Mamba
    /// (nil: no Mamba, or an older helper).
    public var mambaKey: String?

    enum CodingKeys: String, CodingKey {
        case conf, pin
        case mambaKey = "mamba_key"
    }

    public init(conf: String, pin: String, mambaKey: String? = nil) {
        self.conf = conf
        self.pin = pin
        self.mambaKey = mambaKey
    }
}

/// The snake family of snakey protocols, by their config names.
public enum SnakeyProtocol: String, CaseIterable, Sendable {
    case mamba, krait, cobra, quic, ws

    /// The snake name people see.
    public var name: String {
        switch self {
        case .mamba: "Mamba"
        case .krait: "Krait"
        case .cobra: "Cobra"
        case .quic: "Viper"
        case .ws: "Boa"
        }
    }

    /// What it is, in a few words.
    public var summary: String {
        switch self {
        case .mamba: tr("plain UDP, smallest overhead")
        case .krait: tr("a direct path to a server with no open port, as WebRTC finds it")
        case .cobra: tr("several TCP connections, for networks that block UDP")
        case .quic: tr("HTTP/3 over UDP")
        case .ws: tr("WebSocket over TLS, works through a CDN")
        }
    }

    /// Reads a config name or a snake name ("viper" is quic, "boa" is ws).
    public init?(name: String) {
        switch name.lowercased() {
        case "mamba": self = .mamba
        case "krait": self = .krait
        case "cobra": self = .cobra
        case "quic", "viper": self = .quic
        case "ws", "boa": self = .ws
        default: return nil
        }
    }
}

public enum Snakey {
    /// How every invite starts.
    public static let invitePrefix = "snakey-invite:"

    /// The invite in a pasted text: surrounding spaces and line breaks
    /// are dropped, as are line breaks a mail program put in the middle.
    /// nil when the text holds no invite.
    public static func invite(in text: String) -> String? {
        guard let start = text.range(of: invitePrefix) else { return nil }
        let rest = text[start.upperBound...]
        // The part after the prefix is base64url: letters, digits, - and _.
        var body = ""
        for ch in rest.unicodeScalars {
            if ch.properties.isWhitespace { continue }
            guard ch.isASCII, CharacterSet.alphanumerics.contains(ch) || ch == "-" || ch == "_" else { break }
            body.unicodeScalars.append(ch)
        }
        return body.isEmpty ? nil : invitePrefix + body
    }
}

extension ClientConfig {
    /// Adds a snakey tunnel the helper made from an invite.
    public mutating func addSnakey(name: String, made: SnakeyImport) -> Tunnel {
        let unique = freeTunnelName(name, type: TunnelType.snakey)
        let t = Tunnel(id: tunnelID(for: unique), name: unique, type: TunnelType.snakey, conf: made.conf)
        tunnels.append(t)
        return t
    }
}

extension Tunnel {
    public var isOpenVPN: Bool { type == TunnelType.openVPN }
    public var isSnakey: Bool { type == TunnelType.snakey }

    /// The kind of tunnel, as shown to people.
    public var kindName: String { Tunnel.kindName(type) }

    public static func kindName(_ type: String) -> String {
        switch type {
        case TunnelType.openVPN: "OpenVPN"
        case TunnelType.snakey: "Snakey"
        default: "WireGuard"
        }
    }

    /// How a tunnel is shown and mentioned: "Name (Type)".
    public var label: String { "\(name) (\(kindName))" }

    /// The same for a tunnel of a router, whose id tells its type: wgc and
    /// ovpnc are the firmware's VPN clients; wgx, ovx and skx are run by Snake.
    public static func routerLabel(id: String, name: String? = nil) -> String {
        let shown = name.flatMap { $0.isEmpty ? nil : $0 } ?? id
        let type: String
        switch id.prefix(while: { !("0"..."9").contains($0) }) {
        case "wgc", "wgx": type = TunnelType.wireGuard
        case "ovpnc", "ovx": type = TunnelType.openVPN
        case "skx": type = TunnelType.snakey
        default: return shown
        }
        return "\(shown) (\(kindName(type)))"
    }

    static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces).lowercased()
    }

    private var snakeyRoot: [String: Any]? {
        guard isSnakey else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(conf.utf8)) as? [String: Any]
    }

    private mutating func setSnakeyRoot(_ root: [String: Any]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return false }
        conf = text + "\n"
        return true
    }

    /// The protocols a snakey tunnel's settings can use, Mamba, Krait,
    /// Cobra, Viper, Boa order. Empty when the tunnel is not snakey.
    public var snakeyProtocols: [SnakeyProtocol] {
        guard let root = snakeyRoot else { return [] }
        return SnakeyProtocol.allCases.filter { root[$0.rawValue] is [String: Any] }
    }

    /// The one protocol a snakey tunnel is pinned to; nil means it tries
    /// every protocol it has, one after another.
    public var snakeyProtocol: SnakeyProtocol? {
        guard let list = snakeyRoot?["transports"] as? [String], list.count == 1 else { return nil }
        return SnakeyProtocol(name: list[0])
    }

    /// Pins a snakey tunnel to one protocol, or (nil) lets it try them all
    /// in the order Mamba, Krait, Cobra, Viper, Boa. Everything else is kept.
    @discardableResult
    public mutating func setSnakeyProtocol(_ p: SnakeyProtocol?) -> Bool {
        guard var root = snakeyRoot else { return false }
        if let p { root["transports"] = [p.rawValue] } else { root.removeValue(forKey: "transports") }
        return setSnakeyRoot(root)
    }

    /// This device's Mamba public key, which the server's owner adds to
    /// the device. Krait and Cobra use the same key, and keep a copy only
    /// when the server offers no Mamba. nil without all three.
    public var snakeyMambaKey: String? {
        for name in Self.withMambaKey {
            if let m = snakeyRoot?[name] as? [String: Any], let pub = m["pub"] as? String, !pub.isEmpty { return pub }
        }
        return nil
    }

    /// The protocols that use the Mamba key, and that know passthrough.
    private static let withMambaKey = ["mamba", "krait", "cobra"]

    /// Whether Mamba, Krait and Cobra encrypt only the headers of packets
    /// that already carry TLS or QUIC ("passthrough"). nil when the tunnel
    /// has none of them.
    public var snakeyPassthrough: Bool? {
        guard let root = snakeyRoot, Self.withMambaKey.contains(where: { root[$0] is [String: Any] }) else { return nil }
        return (root["passthrough"] as? Bool) ?? false
    }

    /// Turns passthrough on or off. Everything else is kept. False when
    /// the tunnel has neither Mamba, Krait nor Cobra.
    @discardableResult
    public mutating func setSnakeyPassthrough(_ on: Bool) -> Bool {
        guard var root = snakeyRoot, Self.withMambaKey.contains(where: { root[$0] is [String: Any] }) else { return false }
        if on { root["passthrough"] = true } else { root.removeValue(forKey: "passthrough") }
        return setSnakeyRoot(root)
    }

    /// What the passthrough switch does, as people read it.
    public static func passthroughNote(_ device: String) -> String {
        tr("Passthrough: off by default. Mamba, Krait and Cobra then encrypt only the headers of traffic that is already encrypted (HTTPS, HTTP/3), which saves CPU. The tunnel no longer hides or checks those payloads: someone on the path sees the inner encrypted records and could change them without the tunnel noticing. It changes only what this \(device) sends.")
    }

    /// Whether a snakey tunnel paces what it sends on the fast path with
    /// BBR ("congestion": "bbr" in its quic settings). nil when the
    /// tunnel is not snakey or has no fast path.
    public var snakeyUsesBBR: Bool? {
        guard isSnakey,
              let root = try? JSONSerialization.jsonObject(with: Data(conf.utf8)) as? [String: Any],
              let quic = root["quic"] as? [String: Any] else { return nil }
        return (quic["congestion"] as? String) == "bbr"
    }

    /// Turns BBR on or off in a snakey tunnel's settings. Everything
    /// else in them is kept. False when the settings cannot be read.
    @discardableResult
    public mutating func setSnakeyBBR(_ on: Bool) -> Bool {
        guard isSnakey,
              var root = try? JSONSerialization.jsonObject(with: Data(conf.utf8)) as? [String: Any],
              var quic = root["quic"] as? [String: Any] else { return false }
        if on { quic["congestion"] = "bbr" } else { quic.removeValue(forKey: "congestion") }
        root["quic"] = quic
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return false }
        conf = text + "\n"
        return true
    }

    /// A snakey tunnel's device pin and device name, read from its settings.
    public var snakeyDevice: (name: String, pin: String)? {
        guard isSnakey else { return nil }
        struct Part: Decodable {
            var name: String?
            var pin: String?
        }
        guard let part = try? JSONDecoder().decode(Part.self, from: Data(conf.utf8)),
              let pin = part.pin, !pin.isEmpty else { return nil }
        return (part.name ?? "", pin)
    }

    /// The key of the Snakey server this tunnel leads to.
    public var snakeyServerPin: String? {
        guard isSnakey else { return nil }
        struct Part: Decodable { var server_pin: String? }
        return (try? JSONDecoder().decode(Part.self, from: Data(conf.utf8)))?.server_pin.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// What this device hands to the server's owner: its name, its pin and
    /// its Mamba key in one line. Public keys only. nil when the tunnel
    /// is not snakey.
    public var snakeyDeviceCode: String? {
        guard let device = snakeyDevice else { return nil }
        return Snakey.deviceCode(name: device.name, pin: device.pin, mambaKey: snakeyMambaKey)
    }

    /// True when an OpenVPN profile asks for a user name and password:
    /// a line "auth-user-pass" with no file after it.
    public var asksForSignIn: Bool {
        guard isOpenVPN else { return false }
        for line in conf.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace)
            if words.first == "auth-user-pass" && words.count == 1 { return true }
        }
        return false
    }

    /// True when the profile asks for a sign-in and none is filled in.
    public var missesSignIn: Bool {
        asksForSignIn && ((username ?? "").isEmpty || (password ?? "").isEmpty)
    }
}

/// Text boxes that hold one rule per line.
public enum Lines {
    public static func split(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public static func join(_ lines: [String]) -> String { lines.joined(separator: "\n") }

    /// "13335, AS15169 32934" gives [13335, 15169, 32934]; nil when a part is not a number.
    public static func asns(_ text: String) -> [Int]? {
        var out: [Int] = []
        for part in text.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            var p = part.uppercased()
            if p.hasPrefix("AS") { p.removeFirst(2) }
            guard let n = Int(p), n > 0 else { return nil }
            out.append(n)
        }
        return out
    }
}

/// Installing the helper needs an administrator: the app asks through
/// AppleScript's `do shell script ... with administrator privileges`
/// (Apple Technical Note TN2065), which runs the command as root after
/// the system's own password prompt.
public enum AdminCommand {
    /// Quotes one word for sh.
    public static func shellQuote(_ word: String) -> String {
        "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The AppleScript line that runs a command as root.
    public static func appleScript(_ words: [String]) -> String {
        let command = words.map(shellQuote).joined(separator: " ")
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(escaped)\" with administrator privileges"
    }

    /// Where the command line tool is linked: /usr/local/bin is on the
    /// default search path of macOS (/etc/paths).
    public static let toolLink = "/usr/local/bin/snake"

    /// Links the app's command line tool into /usr/local/bin, as root.
    public static func linkTool(_ tool: String) -> String {
        appleScript(["/bin/sh", "-c", "mkdir -p /usr/local/bin && ln -sfn \(shellQuote(tool)) \(toolLink)"])
    }

    /// Removes the link, only if it is a link (never someone else's program).
    public static func unlinkTool() -> String {
        appleScript(["/bin/sh", "-c", "[ -L \(toolLink) ] && rm \(toolLink)"])
    }
}

extension UInt64 {
    /// "1.2 MB".
    public var byteText: String {
        // The formatter's own word for nothing is "Zero KB".
        self == 0 ? "0 B" : ByteCountFormatter.string(fromByteCount: Int64(clamping: self), countStyle: .binary)
    }
}

/// The `children:` option of app rules: a rule with it also covers the
/// programs that app starts (a terminal's commands, an editor's tools).
/// children[depth=2]: goes only that many steps down.
public enum AppRules {
    static let prefix = "children:"

    /// Where the children: or children[...]: a rule starts with ends, or nil
    /// when it has none (as config.ChildrenEnd in the core).
    static func childrenEnd(_ rule: String) -> String.Index? {
        guard let word = rule.range(of: "children", options: [.caseInsensitive, .anchored]) else { return nil }
        let rest = rule[word.upperBound...]
        if rest.hasPrefix(":") { return rule.index(after: word.upperBound) }
        guard rest.hasPrefix("["), let close = rest.firstIndex(of: "]") else { return nil }
        let after = rule.index(after: close)
        guard after < rule.endIndex, rule[after] == ":" else { return nil }
        return rule.index(after: after)
    }

    /// The options a rule starts with ([tag=safari]:), and the rest.
    private static func split(_ rule: String) -> (options: String, rest: String) {
        let t = rule.trimmingCharacters(in: .whitespaces)
        guard let end = PolicyRules.optionsEnd(t) else { return ("", t) }
        return (String(t[..<end]), t[end...].trimmingCharacters(in: .whitespaces))
    }

    public static func hasChildren(_ rule: String) -> Bool {
        childrenEnd(split(rule).rest) != nil
    }

    /// True when there are rules and every one has the option.
    public static func allHaveChildren(_ rules: [String]) -> Bool {
        !rules.isEmpty && rules.allSatisfy(hasChildren)
    }

    /// Puts the option on every rule, or takes it off. A rule that has it
    /// already keeps its depth.
    public static func setChildren(_ rules: [String], _ on: Bool) -> [String] {
        rules.map { rule in
            let parts = split(rule)
            // Options without their ]: are an error to fix first.
            if parts.options.isEmpty, parts.rest.hasPrefix("["), parts.rest.contains("=") { return rule }
            // So is a site line for one app, (APP):SITE.
            if parts.options.isEmpty, PolicyRules.isAppSite(PolicyRules.appPrefix + parts.rest, mode: .any) { return rule }
            guard let end = childrenEnd(parts.rest) else { return parts.options + (on ? prefix : "") + parts.rest }
            let bare = parts.rest[end...].trimmingCharacters(in: .whitespaces)
            let word = parts.rest[..<end].contains("[") ? String(parts.rest[..<end]) : prefix
            return parts.options + (on ? word : "") + bare
        }
    }
}

/// A tunnel profile edited by hand.
public enum TunnelProfile {
    /// WireGuard's text has an [Interface] section; OpenVPN's has none.
    public static func type(of text: String) -> String {
        let sections = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        return sections.contains { $0.hasPrefix("[interface]") } ? TunnelType.wireGuard : TunnelType.openVPN
    }

    /// Whether text can be a tunnel's: not something else that was on the
    /// clipboard.
    public static func looksRight(_ text: String) -> Bool {
        type(of: text) == TunnelType.wireGuard || text.split(whereSeparator: \.isNewline).contains {
            let words = $0.split(whereSeparator: \.isWhitespace)
            return words.count > 1 && words[0].lowercased() == "remote"
        }
    }

    /// The text as it is saved: typographic quotes and dashes a text
    /// box may have put in are turned back, line ends are plain, and
    /// the text ends with one line break.
    public static func tidied(_ text: String) -> String {
        var out = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for (smart, plain) in [("\u{201C}", "\""), ("\u{201D}", "\""), ("\u{2018}", "'"), ("\u{2019}", "'"), ("\u{2014}", "--")] {
            out = out.replacingOccurrences(of: smart, with: plain)
        }
        while out.hasSuffix("\n\n") { out.removeLast() }
        if !out.isEmpty && !out.hasSuffix("\n") { out += "\n" }
        return out
    }
}

/// The group a router saved by an older version gets (the helper does the same).
public let oldRouterGroup = "Home"

extension ClientConfig {
    /// Moves the one router of an older configuration into the list, as
    /// the helper does when it reads such a file.
    public mutating func moveOldRouter() {
        guard let old = router else { return }
        if routerPort == nil { routerPort = old.port }
        if !old.key.isEmpty, !routers.contains(where: { $0.key == old.key }) {
            var r = old
            if (r.group ?? "").isEmpty { r.group = oldRouterGroup }
            routers.append(r)
        }
        router = nil
    }

    /// The groups of the saved routers, in the order first used, without
    /// empty ones.
    public var routerGroups: [String] {
        var seen: [String] = []
        for r in routers {
            if let g = r.group?.trimmingCharacters(in: .whitespaces), !g.isEmpty, !seen.contains(g) { seen.append(g) }
        }
        return seen
    }

    /// Saves a router, or changes the saved one with the same key.
    public mutating func saveRouter(_ router: RouterLink) {
        var r = router
        r.name = r.name?.trimmingCharacters(in: .whitespaces)
        if r.name?.isEmpty == true { r.name = nil }
        r.group = r.group?.trimmingCharacters(in: .whitespaces)
        if r.group?.isEmpty == true { r.group = nil }
        if let i = routers.firstIndex(where: { $0.key == r.key }) {
            routers[i] = r
        } else {
            routers.append(r)
        }
    }

    /// Forgets a saved router, and what policies and profiles say about
    /// it: the helper refuses settings that name a router not saved.
    ///
    /// What went through the router uses the policy's tunnels now. Without
    /// any it is blocked if it was not to leave without a tunnel, else it
    /// goes out directly: as it did while the router could not be reached.
    ///
    /// Policies followed from it stay, as the person's own.
    public mutating func forgetRouter(key: String) {
        stopFollowing(key, remove: false)
        takeFromExits(router: key)
        routers.removeAll { $0.key == key }
        link(router: key, to: nil)
        for i in policies.indices { policies[i] = without(router: key, policies[i]) }
    }

    private func without(router key: String, _ policy: Policy) -> Policy {
        var p = policy
        let own = effective(p)
        let strict = own.killSwitch == true || p.viaFallback == "block"
        let instead: PlaceAction = !own.tunnels.isEmpty ? .tunnel : strict ? .block : .direct
        func through(_ pl: Place?) -> Bool { pl?.kind == .via && pl?.via == key }
        p.atRouters?.removeValue(forKey: key)
        var changed = p.awayAction == .via && p.via == key
        if changed {
            p.awayAction = instead
            // It held at the other routers too, where a policy that uses
            // tunnels would leave it to them.
            if instead == .tunnel, p.otherRouters?.kind == nil { p.otherRouters = Place(action: .tunnel) }
        }
        for (k, pl) in p.atRouters ?? [:] where through(pl) {
            p.atRouters?[k] = Place(action: instead)
            changed = true
        }
        if through(p.otherRouters) {
            p.otherRouters = Place(action: instead)
            changed = true
        }
        if p.atRouters?.isEmpty == true { p.atRouters = nil }
        // "Block while the router cannot be reached" is the tunnels' kill switch now.
        if changed, instead == .tunnel, p.viaFallback == "block" { p.killSwitch = true }
        let stillVia = p.awayAction == .via || p.otherRouters?.kind == .via || (p.atRouters ?? [:]).values.contains { $0.kind == .via }
        if !stillVia { p.viaFallback = nil }
        // The router's own policy was all that carried it, and the helper
        // refuses a policy that has no way at all.
        if p.awayAction == .tunnel, own.tunnels.isEmpty, policy.atRouters?[key]?.kind == .routerPolicy, !routerCarries(p) {
            p.awayAction = instead
            if p.otherRouters?.kind == nil { p.otherRouters = Place(action: .routerDecides) }
        }
        return p
    }

    /// Whether the device looks for its saved routers on each network, as
    /// the helper decides it (snake-core WatchesRouters): in connected
    /// mode, and alone as soon as a router is saved (its policies can be
    /// chosen only after they were seen), a policy goes through a router
    /// or a profile is linked to one.
    public var watchesRouters: Bool {
        mode == Mode.connected || !routers.isEmpty || policies.contains { $0.action == "via" } || profiles.contains { !$0.routers.isEmpty }
    }

    /// The saved router with this key.
    public func savedRouter(key: String) -> RouterLink? {
        routers.first { $0.key == key }
    }

    /// Moves the older router choices (a policy's router policy, one per
    /// group, a router's list by policy id) into the policies' choices per
    /// router, as the helper does when it reads such settings.
    public mutating func movePoliciesToRouters() {
        for i in policies.indices {
            for r in routers {
                let listed = r.policies?[String(policies[i].id)]
                var name: String?
                if let listed {
                    name = listed
                } else if r.policies?.isEmpty == false {
                    name = ""
                } else if policies[i].atRouters?[r.key] == nil {
                    name = policies[i].routerPolicy(forGroup: r.group)
                }
                guard let name else { continue }
                var map = policies[i].atRouters ?? [:]
                if name.isEmpty {
                    if map[r.key]?.kind == .routerPolicy { map.removeValue(forKey: r.key) }
                } else {
                    map[r.key] = Place(action: .routerPolicy, routerPolicy: name)
                }
                policies[i].atRouters = map.isEmpty ? nil : map
            }
        }
        for i in routers.indices { routers[i].policies = nil }
        guard !routers.isEmpty else { return }
        for i in policies.indices {
            policies[i].routerPolicy = nil
            policies[i].groupPolicies = nil
        }
    }

    /// Whether a router's policy carries the policy somewhere.
    public func routerCarries(_ policy: Policy) -> Bool {
        if policy.usesRouter || policy.otherRouters?.kind == .routerPolicy { return true }
        if (policy.atRouters ?? [:]).values.contains(where: { $0.kind == .routerPolicy }) { return true }
        return routers.contains { !($0.policies?[String(policy.id)] ?? "").isEmpty }
    }

    /// What the policy does away from saved routers (key nil) or on the
    /// network of the saved router with this key, as the helper decides it.
    public func place(of p: Policy, at key: String?) -> Place {
        guard let key else {
            return Place(action: p.awayAction, via: p.via)
        }
        var pl = p.atRouters?[key] ?? Place()
        if pl.kind == nil { pl = p.otherRouters ?? Place() }
        if pl.kind == nil, p.awayAction != .tunnel {
            pl = Place(action: p.awayAction, via: p.via)
        }
        // Alone, a tunnel policy keeps its own tunnels at a router too.
        if pl.kind == nil, mode != Mode.connected { return Place(action: .tunnel) }
        if pl.kind == nil || (pl.kind == .via && pl.via == key) {
            return Place(action: .routerDecides)
        }
        return pl
    }

    /// The policy with its unset settings filled in from its folder, then
    /// the global settings ("policy > folder > global"), as it routes.
    public func effective(_ p: Policy) -> Policy {
        var q = p
        let g = global ?? PolicySettings()
        var base = g
        base.leak?.ownDoT = nil
        base.leak?.ownDoH = nil
        base.leak?.dohCanary = nil
        base.leak = base.leak.map(chosen)
        // Outermost folder first, so inner folders win.
        for f in folderChain(p.folder).reversed() {
            if f.off == true { q.enabled = false }
            if !(f.tunnels ?? []).isEmpty || lacksTunnel(f.missing) { (base.tunnels, base.missing) = (f.tunnels, f.missing) }
            base.killSwitch = f.killSwitch ?? base.killSwitch
            base.leak = chosen(f.leak ?? Leak()).over(base.leak ?? Leak())
        }
        if q.tunnels.isEmpty, !lacksTunnel(p.missing) {
            q.tunnels = base.tunnels ?? []
            q.missing = (p.missing ?? []) + (base.missing ?? [])
        }
        // What is missing here never lets the traffic out directly.
        q.killSwitch = (p.killSwitch ?? base.killSwitch ?? false) || !(q.missing ?? []).isEmpty
        q.leak = chosen(p.leak ?? Leak()).over(base.leak ?? Leak())
        return q
    }

    /// A level that names a tunnel, here or not, takes none from the one above.
    private func lacksTunnel(_ missing: [Missing]?) -> Bool {
        (missing ?? []).contains { $0.kind == Missing.tunnel }
    }

    /// The folder names in list order: those that have policies, in the
    /// order of their first policy, then empty ones.
    public var folderOrder: [String] {
        var names: [String] = []
        for p in policies {
            if let f = p.folder, !f.isEmpty, !names.contains(f) { names.append(f) }
        }
        for f in folders where !names.contains(f.name) { names.append(f.name) }
        return names
    }

    /// Moves a policy into a folder (nil: no folder), in front of the
    /// policy `before`, else behind the policy `after`, else at the end;
    /// the list order is the order that decides. Folders stay together.
    public mutating func movePolicy(_ id: Int, folder: String?, before: Int? = nil, after: Int? = nil) {
        guard let from = policies.firstIndex(where: { $0.id == id }) else { return }
        var p = policies.remove(at: from)
        p.folder = folder?.isEmpty == false ? folder : nil
        if let before, before != id, let i = policies.firstIndex(where: { $0.id == before }) {
            policies.insert(p, at: i)
        } else if let after, after != id, let i = policies.firstIndex(where: { $0.id == after }) {
            policies.insert(p, at: i + 1)
        } else {
            policies.append(p)
        }
        if let f = p.folder, !folders.contains(where: { $0.name == f }) {
            folders.append(Folder(name: f))
        }
        groupFolders()
    }

    /// Adds policies copied from a router, after the others.
    public mutating func addCopies(_ copies: [Policy]) {
        if let name = copies.first?.folder, !folders.contains(where: { $0.name == name }) {
            folders.append(Folder(name: name))
        }
        // What the router opens for HTTPS interception is not agreed to here.
        policies.append(contentsOf: copies.map { p in
            var p = p
            if p.placesMITM { (p.mitmHeld, p.mitmAgreed) = (true, nil) }
            return p
        })
        groupFolders()
    }
}

extension Leak {
    /// Fields set here win; the others come from below.
    public func over(_ base: Leak) -> Leak {
        var l = base
        // How a server is asked belongs to it.
        if dnsServer != nil {
            (l.dnsServer, l.dnsProtocol, l.dnsTLSName, l.dnsDoHPath) = (dnsServer, dnsProtocol, dnsTLSName, dnsDoHPath)
        }
        if blockDoT != nil { (l.blockDoT, l.ownDoT) = (blockDoT, ownDoT) }
        if blockDoH != nil { (l.blockDoH, l.ownDoH) = (blockDoH, ownDoH) }
        if dohCanary != nil { l.dohCanary = dohCanary }
        if blockQUIC != nil { l.blockQUIC = blockQUIC }
        if webRTC != nil { l.webRTC = webRTC }
        if ipv6 != nil { l.ipv6 = ipv6 }
        return l
    }
}

extension RouterLink {
    /// Whether the search field's text finds it: in its name, its group
    /// or a tag. Nothing typed finds all.
    public func matches(_ search: String) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        return ([name ?? "", group ?? ""] + tags).contains { $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// The policy of this router that carries one of the Mac's policies ("" : the router decides).
    public func policy(for id: Int) -> String {
        policies?[String(id)] ?? ""
    }

    public mutating func setPolicy(_ name: String, for id: Int) {
        var map = policies ?? [:]
        if name.isEmpty { map.removeValue(forKey: String(id)) } else { map[String(id)] = name }
        policies = map.isEmpty ? nil : map
    }
}

extension Policy {
    /// The action away from saved routers.
    public var awayAction: PlaceAction {
        get {
            switch action {
            case "via": return .via
            case "direct": return .direct
            case "block": return .block
            default: return .tunnel
            }
        }
        set {
            action = newValue == .tunnel ? nil : newValue.rawValue
            if newValue != .via { via = nil }
        }
    }

    /// The router policy this policy uses at a router of the group (nil or
    /// empty: the router routes it by itself), as the helper decides it.
    public func routerPolicy(forGroup group: String?) -> String? {
        if let group, let chosen = groupPolicies?[group] { return chosen }
        return routerPolicy
    }

    /// Whether the policy names a router policy for any group.
    public var usesRouter: Bool {
        if routerPolicy?.isEmpty == false { return true }
        return groupPolicies?.values.contains { !$0.isEmpty } ?? false
    }
}

/// Tags typed as one line: split at commas (Chinese and Japanese keyboards
/// have their own), trimmed, no empty or repeated ones.
public enum Tags {
    public static func split(_ text: String) -> [String] {
        var out: [String] = []
        for part in text.split(whereSeparator: { ",，、".contains($0) }) {
            let t = part.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty && !out.contains(t) { out.append(t) }
        }
        return out
    }

    public static func join(_ tags: [String]) -> String { tags.joined(separator: ", ") }
}

extension RouterLink {
    /// The short form of a router key the router's own page shows: the
    /// first 8 bytes in hex, in groups of four digits (snake-core
    /// router.Fingerprint).
    public static func fingerprint(of key: String) -> String? {
        guard let bytes = Data(base64Encoded: key), bytes.count >= 8 else { return nil }
        let hex = bytes.prefix(8).map { String(format: "%02x", $0) }.joined()
        var groups: [String] = []
        var rest = Substring(hex)
        while !rest.isEmpty {
            groups.append(String(rest.prefix(4)))
            rest = rest.dropFirst(4)
        }
        return groups.joined(separator: " ")
    }
}
