import Foundation

/// One step at a time, in the order they were asked for.
///
/// For work whose steps take a moment and must not run beside each
/// other: reading and writing the system's VPN configuration
/// (VPNController). A step asked for while another runs waits for it,
/// and for the ones asked before it.
@MainActor
public final class Turns {
    private var taken = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init() {}

    /// Runs `step` when the steps asked for before it have ended, and
    /// gives back what it gives. A step that throws ends its turn as
    /// any other does.
    public func run<T>(_ step: @MainActor () async throws -> T) async rethrows -> T {
        if taken {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            taken = true
        }
        defer {
            // The turn goes straight to the next one waiting, so a step
            // asked for at this moment cannot get in before it.
            if waiting.isEmpty {
                taken = false
            } else {
                waiting.removeFirst().resume()
            }
        }
        return try await step()
    }
}
