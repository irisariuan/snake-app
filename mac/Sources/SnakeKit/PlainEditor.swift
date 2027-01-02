#if canImport(SwiftUI)
import SwiftUI

/// A box for text of several lines that is sent as it is typed. TextEditor
/// makes other characters of quotes and dashes, and has no switch for that.
@MainActor struct PlainEditor {
    @Binding var text: String
    /// For VoiceOver.
    let label: String
    /// The number of a line to mark, the first is 1 (nil: none).
    var badLine: Int?
    /// It is code, to be coloured (nil: it is not).
    var code: CodeType?

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    @MainActor final class Coordinator: NSObject {
        var text: Binding<String>
        var sent = SentTexts()
        #if !os(iOS)
        /// Its own, which ends with the box: in the window's list the steps would stay when the
        /// text is gone, and undoing one of them then ends the app.
        let undo = UndoManager()
        #endif
        /// A space is put in here, which is not to be asked about again.
        var putting = false
        /// The line that is marked, and in how long a text.
        private var marked: (line: Int, length: Int)?

        /// The newest question for the colours, and the text and type that
        /// it was about.
        private var asking: Task<Void, Never>?
        private var asked: (text: String, type: String)?

        /// Asks for the colours of a text, a moment after the last key. put
        /// gets them on the main actor and looks whether the text is still there.
        func colour(_ text: String, as code: CodeType?, put: @escaping @MainActor ([RulePart]) -> Void) {
            guard let code else {
                // It is no code any more.
                if asked != nil {
                    asking?.cancel()
                    asked = nil
                    put([])
                }
                return
            }
            guard asked?.text != text || asked?.type != code.type else { return }
            let first = asked == nil
            asked = (text, code.type)
            asking?.cancel()
            asking = Task { [weak self] in
                if !first { try? await Task.sleep(for: .milliseconds(150)) }
                guard !Task.isCancelled else { return }
                // Without an answer the text keeps the colours it has.
                guard let got = try? await code.helper.colours(text, type: code.type), !Task.isCancelled, self != nil else { return }
                put(got.parts)
            }
        }

        /// Colours the letters. The mark of a line is another attribute and stays.
        func paint(_ parts: [RulePart], in storage: NSTextStorage) {
            let length = storage.length
            storage.beginEditing()
            storage.addAttribute(.foregroundColor, value: CodeInk.plain, range: NSRange(location: 0, length: length))
            for p in parts where p.start >= 0 && p.len > 0 && p.start + p.len <= length {
                guard let colour = CodeInk.colours[p.kind] else { continue }
                storage.addAttribute(.foregroundColor, value: colour, range: NSRange(location: p.start, length: p.len))
            }
            storage.endEditing()
        }

        /// Letters that an input method put together are there now: asked again.
        func again() { asked = nil }

        /// Marks a line, and no other. `composing`: letters are being put
        /// together (an input method), which a change here would break off.
        func mark(_ line: Int?, in storage: NSTextStorage, composing: Bool) {
            let now = line.map { ($0, storage.length) }
            guard !composing, marked?.line != now?.0 || marked?.length != now?.1 else { return }
            marked = now
            storage.beginEditing()
            storage.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: storage.length))
            if let line, let range = lineRange(line, of: storage.string as NSString) {
                #if os(iOS)
                storage.addAttribute(.backgroundColor, value: UIColor.systemRed.withAlphaComponent(0.22), range: range)
                #else
                storage.addAttribute(.backgroundColor, value: NSColor.systemRed.withAlphaComponent(0.22), range: range)
                #endif
            }
            storage.endEditing()
        }

        /// The text was put in anew, without a mark and colours.
        func unmarked() {
            marked = nil
            asked = nil
        }

        init(_ text: Binding<String>) { self.text = text }
    }
}

