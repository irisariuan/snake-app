import Foundation

/// How the save a quit or restart waits for ended.
public enum QuitSave: Equatable, Sendable {
    /// Saved, or nothing to save (or no helper to save to).
    case done
    /// The helper's reason for refusing the change.
    case refused(String)
    /// No answer within five seconds: the helper may still take it.
    case unanswered
    /// Refusals of other saves, in the app's words: alerts the window
    /// still had to show, and sheets' saves refused while the app was
    /// closing. The window that would show them is about to close.
    case told(String)

    /// Said when the helper did not answer and other refusals are told.
    public static let mayStillSave = tr("The helper did not answer within five seconds. It may still save your last change.")

    /// Two saves of one quit, told in one alert.
    public func and(_ other: QuitSave) -> QuitSave {
        switch (self, other) {
        case (.done, _): return other
        case (_, .done): return self
        case (_, .refused(let why)), (_, .told(let why)): return adding(why)
        case (.refused(let why), .unanswered), (.told(let why), .unanswered): return QuitSave.unanswered.adding(why)
        case (.unanswered, .unanswered): return .unanswered
        }
    }

    /// This end with other refusals (`told`, nil for none) said too, so
    /// one alert tells everything that was not saved.
    public func adding(_ told: String?) -> QuitSave {
        guard let told, !told.isEmpty else { return self }
        switch self {
        case .done:
            return .told(told)
        case .told(let words):
            return .told(words + "\n\n" + told)
        case .refused(let why):
            // The change's own reason goes first.
            return .refused(why + "\n\n" + told)
        case .unanswered:
            return .told(told + "\n\n" + Self.mayStillSave)
        }
    }
}
