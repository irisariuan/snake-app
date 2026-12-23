import SnakeGlance
import SwiftUI
import WidgetKit

/// The Mac's widget extension. The views are the iPhone's
/// (ios/WidgetViews); only the way of the buttons differs.
@main
struct SnakeWidgets: WidgetBundle {
    var body: some Widget {
        StateWidget()
        SwitchControl()
        ProfileControl()
    }
}

/// Whether the widgets' buttons reach the app: while it runs.
enum WidgetHost {
    static var folder: URL? {
        GlanceNow.group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
    }

    static func answers() -> Bool { folder.map(WidgetWire.answers(in:)) ?? false }

    static func ask(_ command: WidgetCommand) async throws {
        guard let folder else { throw WidgetActionMissing() }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            // Waits for the app, so not on the shared threads of async code.
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try WidgetWire.send(command, in: folder)
                    done.resume()
                } catch let problem as WidgetProblem {
                    done.resume(throwing: problem)
                } catch {
                    done.resume(throwing: WidgetActionMissing())
                }
            }
        }
    }
}