/// The colours of code, which follow the light or dark look by themselves.
enum CodeInk {
    #if os(iOS)
    typealias Ink = UIColor
    static let plain = UIColor.label
    #else
    typealias Ink = NSColor
    static let plain = NSColor.labelColor
    #endif

    static let colours: [String: Ink] = {
        var out: [String: Ink] = [:]
        for kind in ["key", "string", "number", "word", "comment", "tag", "call"] {
            guard let light = CodeColours.rgb(kind, dark: false).map(ink), let dark = CodeColours.rgb(kind, dark: true).map(ink) else { continue }
            #if os(iOS)
            out[kind] = UIColor { $0.userInterfaceStyle == .dark ? dark : light }
            #else
            out[kind] = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
            #endif
        }
        return out
    }()

    private static func ink(_ rgb: UInt32) -> Ink {
        Ink(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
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
        if tv.isEditable != context.environment.isEnabled { tv.isEditable = context.environment.isEnabled }
        if context.coordinator.sent.isNew(text, shown: tv.text) {
            tv.text = text
            context.coordinator.unmarked()
        }
        context.coordinator.mark(badLine, in: tv.textStorage, composing: tv.markedTextRange != nil)
        let coordinator = context.coordinator
        let asked = text // the binding has the newest one later
        coordinator.colour(asked, as: code) { [weak tv, weak coordinator] parts in
            guard let tv, let coordinator, tv.text == asked else { return }
            // Colours would end what an input method is composing.
            guard tv.markedTextRange == nil else { return coordinator.again() }
            let selected = tv.selectedRange
            coordinator.paint(parts, in: tv.textStorage)
            tv.selectedRange = selected
            tv.typingAttributes[.foregroundColor] = CodeInk.plain
        }
    }
}

extension PlainEditor.Coordinator: UITextViewDelegate {
    func textViewDidChange(_ tv: UITextView) {
        sent.send(tv.text)
        text.wrappedValue = tv.text
    }

    func textView(_ tv: UITextView, shouldChangeTextIn range: NSRange, replacementText new: String) -> Bool {
        guard !putting, tv.markedTextRange == nil, tv.undoManager?.isUndoing != true, tv.undoManager?.isRedoing != true,
              TwoSpaces.isSecond(new, in: range, of: tv.text),
              let at = tv.position(from: tv.beginningOfDocument, offset: range.location), let there = tv.textRange(from: at, to: at) else { return true }
        putting = true
        tv.replace(there, withText: new)
        putting = false
        // Apple documents textViewDidChange for the user's changes only.
        if text.wrappedValue != tv.text { textViewDidChange(tv) }
        return false
    }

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
        guard let tv = scroll.documentView as? NSTextView else { return }
        if tv.isEditable != context.environment.isEnabled { tv.isEditable = context.environment.isEnabled }
        if context.coordinator.sent.isNew(text, shown: tv.string) {
            tv.string = text
            // The steps were about places in the text before.
            context.coordinator.undo.removeAllActions()
            context.coordinator.unmarked()
        }
        if let storage = tv.textStorage { context.coordinator.mark(badLine, in: storage, composing: tv.hasMarkedText()) }
        let coordinator = context.coordinator
        let asked = text // the binding has the newest one later
        coordinator.colour(asked, as: code) { [weak tv, weak coordinator] parts in
            guard let tv, let coordinator, tv.string == asked, let storage = tv.textStorage else { return }
            // Colours would end what an input method is composing.
            guard !tv.hasMarkedText() else { return coordinator.again() }
            coordinator.paint(parts, in: storage)
            tv.typingAttributes[.foregroundColor] = CodeInk.plain
        }
    }
}

extension PlainEditor.Coordinator: NSTextViewDelegate {
    func undoManager(for view: NSTextView) -> UndoManager? { undo }

    func textDidChange(_ note: Notification) {
        guard let tv = note.object as? NSTextView else { return }
        sent.send(tv.string)
        text.wrappedValue = tv.string
    }
}
#endif
#endif
