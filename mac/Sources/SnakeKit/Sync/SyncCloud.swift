import Foundation

/// The place where the person's devices leave the shared document: iCloud
/// (ICloud.swift), or memory for sample data and tests.
public protocol SyncCloud: Sendable {
    /// Whose place it is: an id that says nothing about the person.
    func account() async throws -> String
    /// What is there; nil: nothing.
    func read() async throws -> CloudCopy?
    /// Puts `data` in place of the copy with this tag (nil: of none), and
    /// returns its tag. Throws CloudError.changed when another device was
    /// faster.
    func write(_ data: Data, over tag: CloudTag?) async throws -> CloudTag
    /// Asks to be told when another device changes it.
    func watch() async throws
}

/// Names one version of the copy.
public struct CloudTag: Codable, Equatable, Sendable {
    let version: String
    /// What the cloud needs to replace that version.
    var record = Data()

    public static func == (a: CloudTag, b: CloudTag) -> Bool { a.version == b.version }
}

public struct CloudCopy: Equatable, Sendable {
    public var data: Data
    public var tag: CloudTag

    public init(data: Data, tag: CloudTag) {
        self.data = data
        self.tag = tag
    }
}

public enum CloudError: Error, Equatable {
    case noAccount
    /// Not allowed on this device, such as by a manager of it.
    case restricted
    /// Another device wrote since the copy was read.
    case changed
    /// The person deleted Snake's data in the iCloud settings.
    case erased
    case tooLarge
    case full
    /// It may work later.
    case unreachable
    case failed(String)

    /// Trying again later may help by itself.
    var passes: Bool { self == .unreachable || self == .changed }
}

extension CloudError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .noAccount: tr("This device is not signed in to iCloud, or iCloud is off for Snake. Look in the system's settings.")
        case .restricted: tr("This device is not allowed to use iCloud.")
        case .changed: tr("Another device is changing the policies at the moment. Snake tries again soon.")
        case .erased: tr("Snake's data was deleted from iCloud, so the sync was switched off. The policies on this device stay.")
        case .tooLarge: tr("The policies, rule lists and extensions are too large for iCloud. Remove what you do not need, or use an address for a long list.")
        case .full: tr("Your iCloud storage is full.")
        case .unreachable: tr("iCloud cannot be reached now. Snake tries again soon.")
        case .failed(let why): tr("iCloud answered with an error: \(why)")
        }
    }
}

extension SyncError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .newerApp: tr("Another device has a newer version of Snake. Update Snake on this device to sync again.")
        case .unreadable: tr("Snake cannot read what is in iCloud, so nothing was changed on this device.")
        case .locked: tr("The key for what Snake keeps in iCloud has not come to this device yet. Check on all your devices that Passwords and Keychain is on in the iCloud settings. If it never comes, start over in iCloud.")
        case .inTheOpen: tr("What is in iCloud now is not locked with the key of your devices, so it is not used here. An older version of Snake may have put it there. Update Snake on all your devices, then start over in iCloud.")
        case .noExits: tr("The helper is older than this app. Update it to sync again.")
        case .exitsPending: tr("Snake is still making the exits of your policies.")
        case .extensionNamedAlike(let policy, let name): tr("The policy “\(policy)” asks the router’s extension “\(name)”, and one of this device has the same name. Give that one another name to sync again.")
        case .extensionsTooLarge: tr("The extensions of your devices together are too many or too large (64 extensions and 1 MB are the most). Remove some to sync again.")
        }
    }
}

/// A cloud in memory.
public actor MemoryCloud: SyncCloud {
    private var copy: CloudCopy?
    private var writes = 0
    private var owner: String
    /// What the next calls throw.
    private var failure: CloudError?
    private var erased = false

    public init(owner: String = "sample", copy: Data? = nil) {
        self.owner = owner
        self.copy = copy.map { CloudCopy(data: $0, tag: CloudTag(version: "0")) }
    }

    public func account() throws -> String {
        try fail()
        return owner
    }

    public func read() throws -> CloudCopy? {
        try fail()
        if erased { throw CloudError.erased }
        return copy
    }

    public func write(_ data: Data, over tag: CloudTag?) throws -> CloudTag {
        try fail()
        guard tag == copy?.tag else { throw CloudError.changed }
        writes += 1
        erased = false
        let new = CloudCopy(data: data, tag: CloudTag(version: "\(writes)"))
        copy = new
        return new.tag
    }

    public func watch() throws {}

    private func fail() throws {
        if let failure { throw failure }
    }

    // For tests.
    var written: Int { writes }
    func set(failure: CloudError?) { self.failure = failure }
    func set(owner: String) { self.owner = owner }
    func empty() { copy = nil }
    /// As when the person deletes the data in the system's settings.
    func erase() { (copy, erased) = (nil, true) }
}
