import Foundation

// The document as it lies in iCloud. One with exits (format 9) is sealed whole
// with the key for the tunnels, which only the person's devices have: only its
// format can be read without it, so that an older app knows to stop. The
// tunnels in it are sealed once more, for a device that does not sync them.

/// Before it is sealed: afterwards nothing makes it smaller.
enum Packed {
    #if canImport(CloudKit)
    static func make(_ d: Data) throws -> Data { try (d as NSData).compressed(using: .zlib) as Data }
    static func open(_ d: Data) throws -> Data {
        do { return try (d as NSData).decompressed(using: .zlib) as Data } catch { throw SyncError.unreadable }
    }
    #else
    static func make(_ d: Data) throws -> Data { d }
    static func open(_ d: Data) throws -> Data { d }
    #endif
}

extension SyncDoc {
    private struct Sealed: Codable {
        var format: Int
        var sealed: SealedVault?
    }

    /// A document from iCloud, and the key (its id) that it is sealed with.
    static func open(_ data: Data, with safe: any SyncSafe) throws -> (doc: SyncDoc, key: String?) {
        let outside = try JSONDecoder().decode(Sealed.self, from: data)
        guard outside.format <= format else { throw SyncError.newerApp }
        guard outside.format >= exitsFormat else { return (try read(data), nil) }
        guard let sealed = outside.sealed else { throw SyncError.unreadable }
        let inside: Data
        do {
            inside = try Packed.open(safe.open(sealed))
        } catch SafeError.noKey {
            throw SyncError.locked
        }
        let doc = try read(inside)
        guard doc.byExits else { throw SyncError.unreadable }
        return (doc, sealed.key)
    }

    /// For iCloud. key: the one it was sealed with there; nil: any that this
    /// device has, or a new one.
    func sealed(with safe: any SyncSafe, key: String?) throws -> Data {
        guard byExits else { return try data() }
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return try e.encode(Sealed(format: format, sealed: safe.seal(Packed.make(data()), with: key)))
    }
}
