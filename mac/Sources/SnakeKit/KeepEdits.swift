import SwiftUI

/// An editor that would lose changes when it closes asks first.
public struct AsksToDiscard: ViewModifier {
    /// Something was changed and not saved.
    let changed: Bool
    @Binding var asking: Bool
    let discard: () -> Void

    public func body(content: Content) -> some View {
        content
            // The iPhone's pull down: it stays open while there is something to lose.
            .interactiveDismissDisabled(changed)
            .confirmationDialog("Discard the changes?", isPresented: $asking, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive, action: discard)
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("What you changed here is not saved yet.")
            }
            // Esc in the rule editor closes the same way.
            .environment(\.closeEditor) { if changed { asking = true } else { discard() } }
    }
}

extension View {
    /// `discard` closes the editor. Its own button calls `closeEditor` of
    /// this modifier's rule: ask when `changed`, else close.
    public func asksToDiscard(_ changed: Bool, asking: Binding<Bool>, discard: @escaping () -> Void) -> some View {
        modifier(AsksToDiscard(changed: changed, asking: asking, discard: discard))
    }
}

extension EnvironmentValues {
    /// Closes the editor that a view is in, after a question when that
    /// loses changes. nil: the view's own `dismiss` does.
    @Entry public var closeEditor: (() -> Void)?
}

/// The first line of a rule editor's text that the helper would refuse,
/// kept by the page around it: its tab may be another one when it saves.
public struct WrongRule: Equatable, Sendable {
    private let text: String
    private let line: Int
    private let problem: String

    /// - Parameter text: the text that was checked.
    public init?(_ check: RuleCheck, in text: String) {
        guard let l = check.lines.first(where: { $0.error != nil }) else { return nil }
        (self.text, line, problem) = (text, l.line, l.error ?? "")
    }

    /// What to say about `now`; nil when it is another text than the one checked.
    public func complaint(about now: String) -> String? {
        now == text ? tr("Line \(line): \(said(problem))") : nil
    }
}
