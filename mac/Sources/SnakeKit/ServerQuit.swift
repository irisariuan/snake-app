import Foundation

/// The server's part of a quit, which holds the main thread: no edit
/// takes its turn any more, so those not answered yet go out here.
extension ServerEdits {
    /// Sends them, waiting at most until `end`. The one under way is sent
    /// again: made twice, an edit is the same.
    public func saveHeld(until end: DispatchTime, helper: any HelperAPI) -> QuitSave {
        guard waiting > 0 else { return .done }
        // Clients first: a new device may take a removed one's name.
        let clients = clientsToRemove
        let has: ServerConfig?
        switch Self.held(until: end, {
            for client in clients {
                do {
                    _ = try await helper.removeVPNClient(client.vpn, name: client.name)
                } catch HelperError.refused(let why) where why.contains("no client is called") || why.contains("no OpenVPN client") {
                    // Gone already (the second is what older helpers say).
                }
            }
            return try await helper.server()
        }) {
        case nil: return .unanswered
        case .failure(HelperError.refused(let why)): return .refused(why)
        case .failure: return .done // Not running or not readable: nothing to save to.
        case .success(let view): has = view.config
        }
        let new = shown(on: has)
        let end = Self.held(until: end) { () -> (why: String, has: ServerConfig?)? in
            do {
                _ = try await helper.setServer(new)
                return nil
            } catch HelperError.refused(let why) {
                return (why, try await helper.server().config)
            }
        }
        switch end {
        case nil: return .unanswered
        case .success(let refusal?):
            // Saved, though it could not start, is saved.
            if let has = refusal.has, shown(on: has) == has { return .done }
            return .refused(refusal.why)
        default: return .done
        }
    }

    /// Runs a call to the helper while this thread waits for it, at most
    /// until `end` (nil then).
    private nonisolated static func held<T: Sendable>(
        until end: DispatchTime, _ call: @escaping @Sendable () async throws -> T
    ) -> Result<T, Error>? {
        let done = DispatchSemaphore(value: 0)
        let box = Box<T>()
        Task.detached {
            do { box.end = .success(try await call()) } catch { box.end = .failure(error) }
            done.signal()
        }
        // Read only after the task's signal, which comes after its write.
        return done.wait(timeout: end) == .success ? box.end : nil
    }

    private final class Box<T: Sendable>: @unchecked Sendable {
        var end: Result<T, Error>?
    }
}
