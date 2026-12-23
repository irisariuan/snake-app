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
        var from: ServerView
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
        case .success(let view): from = view
        }
        var left = Self.tries
        while true {
            left -= 1
            let new = shown(on: from.config)
            let answer = Self.held(until: end) { [from] () -> (error: HelperError, has: ServerView?)? in
                do {
                    _ = try await helper.setServer(new, revision: from.revision)
                    return nil
                } catch let error as HelperError {
                    guard case .refused = error else { throw error }
                    return (error, try? await helper.server())
                }
            }
            switch answer {
            case nil: return .unanswered
            case .success(let refusal?):
                // Saved, though it could not start, is saved.
                if let has = refusal.has?.config, shown(on: has) == has { return .done }
                if left > 0, let has = refusal.has, HelperError.changedMeanwhile(refusal.error) {
                    from = has
                    continue
                }
                guard case .refused(let why) = refusal.error else { return .done }
                return .refused(why)
            default: return .done
            }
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

extension QuitSave {
    /// Makes calls again that a quit found without an answer, one after
    /// another, while this thread waits at most until `end`. For calls
    /// that may be made twice. The first refusal is told.
    public static func sending(_ calls: [@Sendable () async throws -> Void], until end: DispatchTime) -> QuitSave {
        guard !calls.isEmpty else { return .done }
        let done = DispatchSemaphore(value: 0)
        let box = Refusal()
        Task.detached {
            for call in calls {
                do { try await call() } catch HelperError.refused(let why) {
                    if box.why == nil { box.why = why }
                } catch {
                    // Not running or not readable: nothing to send to.
                }
            }
            done.signal()
        }
        // Read only after the task's signal, which comes after its writes.
        guard done.wait(timeout: end) == .success else { return .unanswered }
        return box.why.map { .refused($0) } ?? .done
    }

    private final class Refusal: @unchecked Sendable { var why: String? }

    /// The end of a computer's part of a quit, in words that name it.
    public func at(_ computer: String) -> QuitSave {
        switch self {
        case .done: return .done
        case .told(let words): return .told(tr("On \(computer): ") + words)
        case .refused(let why): return .told(tr("On \(computer): the last change was not made. ") + why)
        case .unanswered: return .told(tr("\(computer) did not answer within five seconds. It may still take your last change."))
        }
    }
}
