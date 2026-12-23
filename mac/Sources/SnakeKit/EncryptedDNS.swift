import Foundation

/// The device-wide switches of encrypted DNS, as on the snake router.
/// Refused, programs fall back to plain DNS, which the helper answers
/// itself (over UDP and TCP, to any address).
public enum EncryptedDNS {
    public enum Mode: String, CaseIterable, Sendable {
        /// Each policy's leak protection decides (the default).
        case policy
        /// Refused for every app, unless its policy chose otherwise.
        case always
        /// Allowed for every app, unless its policy chose otherwise.
        case never

        public init(_ raw: String?) { self = Mode(rawValue: raw ?? "") ?? .policy }

        /// What goes in the config: nil for the default.
        public var stored: String? { self == .policy ? nil : rawValue }
    }

    /// The names that make Firefox turn its DNS over HTTPS off and Apple
    /// devices turn iCloud Private Relay off (helper config.CanaryDomains).
    public static let canaryNames = ["use-application-dns.net", "mask.icloud.com", "mask-h2.icloud.com", "mask-api.icloud.com"]

    /// One line for the Policies page.
    public static func summary(_ c: ClientConfig) -> String {
        func part(_ what: String, _ m: Mode) -> String {
            switch m {
            case .policy: return tr("\(what) blocked by policy")
            case .always: return tr("\(what) blocked for all apps")
            case .never: return tr("\(what) allowed")
            }
        }
        var parts = [part("DoT", Mode(c.blockDoT)), part("DoH", Mode(c.blockDoH))]
        parts.append(c.dohCanary ?? true ? tr("Firefox and Private Relay told to use plain DNS") : tr("canary names answered"))
        return parts.joined(separator: ", ")
    }
}

extension ClientConfig {
    /// `leak` without the encrypted DNS values that a device-wide "for all
    /// apps" wins over (the core's Config.chosen): they count as not set.
    public func chosen(_ leak: Leak) -> Leak {
        var l = leak
        if dotMode != .policy && l.ownDoT != true { l.blockDoT = nil }
        if dohMode != .policy && l.ownDoH != true { l.blockDoH = nil }
        return l
    }

    /// What the encrypted DNS settings a policy or folder does not set come
    /// to. `above` is what `effective` gives for the levels above it.
    public func inheritedDNS(_ above: Leak) -> (dot: Bool, doh: Bool, canary: Bool) {
        (above.blockDoT ?? (dotMode == .always), above.blockDoH ?? (dohMode == .always), above.dohCanary ?? canaryOn)
    }

    public var dotMode: EncryptedDNS.Mode {
        get { EncryptedDNS.Mode(blockDoT) }
        set { blockDoT = newValue.stored }
    }

    public var dohMode: EncryptedDNS.Mode {
        get { EncryptedDNS.Mode(blockDoH) }
        set { blockDoH = newValue.stored }
    }

    public var canaryOn: Bool {
        get { dohCanary ?? true }
        set { dohCanary = newValue ? nil : false }
    }

    public var readsServerNames: Bool {
        get { sniffSNI ?? false }
        set { sniffSNI = newValue ? true : nil }
    }
}

extension Leak {
    /// The person's choice for this policy or folder; it wins over the
    /// device-wide setting. nil: as the level above.
    public mutating func choose(dot: Bool?) {
        blockDoT = dot
        ownDoT = dot == nil ? nil : true
    }

    public mutating func choose(doh: Bool?) {
        blockDoH = doh
        ownDoH = doh == nil ? nil : true
    }
}
