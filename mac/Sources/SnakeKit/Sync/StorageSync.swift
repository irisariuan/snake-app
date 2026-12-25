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

    /// Whether it passes by itself.
    static func passes(_ error: Error) -> Bool {
        switch error {
        case let e as CloudError: e.passes
        case is CancellationError, HelperError.notRunning, HelperError.badReply: true
        case HelperError.refused(let why): why.contains("routing is st") || why.contains("try it again") // stopped, starting
        default: false
        }
    }

    /// Whether nothing can be done with what is in iCloud but to replace it.
    static func cannotOpen(_ error: Error) -> Bool {
        if case HelperError.refused(let why) = error { return why.contains("in iCloud cannot be read") }
        return error is Problem
    }

    /// Set while a storage was emptied and iCloud was not told yet: the
    /// extension may be deleted by then. Another one each time.
    nonisolated static var owed: String? {
        get { UserDefaults.standard.string(forKey: "extensionStoragesOwed") }
        set { UserDefaults.standard.set(newValue, forKey: "extensionStoragesOwed") }
    }

    /// Scripts can write at each connection, and each upload wakes the other
    /// devices: without a pause two of them would go on and on.
    private static let pause = Duration.seconds(4 * 60) // shorter than between two rounds
    private var uploaded: ContinuousClock.Instant?

    /// One round. Nothing is read or written unless an extension here may use a
    /// storage in iCloud, or did until one was emptied.
    /// - Parameters:
    ///   - fresh: what is in iCloud is replaced without a look at it.
    ///   - urgent: uploads also soon after the last time.
    ///   - isOn: false once the person switched the sync off.
    func round(fresh: Bool = false, urgent: Bool = false, isOn: @MainActor () -> Bool = { true }) async throws {
        guard let helper = helper() else { throw CancellationError() }
        guard try await helper.status().knows("extensions_cloud") else { return }
        let owed = Self.owed
        if owed == nil, !fresh {
            guard try await helper.extensions().contains(where: { $0.wishes.contains { $0.icloud == true && $0.open == true } }) else { return }
        }
        let now = fresh || urgent || owed != nil || uploaded.map { $0.duration(to: .now) >= Self.pause } ?? true
        try await exchange(with: helper, fresh: fresh, uploads: now, isOn: isOn)
        if now, Self.owed == owed { Self.owed = nil }
    }

    private func exchange(with helper: any HelperAPI, fresh: Bool, uploads: Bool, isOn: @MainActor () -> Bool) async throws {
        for _ in 0..<5 {
            let copy = try await cloud.read()
            var key: String?, doc = ""
            if let copy, !fresh {
                (key, doc) = try await open(copy.data)
            }
            guard isOn() else { throw CancellationError() }
            var new = try await helper.meetInCloud(doc)
            if new == nil, fresh, copy != nil { new = #"{"format":1,"areas":{}}"# } // nothing is stored here
            guard let new, uploads else { return }
            let sealed = try await seal(new, key)
            guard isOn() else { throw CancellationError() }
            do {
                _ = try await cloud.write(sealed, over: copy?.tag)
                uploaded = .now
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
