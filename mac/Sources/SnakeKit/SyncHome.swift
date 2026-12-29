import Foundation

// This Mac as the home device: the person's Windows and Android devices
// leave the policies they share on it, locked (snake-core shared/synchome).
// It has no key for them. The Mac's own policies sync through iCloud.

/// A version of what the devices keep here (snake-core synchome.Info).
public struct SyncCopy: Codable, Equatable, Identifiable, Sendable {
    /// Empty: nothing is kept yet.
    public var tag = ""
    public var at: Date?
    /// The device that wrote it.
    public var by: String?
    public var id: String { tag }

    public init(tag: String = "", at: Date? = nil, by: String? = nil) {
        self.tag = tag
        self.at = at
        self.by = by
    }
}

/// Which devices sync here, and what they keep (snake-core synchome.HomeView).
public struct SyncHomeView: Decodable, Equatable, Sendable {
    public var on = false
    public var port = 0
    @NullAsEmpty public var devices: [ControlView.Controller] = []
    public var status = ControlView.Status()
    /// Its file cannot be read; nothing can be changed until it is mended.
    public var fileError: String?
    public var doc = SyncCopy()
    /// Earlier versions, the newest first.
    @NullAsEmpty public var copies: [SyncCopy] = []
    /// What is kept cannot be read: an earlier version can be put back, or
    /// it begins anew. trouble says more.
    public var damaged: Bool?
    public var trouble: String?

    enum CodingKeys: String, CodingKey {
        case on, port, devices, status, doc, copies, damaged, trouble
        case fileError = "file_error"
    }

    public init() {}

    /// The helper pairs only once it listens.
    public var pairs: Bool { on && status.running }
}

/// The helper's calls about it. They work only while routing runs.
public protocol SyncHomeAPI: Sendable {
    func syncHome() async throws -> SyncHomeView
    func setSyncHome(on: Bool, port: Int) async throws -> SyncHomeView
    func removeSyncDevice(_ name: String) async throws -> SyncHomeView
    /// Puts an earlier version back.
    func restoreSync(_ tag: String) async throws -> SyncHomeView
    /// Forgets what is kept, with the earlier versions.
    func clearSyncHome() async throws -> SyncHomeView
    /// Waits for one device, on which the person enters the icons.
    func syncHomePairStart() async throws -> ServerPairing
    func syncHomePairStatus() async throws -> ServerPairing
    func syncHomePairCancel(id: String) async throws
}

extension SyncHomeAPI {
    private var no: HelperError { .refused(tr("devices cannot sync through this one")) }

    public func syncHome() async throws -> SyncHomeView { throw no }
    public func setSyncHome(on: Bool, port: Int) async throws -> SyncHomeView { throw no }
    public func removeSyncDevice(_ name: String) async throws -> SyncHomeView { throw no }
    public func restoreSync(_ tag: String) async throws -> SyncHomeView { throw no }
    public func clearSyncHome() async throws -> SyncHomeView { throw no }
    public func syncHomePairStart() async throws -> ServerPairing { throw no }
    public func syncHomePairStatus() async throws -> ServerPairing { throw no }
    public func syncHomePairCancel(id: String) async throws { throw no }
}

extension Snakey {
    /// What the QR code of a home device that waits starts with.
    public static let syncPrefix = "snake-sync:"

    /// A home device's address or QR code in what the person typed; nil: none.
    public static func syncTarget(in text: String) -> String? { target(in: text, prefix: syncPrefix) }
}
