/// The texts that a box of AppKit or UIKit sent to SwiftUI, which shows them a moment
/// later. When keys come faster than that, one of them comes back while the box has a newer
/// text already: put into the box, it would take letters away again.
public struct SentTexts {
    private var sent: [String] = []

    public init() {}

    /// The box sends this text.
    public mutating func send(_ text: String) {
        sent.append(text)
        if sent.count > 100 { sent.removeFirst(50) }
    }

    /// SwiftUI has `text` now. True: it is a new one from elsewhere, to be put into the box,
    /// which has `shown`.
    public mutating func isNew(_ text: String, shown: String) -> Bool {
        if text == shown {
            // It can be given once more after the next key.
            sent = [text]
            return false
        }
        // The newest that is the same: what was sent before it does not come any more.
        if let at = sent.lastIndex(of: text) {
            sent.removeFirst(at)
            return false
        }
        sent = [text]
        return true
    }
}
