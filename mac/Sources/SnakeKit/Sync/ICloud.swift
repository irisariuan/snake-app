#if canImport(CloudKit)
import CloudKit
import Foundation

/// The person's private iCloud database. The document is one record in a zone
/// of its own, with encrypted contents (CKRecord.encryptedValues). Only with
/// Advanced Data Protection are the keys for that on the person's devices
/// alone, so what is secret is sealed before (SyncSafe).
public struct ICloud: SyncCloud {
    private static let zone = CKRecordZone.ID(zoneName: "Policies")
    private static let type = "Policies", field = "data", subscription = "policies"
    /// A record holds 1 MB (CKRecord); some of it for what the system adds.
    private static let limit = 900_000

    private let container: CKContainer
    private let id: CKRecord.ID

    /// nil: this build is not signed for iCloud. Without that entitlement
    /// CloudKit ends the app, so the build says so in its Info.plist.
    /// - Parameter record: which of the zone's. All are of one type, so that a
    ///   new one needs nothing in CloudKit's production schema.
    public init?(record: String = "policies", bundle: Bundle = .main) {
        guard let id = bundle.object(forInfoDictionaryKey: "SnakeICloud") as? String, !id.isEmpty else { return nil }
        container = CKContainer(identifier: id)
        self.id = CKRecord.ID(recordName: record, zoneID: Self.zone)
    }

    public func account() async throws -> String {
        try await Self.asking {
            switch try await container.accountStatus() {
            case .available: break
            case .noAccount: throw CloudError.noAccount
            case .restricted: throw CloudError.restricted
            default: throw CloudError.unreachable
            }
            return try await container.userRecordID().recordName
        }
    }

    public func read() async throws -> CloudCopy? {
        do {
            let r = try await run { try await $0.record(for: id) }
            guard let packed: Data = r.encryptedValues[Self.field],
                  let data = try? (packed as NSData).decompressed(using: .zlib) as Data else { throw SyncError.unreadable }
            return CloudCopy(data: data, tag: Self.tag(r))
        } catch let e as CKError where e.code == .unknownItem {
            return nil
        } catch let e as CKError where e.code == .zoneNotFound {
            // After the person started their iCloud Keychain over, nothing can
            // read what was there: "Delete the relevant zones. Recreate the
            // relevant zones. Upload the locally cached data" (Apple,
            // Encrypting User Data).
            if (e.userInfo[CKErrorUserDidResetEncryptedDataKey] as? NSNumber)?.boolValue == true {
                _ = try await run { try await $0.deleteRecordZone(withID: Self.zone) }
            }
            return nil
        } catch {
            throw Self.said(error)
        }
    }

    public func write(_ data: Data, over tag: CloudTag?) async throws -> CloudTag {
        let packed = try (data as NSData).compressed(using: .zlib) as Data
        guard packed.count <= Self.limit else { throw CloudError.tooLarge }
        let r = tag.flatMap { Self.record(of: $0.record) } ?? CKRecord(recordType: Self.type, recordID: id)
        r.encryptedValues[Self.field] = packed
        do {
            return try await save(r)
        } catch let e as CKError where e.code == .zoneNotFound || e.code == .userDeletedZone {
            // Read just before this: a copy that was there is gone now.
            guard tag == nil else { throw CloudError.changed }
            do {
                _ = try await run { try await $0.save(CKRecordZone(zoneID: Self.zone)) }
                return try await save(r)
            } catch {
                throw Self.said(error)
            }
        } catch {
            throw Self.said(error)
        }
    }

    /// Refused when the record changed since `r` was read.
    private func save(_ r: CKRecord) async throws -> CloudTag {
        let (saved, _) = try await run {
            try await $0.modifyRecords(saving: [r], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: true)
        }
        guard let result = saved[r.recordID] else { throw CloudError.unreachable }
        return Self.tag(try result.get())
    }

    /// Silent notices: nothing is shown to the person.
    public func watch() async throws {
        let s = CKRecordZoneSubscription(zoneID: Self.zone, subscriptionID: Self.subscription)
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        s.notificationInfo = info
        _ = try await run { try await $0.save(s) }
    }

    // MARK: Asking

    /// In seconds: by itself CloudKit goes on trying for days.
    private func run<T>(_ body: @Sendable (CKDatabase) async throws -> T) async throws -> T {
        let c = CKOperation.Configuration()
        c.qualityOfService = .userInitiated
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 30
        do {
            return try await container.privateCloudDatabase.configuredWith(configuration: c, body: body)
        } catch {
            throw Self.cause(error)
        }
    }

    /// The one thing's error out of that of a whole request.
    private static func cause(_ error: Error) -> Error {
        guard let e = error as? CKError, e.code == .partialFailure else { return error }
        return e.partialErrorsByItemID?.values.first { ($0 as? CKError)?.code != .batchRequestFailed } ?? error
    }

    private static func asking<T>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch { throw said(error) }
    }

    /// With the record's fields for the system, without its contents.
    private static func tag(_ r: CKRecord) -> CloudTag {
        let c = NSKeyedArchiver(requiringSecureCoding: true)
        r.encodeSystemFields(with: c)
        c.finishEncoding()
        return CloudTag(version: r.recordChangeTag ?? UUID().uuidString, record: c.encodedData)
    }

    private static func record(of tag: Data) -> CKRecord? {
        guard let c = try? NSKeyedUnarchiver(forReadingFrom: tag) else { return nil }
        defer { c.finishDecoding() }
        return CKRecord(coder: c)
    }

    private static func said(_ error: Error) -> Error {
        guard let e = error as? CKError else { return error }
        switch e.code {
        case .notAuthenticated: return CloudError.noAccount
        case .managedAccountRestricted: return CloudError.restricted
        case .serverRecordChanged, .unknownItem, .zoneNotFound: return CloudError.changed
        case .userDeletedZone: return CloudError.erased
        case .limitExceeded: return CloudError.tooLarge
        case .quotaExceeded: return CloudError.full
        case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited, .zoneBusy, .serverResponseLost,
             .accountTemporarilyUnavailable, .operationCancelled:
            return CloudError.unreachable
        default:
            // Its number is all that helps; the text may name the account.
            return CloudError.failed("CloudKit \(e.code.rawValue)")
        }
    }
}
#endif
