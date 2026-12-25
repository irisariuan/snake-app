import Foundation

/// Carries what extensions store in iCloud between there and the core, which
/// puts it together with what is on this device (snake-core
/// shared/extension/cloud.go). It is sealed with the key for the tunnels, which
/// is in the person's iCloud Keychain only.
@MainActor
public final class StorageSync {
    private let cloud: any SyncCloud
    private let safe: any SyncSafe
    private let helper: @MainActor () -> (any HelperAPI)?

    /// - Parameter helper: nil while nothing answers.
    init(cloud: any SyncCloud, safe: any SyncSafe, helper: @escaping @MainActor () -> (any HelperAPI)?) {
        self.cloud = cloud
        self.safe = safe
        self.helper = helper
    }

    enum Problem: LocalizedError {
        /// This device cannot open what is there.
        case locked

        var errorDescription: String? {
            tr("This device cannot open what your extensions stored in iCloud: its key has not come here yet. Check on all devices that Passwords and Keychain is on in the iCloud settings. If it never comes, start over: iCloud then has what is on your devices.")
        }
    }

    /// Whether a storage was emptied and iCloud was not told yet. The extension
    /// may be deleted by then.
    nonisolated static var owed: Bool {
        get { UserDefaults.standard.bool(forKey: "extensionStoragesOwed") }
        set { UserDefaults.standard.set(newValue ? true : nil, forKey: "extensionStoragesOwed") }
    }

    /// One round. Nothing is read or written unless an extension here asks for
    /// a storage in iCloud, or did until one was emptied.
    /// - Parameter fresh: what is in iCloud is replaced without a look at it.
    func round(fresh: Bool = false) async throws {
        guard let helper = helper(), try await helper.status().knows("extensions_cloud") else { return }
        let owed = Self.owed
        if !owed {
            guard try await helper.extensions().contains(where: { $0.wishes.contains { $0.icloud == true } }) else { return }
        }
        // One that is emptied meanwhile sets it again.
        Self.owed = false
        do {
            try await exchange(with: helper, fresh: fresh)
        } catch {
            if owed { Self.owed = true }
            throw error
        }
    }

    private func exchange(with helper: any HelperAPI, fresh: Bool) async throws {
        for _ in 0..<5 {
            let copy = try await cloud.read()
            var key: String?, doc = ""
            if let copy, !fresh {
                (key, doc) = try await open(copy.data)
            }
            guard let new = try await helper.meetInCloud(doc) else { return }
            let sealed = try await seal(new, key)
            do {
                _ = try await cloud.write(sealed, over: copy?.tag)
                return
            } catch CloudError.changed {
                continue
            }
        }
        throw CloudError.changed
    }

    private func open(_ data: Data) async throws -> (String, String) {
        try await Task.detached { [safe] in
            guard let sealed = try? JSONDecoder().decode(SealedVault.self, from: data) else { throw Problem.locked }
            do {
                return (sealed.key, String(decoding: try Self.unpacked(safe.open(sealed)), as: UTF8.self))
            } catch SafeError.noKey, SyncError.unreadable {
                throw Problem.locked
            }
        }.value
    }

    private func seal(_ doc: String, _ key: String?) async throws -> Data {
        try await Task.detached { [safe] in
            try JSONEncoder().encode(safe.seal(Self.packed(Data(doc.utf8)), with: key))
        }.value
    }

    // Before it is sealed: afterwards nothing makes it smaller.
    #if canImport(CloudKit)
    private nonisolated static func packed(_ d: Data) throws -> Data { try (d as NSData).compressed(using: .zlib) as Data }
    private nonisolated static func unpacked(_ d: Data) throws -> Data {
        do { return try (d as NSData).decompressed(using: .zlib) as Data } catch { throw SyncError.unreadable }
    }
    #else
    private nonisolated static func packed(_ d: Data) -> Data { d }
    private nonisolated static func unpacked(_ d: Data) -> Data { d }
    #endif
}

extension Notification.Name {
    /// An extension was allowed or a storage emptied: iCloud may need to know.
    static let extensionStorages = Notification.Name("SnakeExtensionStorages")
}
