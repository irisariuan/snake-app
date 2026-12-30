import Foundation
import Observation
#if canImport(SwiftUI)
import SwiftUI
#endif

/// Whether the person can see a window. A page that reads something again and
/// again rests with `pause`, which lasts for as long as nobody can see it. On
/// the iPhone, and where nobody says otherwise, it is always seen.
@MainActor
@Observable
public final class SeenWindow {
    public nonisolated static let always = SeenWindow()

    public private(set) var isSeen = true
    @ObservationIgnored private var waiting: [UUID: CheckedContinuation<Void, Never>] = [:]

    public nonisolated init() {}

    public func set(_ seen: Bool) {
        guard seen != isSeen else { return }
        isSeen = seen
        guard seen else { return }
        let all = waiting.values
        waiting = [:]
        all.forEach { $0.resume() }
    }

    /// Waits, and then until the window can be seen. Ends at once when the
    /// task is cancelled.
    public func pause(_ length: Duration) async {
        try? await Task.sleep(for: length, tolerance: length / 10)
        while !isSeen, !Task.isCancelled { await seenAgain() }
    }

    private func seenAgain() async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                if isSeen || Task.isCancelled { c.resume() } else { waiting[id] = c }
            }
        } onCancel: {
            Task { @MainActor in self.waiting.removeValue(forKey: id)?.resume() }
        }
    }
}

#if canImport(SwiftUI)
extension EnvironmentValues {
    /// The window that a view is in.
    @Entry public var seenWindow: SeenWindow = .always
}
#endif
