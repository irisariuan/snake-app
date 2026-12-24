#if canImport(SwiftUI)
import SwiftUI

/// A box for text of several lines that is sent as it is typed. TextEditor
/// makes other characters of quotes and dashes, and has no switch for that.
@MainActor struct PlainEditor {
    @Binding var text: String
    /// For VoiceOver.
    let label: String

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    @MainActor final class Coordinator: NSObject {
        var text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
    }
}

#if os(iOS)
extension PlainEditor: UIViewRepresentable {
    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.font = UIFontMetrics(forTextStyle: .callout).scaledFont(for: .monospacedSystemFont(ofSize: 15, weight: .regular))
        tv.adjustsFontForContentSizeCategory = true
        tv.backgroundColor = .clear
        tv.autocapitalizationType = .none
        tv.autocorrectionType = .no
        tv.spellCheckingType = .no
        tv.smartQuotesType = .no
        tv.smartDashesType = .no
        tv.smartInsertDeleteType = .no
        tv.inlinePredictionType = .no
        tv.textColor = .label
        tv.accessibilityLabel = label
        tv.delegate = context.coordinator
        tv.text = text
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        context.coordinator.text = $text
        if tv.text != text { tv.text = text }
    }
}

extension PlainEditor.Coordinator: UITextViewDelegate {
    func textViewDidChange(_ tv: UITextView) { text.wrappedValue = tv.text }

    /// The form does not move a box of UIKit out from under the keyboard.
    func textViewDidBeginEditing(_ tv: UITextView) {
        Task { [weak tv] in
            try? await Task.sleep(for: .milliseconds(400)) // the keyboard slides in
            guard let tv, tv.isFirstResponder else { return }
            var up = tv.superview
            while let v = up, !(v is UIScrollView) { up = v.superview }
            guard let form = up as? UIScrollView else { return }
            form.scrollRectToVisible(tv.convert(tv.bounds, to: form).insetBy(dx: 0, dy: -12), animated: true)
        }
    }
}
#else
extension PlainEditor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let tv = scroll.documentView as? NSTextView else { return scroll }
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.isAutomaticTextCompletionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        tv.textColor = .labelColor
        tv.drawsBackground = false
        tv.setAccessibilityLabel(label)
        tv.delegate = context.coordinator
        tv.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let tv = scroll.documentView as? NSTextView, tv.string != text else { return }
        tv.string = text
    }
}

extension PlainEditor.Coordinator: NSTextViewDelegate {
    func textDidChange(_ note: Notification) {
        if let tv = note.object as? NSTextView { text.wrappedValue = tv.string }
    }
}
#endif
#endif
