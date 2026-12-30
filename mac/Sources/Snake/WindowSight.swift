import AppKit
import SnakeKit
import SwiftUI

/// Whether the person can see Snake's windows: not when they are closed,
/// minimised, hidden or wholly behind others.
@MainActor
enum WindowSight {
    /// Any of the app's windows. The menu bar item's own has no title bar.
    static var any: Bool {
        NSApplication.shared.windows.contains { ($0.styleMask.contains(.titled) || $0.isSheet) && $0.isVisible && isSeen($0) }
    }

    /// A sheet can be larger than its window and hide it.
    static func isSeen(_ window: NSWindow) -> Bool {
        window.occlusionState.contains(.visible) || window.sheets.contains { isSeen($0) }
    }
}

extension View {
    /// Tells the pages in this window whether they can be seen (seenWindow).
    func tellsIfSeen() -> some View { modifier(TellsIfSeen()) }
}

private struct TellsIfSeen: ViewModifier {
    @State private var seen = SeenWindow()

    func body(content: Content) -> some View {
        content
            .background(WindowFinder(seen: seen).frame(width: 0, height: 0).accessibilityHidden(true))
            .environment(\.seenWindow, seen)
    }
}

/// An empty view that knows its window.
private struct WindowFinder: NSViewRepresentable {
    let seen: SeenWindow

    func makeNSView(context: Context) -> Finder { Finder(seen) }
    func updateNSView(_ view: Finder, context: Context) {}

    final class Finder: NSView {
        private let seen: SeenWindow

        init(_ seen: SeenWindow) {
            self.seen = seen
            super.init(frame: .zero)
            // Of every window: a sheet's counts too.
            NotificationCenter.default.addObserver(
                self, selector: #selector(changed), name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        // Only on a change: a window that is just opening is not seen yet,
        // and its page reads at once.
        @objc private func changed() {
            if let window { seen.set(WindowSight.isSeen(window)) }
        }
    }
}
