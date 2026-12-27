import Foundation
#if canImport(CryptoKit)
import CryptoKit
import Security
#endif

/// Seals the tunnels before they go to iCloud, and opens them.
public protocol SyncSafe: Sendable {
    /// Throws SafeError.noKey while this device lacks the key.
    /// - Parameter about: what it was sealed as: nothing opens as another thing.
    func open(_ sealed: SealedVault, about: String) throws -> Data
    /// With the key named, or without a name with any that is there, or a new one.
    func seal(_ data: Data, with key: String?, about: String) throws -> SealedVault
}

extension SyncSafe {
    func open(_ sealed: SealedVault) throws -> Data { try open(sealed, about: "") }
    func seal(_ data: Data, with key: String?) throws -> SealedVault { try seal(data, with: key, about: "") }
}

public enum SafeError: Error, Equatable {
    case noKey
    /// The system's keychain refused, with its number.
    case keychain(Int)

    /// The device was not unlocked since it started: later it opens.
    var passes: Bool {
        // errSecInteractionNotAllowed
        self == .keychain(-25308)
    }
}

extension SafeError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .noKey: tr("The key for the tunnels in iCloud has not come to this device yet. Check on both devices that Passwords and Keychain is on in the iCloud settings. If it never comes, switch this off, remove the tunnels from iCloud and switch it on again.")
        case .keychain(let code): tr("The keychain of this device refused the key for what Snake keeps in iCloud (error \("\(code)")).")
        }
    }
}

#if canImport(CryptoKit)
/// The key is in the person's iCloud Keychain, which Apple cannot read; the
/// contents of iCloud's other data it can, unless the person switched on
/// Advanced Data Protection (Apple Platform Security). So the sealed tunnels
/// and their key never lie in the same place.
struct KeychainSafe: SyncSafe {
    private static let service = "Snake tunnels in iCloud"

    func open(_ sealed: SealedVault, about: String) throws -> Data {
        guard let key = try keys(named: sealed.key).first?.key else { throw SafeError.noKey }
        do {
            return try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: sealed.data), using: key, authenticating: Data((about + sealed.key).utf8))
        } catch {
            throw SyncError.unreadable
        }
    }

    func seal(_ data: Data, with name: String?, about: String) throws -> SealedVault {
        let found = try keys(named: name).min { $0.id < $1.id }
        if name != nil, found == nil { throw SafeError.noKey }
        let (id, key) = try found ?? make()
        return SealedVault(key: id, data: try ChaChaPoly.seal(data, using: key, authenticating: Data((about + id).utf8)).combined)
    }

    private func query(_ more: [CFString: Any]) -> CFDictionary {
        // Without an access group: the app's own, which is the same on the
        // Mac and the iPhone as both have one bundle id.
        [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrSynchronizable: true,
         kSecUseDataProtectionKeychain: true].merging(more) { _, new in new } as CFDictionary
    }

    private func keys(named id: String?) throws -> [(id: String, key: SymmetricKey)] {
        // One by one: the contents of several passwords cannot be asked for at
        // once (SecItemCopyMatching).
        let ids = try id.map { [$0] } ?? (find([kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitAll]) as? [[CFString: Any]] ?? [])
            .compactMap { $0[kSecAttrAccount] as? String }
        return try ids.compactMap { id in
            guard let data = try find([kSecAttrAccount: id, kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) as? Data, data.count == 32 else { return nil }
            return (id, SymmetricKey(data: data))
        }
    }

    private func find(_ more: [CFString: Any]) throws -> CFTypeRef? {
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query(more), &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SafeError.keychain(Int(status)) }
        return out
    }

    private func make() throws -> (id: String, key: SymmetricKey) {
        let id = UUID().uuidString.lowercased(), key = SymmetricKey(size: .bits256)
        // After the first unlock: a silent notice can come while it is locked.
        let status = SecItemAdd(query([kSecAttrAccount: id, kSecValueData: key.withUnsafeBytes { Data($0) },
                                       kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock]), nil)
        guard status == errSecSuccess else { throw SafeError.keychain(Int(status)) }
        return (id, key)
    }
}
#endif

/// Seals nothing: for sample data and tests, which stay in memory.
final class MemorySafe: SyncSafe, @unchecked Sendable {
    private let lock = NSLock()
    private var ids: Set<String>

    init(keys: Set<String> = []) { ids = keys }

    var keys: Set<String> {
        get { lock.withLock { ids } }
        set { lock.withLock { ids = newValue } }
    }

    func open(_ sealed: SealedVault, about: String) throws -> Data {
        guard keys.contains(sealed.key) else { throw SafeError.noKey }
        return sealed.data
    }

    func seal(_ data: Data, with key: String?, about: String) throws -> SealedVault {
        if let key, !keys.contains(key) { throw SafeError.noKey }
        let id = key ?? keys.min() ?? UUID().uuidString
        lock.withLock { _ = ids.insert(id) }
        return SealedVault(key: id, data: data)
    }
}
