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

extension Tunnel {
    public var isOpenVPN: Bool { type == TunnelType.openVPN }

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
