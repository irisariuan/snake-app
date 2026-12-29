import Foundation

/// A sample of devices that sync through this Mac.
extension DemoHelper {
    static func sampleSyncHome() -> SyncHomeView {
        var v = SyncHomeView()
        v.on = true
        v.port = 7447
        v.status.on = true
        v.status.running = true
        v.devices = [.init(name: "Pixel", pin: "sha256:sample-pixel"), .init(name: "Laptop", pin: "sha256:sample-laptop")]
        v.doc = SyncCopy(tag: "3", at: Date(timeIntervalSinceNow: -240), by: "Pixel")
        v.copies = [SyncCopy(tag: "2", at: Date(timeIntervalSinceNow: -10_800), by: "Laptop"), SyncCopy(tag: "1", at: Date(timeIntervalSinceNow: -86_400), by: "Pixel")]
        return v
    }

    public func syncHome() async throws -> SyncHomeView { syncHomeView }

    public func setSyncHome(on: Bool, port: Int) async throws -> SyncHomeView {
        syncHomeView.on = on
        syncHomeView.status.on = on
        syncHomeView.status.running = on
        return syncHomeView
    }

    public func removeSyncDevice(_ name: String) async throws -> SyncHomeView {
        syncHomeView.devices.removeAll { $0.name == name }
        return syncHomeView
    }

    public func restoreSync(_ tag: String) async throws -> SyncHomeView {
        guard let copy = syncHomeView.copies.first(where: { $0.tag == tag }) else { throw HelperError.refused("there is no such copy") }
        syncHomeView.copies.insert(syncHomeView.doc, at: 0)
        syncHomeView.doc = SyncCopy(tag: UUID().uuidString, at: Date(), by: copy.by)
        return syncHomeView
    }

    public func clearSyncHome() async throws -> SyncHomeView {
        syncHomeView.doc = SyncCopy()
        syncHomeView.copies = []
        return syncHomeView
    }

    public func syncHomePairStart() async throws -> ServerPairing {
        var p = try await serverPairStart(name: "")
        p.qr = Snakey.syncPrefix + "192.168.50.12:7445"
        pairing = p
        return p
    }

    public func syncHomePairStatus() async throws -> ServerPairing {
        let devices = serverConfig.devices
        let p = try await serverPairStatus()
        if serverConfig.devices != devices {
            serverConfig.devices = devices
            syncHomeView.devices.append(.init(name: "Tablet", pin: "sha256:sample-\(p.id)"))
        }
        return p
    }

    public func syncHomePairCancel(id: String) async throws { try await serverPairCancel(id: id) }
}
