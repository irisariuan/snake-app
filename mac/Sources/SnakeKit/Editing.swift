import Foundation

extension ClientConfig {
    /// The next free policy id.
    public var nextPolicyID: Int { (policies.map(\.id).max() ?? 0) + 1 }

    /// A new, empty policy. Its kill switch starts on: traffic of a
    /// tunnel policy should not leave without a tunnel unless the
    /// person chooses so.
    public func newPolicy() -> Policy {
        var p = Policy(id: nextPolicyID, name: "")
        p.killSwitch = true
        // As the router's new policies: DNS over TLS and known DNS over
        // HTTPS refused, so programs fall back to plain DNS.
        var leak = Leak()
        leak.blockDoT = true
        leak.blockDoH = true
        p.leak = leak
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
        let taken = Set(tunnels.map(\.id))
        if !taken.contains(slug) { return slug }
        var n = 2
        while taken.contains("\(slug)-\(n)") { n += 1 }
        return "\(slug)-\(n)"
    }

    /// Names of the policies that use a tunnel.
    public func policies(using tunnelID: String) -> [String] {
        policies.filter { $0.tunnels.contains(tunnelID) }.map(\.name)
    }

    /// Adds a tunnel from an imported file (.conf is WireGuard, .ovpn is OpenVPN).
    public mutating func addTunnel(fileName: String, text: String) -> Tunnel {
        let url = URL(fileURLWithPath: fileName)
        let name = url.deletingPathExtension().lastPathComponent
        let type = url.pathExtension.lowercased() == "ovpn" ? TunnelType.openVPN : TunnelType.wireGuard
        let t = Tunnel(id: tunnelID(for: name), name: name, type: type, conf: text)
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

    public init(conf: String, pin: String) {
        self.conf = conf
        self.pin = pin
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
        let t = Tunnel(id: tunnelID(for: name), name: name, type: TunnelType.snakey, conf: made.conf)
        tunnels.append(t)
        return t
    }
}

extension Tunnel {
    public var isOpenVPN: Bool { type == TunnelType.openVPN }
    public var isSnakey: Bool { type == TunnelType.snakey }

    /// The kind of tunnel, as shown to people.
    public var kindName: String {
        switch type {
        case TunnelType.openVPN: "OpenVPN"
        case TunnelType.snakey: "Snakey"
        default: "WireGuard"
        }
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
        ByteCountFormatter.string(fromByteCount: Int64(clamping: self), countStyle: .binary)
    }
}

/// The `children:` option of app rules: a rule with it also covers the
/// programs that app starts (a terminal's commands, an editor's tools).
public enum AppRules {
    static let prefix = "children:"

    public static func hasChildren(_ rule: String) -> Bool {
        rule.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix(prefix)
    }

    /// True when there are rules and every one has the option.
    public static func allHaveChildren(_ rules: [String]) -> Bool {
        !rules.isEmpty && rules.allSatisfy(hasChildren)
    }

    /// Puts the option on every rule, or takes it off.
    public static func setChildren(_ rules: [String], _ on: Bool) -> [String] {
        rules.map { rule in
            var bare = rule.trimmingCharacters(in: .whitespaces)
            if hasChildren(bare) {
                bare = String(bare.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
            return on ? prefix + bare : bare
        }
    }
}

/// A tunnel profile edited by hand.
public enum TunnelProfile {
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

    /// Forgets a saved router.
    public mutating func forgetRouter(key: String) {
        routers.removeAll { $0.key == key }
    }

    /// The saved router with this key.
    public func savedRouter(key: String) -> RouterLink? {
        routers.first { $0.key == key }
    }

    /// Moves the older router choices kept in the policies (one router
    /// policy, or one per group) into each saved router, as the helper
    /// does when it reads such settings.
    public mutating func movePoliciesToRouters() {
        guard !routers.isEmpty else { return }
        for i in routers.indices {
            for p in policies {
                let key = String(p.id)
                if routers[i].policies?[key] != nil { continue }
                if let name = p.routerPolicy(forGroup: routers[i].group), !name.isEmpty {
                    routers[i].policies = (routers[i].policies ?? [:]).merging([key: name]) { a, _ in a }
                }
            }
        }
        for i in policies.indices {
            policies[i].routerPolicy = nil
            policies[i].groupPolicies = nil
        }
    }

    /// Whether a saved router carries the policy on its network.
    public func routerCarries(_ policy: Policy) -> Bool {
        policy.usesRouter || routers.contains { !($0.policies?[String(policy.id)] ?? "").isEmpty }
    }
}

extension RouterLink {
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

/// Tags typed as one line: split at commas, trimmed, no empty or repeated ones.
public enum Tags {
    public static func split(_ text: String) -> [String] {
        var out: [String] = []
        for part in text.split(separator: ",") {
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
