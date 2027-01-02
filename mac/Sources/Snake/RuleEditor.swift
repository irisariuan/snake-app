import AppKit
import SnakeKit
import SwiftUI

/// The editor for a policy's rules: an AppKit text view, because
/// SwiftUI's TextEditor cannot colour parts of its text or offer
/// completions.
///
/// - Colours: the helper splits every line into parts (POST
///   /v1/rules/check), shown in system colours that follow light and
///   dark mode.
/// - Checking: a line the helper would refuse on save gets a red dotted
///   underline, one that likely does not do what was meant an orange one;
///   the reason shows as a tooltip and in the list below the editor.
/// - Completion: typing a rule word, a path or a name offers how to go
///   on, in a list on Liquid Glass under the word, like Xcode's code
///   completion (RuleSuggestions.swift; arrows, Return or Tab, Esc; Esc
///   or F5 also asks for it). Paths are
///   completed from this Mac's files, names and sites also from what the
///   Mac saw lately.
struct RuleEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.closeEditor) private var closeEditor
    @Binding var text: String
    let mode: RuleCheck.Mode
    /// The Apps box's text, for the Sites box: its lines use the tags.
    var apps: String?
    let label: String
    let placeholder: String
    /// Only to look at. Not .disabled(true) around it: SwiftUI then sends
    /// the wheel and the clicks past the text view, so a long list of
    /// rules could not be scrolled or copied from.
    var locked = false
    /// The first line the helper would refuse, for the page around it.
    var wrong: Binding<WrongRule?>?
    @State private var check = RuleCheck()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let opens = check.opens(text) { Text(verbatim: opens).font(.caption).foregroundStyle(.secondary) }
            RuleTextViewRepresentable(text: $text, check: $check, wrong: wrong, mode: mode, apps: apps, label: label, placeholder: placeholder, locked: locked,
                                      helper: model.helper, filesHere: model.computer == nil, leave: { if let closeEditor { closeEditor() } else { dismiss() } })
                .frame(minHeight: height)
            RuleProblems(check: check)
        }
    }

    /// Room for the lines there are, up to 24: a longer text scrolls.
    private var height: CGFloat {
        var lines = 1
        for c in text.utf8 where c == 0x0A {
            lines += 1
            if lines == 24 { break }
        }
        let font = RuleTextView.font
        return max(140, CGFloat(lines) * (font.ascender - font.descender + font.leading).rounded(.up) + 16)
    }
}

/// The problems of the checked text, one row per line.
struct RuleProblems: View {
    let check: RuleCheck

    var body: some View {
        let bad = check.lines.filter { $0.problem != nil }
        if !bad.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(bad.prefix(12), id: \.line) { l in
                    Label {
                        Text(verbatim: tr("Line \(l.line): \(said(l.problem ?? ""))"))
                    } icon: {
                        Image(systemName: l.error != nil ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(l.error != nil ? .red : .orange)
                    }
                    .font(.caption)
                }
                if bad.count > 12 {
                    Text(verbatim: tr("\(bad.count - 12) more"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .textSelection(.enabled)
            .accessibilityElement(children: .combine)
        }
    }
}

/// Colours for the parts of a line, in both versions of the rules, which the helper names.
enum RuleColors {
    static func color(_ kind: String) -> NSColor {
        switch kind {
        case "comment": return .secondaryLabelColor
        case "keyword", "trigger", "action": return .systemPurple
        case "negate", "mistake": return .systemRed
        case "operator", "wildcard": return .systemOrange
        case "regex": return .systemTeal
        case "number", "text", "escape": return .systemBlue
        case "path", "argument": return .systemBrown
        case "name", "fact", "function", "type", "variable": return .systemIndigo
        default: return .labelColor
        }
    }
}

struct RuleTextViewRepresentable: NSViewRepresentable {
    @Binding var text: String
    @Binding var check: RuleCheck
    let wrong: Binding<WrongRule?>?
    let mode: RuleCheck.Mode
    let apps: String?
    let label: String
    let placeholder: String
    let locked: Bool
    let helper: any HelperAPI
    /// The rules are for this Mac, so its files are offered.
    let filesHere: Bool
    /// Closes the sheet.
    let leave: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        // A TextKit 2 text view in a scroll view, wrapping lines to the
        // width (NSTextView init(usingTextLayoutManager:)).
        let tv = RuleTextView(usingTextLayoutManager: true)
        tv.autoresizingMask = [.width]
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView()
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = tv
        tv.isEditable = !locked
        tv.isSelectable = true
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.usesFindBar = true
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
        tv.font = RuleTextView.font
        tv.typingAttributes = [.font: RuleTextView.font, .foregroundColor: NSColor.labelColor]
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 2, height: 6)
        tv.placeholder = placeholder
        tv.setAccessibilityLabel(label)
        tv.delegate = context.coordinator
        tv.string = text
        context.coordinator.view = tv
        tv.ask = { [weak tv, coordinator = context.coordinator] in
            guard let tv else { return }
            coordinator.recheck(cursor: tv.selectedRange().location, asked: true)
        }
        tv.leave = { [weak coordinator = context.coordinator] in coordinator?.parent.leave() }
        context.coordinator.recheck(cursor: nil)
        // SNAKE_TEST_COMPLETE=1: types the start of an app rule into the
        // Apps editor and asks for suggestions, for a picture. Other text
        // is typed into the Sites editor.
        if let typed = ProcessInfo.processInfo.environment["SNAKE_TEST_COMPLETE"], mode == (typed == "1" ? .apps : .sites) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak tv, weak scroll] in
                guard let tv else { return }
                // The form is longer than the window: bring the editor into view,
                // with room for the Dock, which covers the end of a tall sheet.
                if let scroll { scroll.scrollToVisible(scroll.bounds.insetBy(dx: 0, dy: -80)) }
                tv.window?.makeFirstResponder(tv)
                let end = (tv.string as NSString).length
                tv.setSelectedRange(NSRange(location: end, length: 0))
                tv.insertText("\n" + (typed == "1" ? "app:na" : typed), replacementRange: NSRange(location: end, length: 0))
                context.coordinator.recheck(cursor: (tv.string as NSString).length)
            }
        }
        // SNAKE_TEST_TYPE=1: empties the Sites editor (placeholder shown),
        // then types a rule into it, for a picture that the placeholder
        // went away.
        if mode == .sites, ProcessInfo.processInfo.environment["SNAKE_TEST_TYPE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak tv] in
                guard let tv else { return }
                tv.window?.makeFirstResponder(tv)
                tv.insertText("", replacementRange: NSRange(location: 0, length: (tv.string as NSString).length))
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak tv] in
                    tv?.insertText("example.com", replacementRange: NSRange(location: 0, length: 0))
                }
            }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let tagsMayDiffer = context.coordinator.parent.apps != apps
        context.coordinator.parent = self
        guard let tv = context.coordinator.view else { return }
        if tv.isEditable == locked {
            tv.isEditable = !locked
            tv.isSelectable = true
            if locked { tv.suggestions.hide() }
        }
        if context.coordinator.sent.isNew(text, shown: tv.string) {
            // Changed from outside (Add App…, the children toggle).
            context.coordinator.replace(with: text, in: tv)
            context.coordinator.recheck(cursor: nil)
        } else if tagsMayDiffer {
            context.coordinator.recheck(cursor: nil)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RuleTextViewRepresentable
        weak var view: RuleTextView?
        private var task: Task<Void, Never>?
        /// The user typed a character that can start or go on with a word
        /// (not a deletion, a paste or a completion being inserted).
        private var typed = false
        /// `parent.text` has this change already.
        private var replacing = false
        var sent = SentTexts()

        init(_ parent: RuleTextViewRepresentable) { self.parent = parent }

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            let s = replacementString ?? "", undo = textView.undoManager
            // Rules that say their place in a line go in as a block.
            if parent.mode == .sites, !replacing, undo?.isUndoing != true, undo?.isRedoing != true, let block = Hiss.pasted(s, into: textView.string, at: range) {
                textView.insertText(block, replacementRange: range)
                return false
            }
            typed = s.count == 1 && !(view?.inserting ?? false)
                && s.unicodeScalars.allSatisfy { !CharacterSet.whitespacesAndNewlines.contains($0) }
            return true
        }

        /// The text comes from outside. The form of rules in version 2 (Format) can
        /// be undone.
        func replace(with text: String, in tv: RuleTextView) {
            let all = NSRange(location: 0, length: (tv.string as NSString).length)
            let old = tv.selectedRange().location, at = Hiss.place(old, in: tv.string, after: text)
            replacing = true
            defer { replacing = false }
            guard tv.isEditable, Hiss.isHiss(text: tv.string), !Hiss.differ(tv.string, text) else {
                // What could be undone was typed in the other version.
                if Hiss.differ(tv.string, text) { tv.undoManager?.removeAllActions() }
                tv.string = text
                return
            }
            tv.breakUndoCoalescing()
            // A group of its own: SwiftUI calls this after the click's event, so the group that
            // the undo manager opens by itself would take in the next key too.
            let byEvent = tv.undoManager?.groupsByEvent ?? true
            tv.undoManager?.groupsByEvent = false
            tv.undoManager?.beginUndoGrouping()
            defer {
                tv.undoManager?.endUndoGrouping()
                tv.undoManager?.groupsByEvent = byEvent
            }
            tv.step(CursorStep(at: old, undoing: true))
            guard tv.shouldChangeText(in: all, replacementString: text) else { return tv.string = text }
            tv.textStorage?.replaceCharacters(in: all, with: NSAttributedString(string: text, attributes: tv.typingAttributes))
            tv.didChangeText()
            tv.step(CursorStep(at: at, undoing: false))
            tv.setSelectedRange(NSRange(location: min(at, (text as NSString).length), length: 0))
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = view, !replacing else { return }
            sent.send(tv.string)
            parent.text = tv.string
            narrow(tv)
            recheck(cursor: typed ? tv.selectedRange().location : nil)
            typed = false
        }

        /// Asks the helper again, a moment after the last key.
        /// asked: the user asked for the suggestions (Esc), so one is selected.
        func recheck(cursor: Int?, asked: Bool = false) {
            task?.cancel()
            if cursor == nil { view?.suggestions.hide() }
            let text = view?.string ?? parent.text
            let mode = parent.mode
            let apps = parent.apps
            let helper = parent.helper
            task = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(cursor == nil ? 250 : 120))
                guard !Task.isCancelled else { return }
                guard let result = try? await helper.checkRules(text, mode: mode, apps: apps, cursor: cursor) else { return }
                guard !Task.isCancelled, let self, let tv = self.view, tv.string == text else { return }
                // Colours would end what an input method is composing; its
                // end is a change of the text, checked again.
                guard !tv.hasMarkedText() else { return }
                self.apply(result, to: tv)
                if let cursor, tv.isEditable, tv.selectedRange() == NSRange(location: cursor, length: 0) {
                    self.offer(result.completion, in: tv, cursor: cursor, asked: asked)
                } else {
                    tv.suggestions.hide()
                }
            }
        }

        private func apply(_ result: RuleCheck, to tv: RuleTextView) {
            parent.check = result
            // Here, not when `check` changes: two texts can have the same one.
            let refused = WrongRule(result, in: tv.string)
            if let wrong = parent.wrong, wrong.wrappedValue != refused { wrong.wrappedValue = refused }
            guard let storage = tv.textStorage else { return }
            let ns = tv.string as NSString
            var starts: [Int] = []
            // Line starts in UTF-16 units, split on "\n" only, as the core
            // does (a Swift Character holds "\r\n" as one, so split the
            // UTF-16 units, not the Characters).
            starts.append(0)
            for (i, u) in tv.string.utf16.enumerated() where u == 0x0A {
                starts.append(i + 1)
            }
            let all = NSRange(location: 0, length: ns.length)
            storage.beginEditing()
            storage.setAttributes([.font: RuleTextView.font, .foregroundColor: NSColor.labelColor], range: all)
            for l in result.lines where l.line - 1 < starts.count {
                let base = starts[l.line - 1]
                for p in l.parts {
                    let r = NSRange(location: base + p.start, length: p.len)
                    guard NSMaxRange(r) <= ns.length else { continue }
                    storage.addAttribute(.foregroundColor, value: RuleColors.color(p.kind), range: r)
                    if p.kind == "action" { storage.addAttribute(.font, value: RuleTextView.bold, range: r) }
                }
                if let mark = l.mark, let problem = l.problem {
                    let r = NSRange(location: base + mark.start, length: max(mark.len, 1))
                    guard NSMaxRange(r) <= ns.length else { continue }
                    storage.addAttributes([
                        .underlineStyle: NSUnderlineStyle.thick.rawValue | NSUnderlineStyle.patternDot.rawValue,
                        .underlineColor: l.error != nil ? NSColor.systemRed : NSColor.systemOrange,
                        .toolTip: said(problem),
                    ], range: r)
                }
            }
            storage.endEditing()
        }

        /// Shows the suggestions through the text system's completion list.
        private func offer(_ c: RuleCompletion?, in tv: RuleTextView, cursor: Int, asked: Bool) {
            guard var c else { tv.suggestions.hide(); return }
            let ns = tv.string as NSString
            guard c.start >= 0, c.start <= cursor, cursor <= ns.length else { return }
            let typed = ns.substring(with: NSRange(location: c.start, length: cursor - c.start))
            // Paths: this Mac's files (the helper runs as root and does
            // not list folders for the app).
            if parent.filesHere, typed.hasPrefix("/") || typed.hasPrefix("~/") {
                c.items = RuleFiles.complete(typed) + c.items
            }
            let range = NSRange(location: c.start, length: cursor - c.start)
            guard !c.items.isEmpty, let window = tv.window else { tv.suggestions.hide(); return }
            tv.pending = range
            tv.suggestions.choose = { [weak self, weak tv] item in
                guard let self, let tv else { return }
                self.pick(item, in: tv)
            }
            let word = tv.firstRect(forCharacterRange: NSRange(location: c.start, length: 0), actualRange: nil)
            // A site that only contains what is typed is not selected: Return
            // after a finished example.com must not make it www.example.com.
            let fits = typed.isEmpty ? !RuleCompletion.newLineFits(tv.string, at: cursor)
                : !RuleCompletion.goingOn(Array(c.items.prefix(1)), from: typed).isEmpty
            tv.suggestions.show(c.items, under: word, in: window, pick: asked || fits)
        }

        /// While the helper is asked again, the open list keeps only what
        /// goes on from the word as it is now: Return must not pick a
        /// suggestion made for an older text.
        private func narrow(_ tv: RuleTextView) {
            guard tv.suggestions.isShown, !tv.inserting, let range = tv.pending, let window = tv.window else { return }
            let at = tv.selectedRange()
            guard at.length == 0, at.location >= range.location else { tv.suggestions.hide(); return }
            let now = NSRange(location: range.location, length: at.location - range.location)
            let word = (tv.string as NSString).substring(with: now)
            tv.pending = now
            let rect = tv.firstRect(forCharacterRange: NSRange(location: now.location, length: 0), actualRange: nil)
            tv.suggestions.show(RuleCompletion.goingOn(tv.suggestions.items, from: word), under: rect, in: window, pick: !word.isEmpty)
        }

        /// Puts a suggestion in place of the word typed so far. After a
        /// keyword ("app:"), an option's value or a folder ("/Applications/") the next
        /// suggestions follow at once, as in Xcode.
        func pick(_ item: RuleItem, in tv: RuleTextView) {
            guard let range = tv.pending else { return }
            // Not up to the cursor, which may have moved on since (narrow
            // keeps the range at the word while it is typed).
            let end = NSMaxRange(range)
            guard end <= (tv.string as NSString).length else { return }
            tv.suggestions.hide()
            tv.pending = nil
            tv.inserting = true
            tv.insertText(item.text, replacementRange: NSRange(location: range.location, length: end - range.location))
            tv.inserting = false
            if item.kind == "value" || [":", "/", "=", "(", "[", ";"].contains(where: { item.text.hasSuffix($0) }) {
                recheck(cursor: tv.selectedRange().location)
            }
        }

        /// Moving the cursor out of the word closes the list.
        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = view, tv.suggestions.isShown, let range = tv.pending else { return }
            let at = tv.selectedRange()
            if at.length > 0 || at.location < range.location || at.location > (tv.string as NSString).length {
                tv.suggestions.hide()
            }
        }
    }
}

/// The text view: completions come from the last check.
final class RuleTextView: NSTextView {
    static let font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

    static let bold = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .bold)

    /// The word the suggestions replace, from the last check.
    var pending: NSRange?
    /// A suggestion is being put in the text (not typing).
    var inserting = false
    /// The suggestion list (Liquid Glass, RuleSuggestions.swift).
    let suggestions = RuleSuggestions()
    /// Asks for suggestions at the cursor (Esc, or Edit > Complete).
    var ask: (() -> Void)?
    /// Closes the sheet: Esc in rules that are only to look at.
    var leave: (() -> Void)?

    /// Registers the step for the next undo, or the next redo.
    func step(_ step: CursorStep) { undoManager?.registerUndo(withTarget: self, selector: #selector(take(_:)), object: step) }

    @objc private func take(_ step: CursorStep) {
        if step.counts(undoing: undoManager?.isUndoing == true) {
            setSelectedRange(NSRange(location: min(step.at, (string as NSString).length), length: 0))
            scrollRangeToVisible(selectedRange())
        }
        self.step(step)
    }

    override func complete(_ sender: Any?) {
        guard isEditable else { return }
        if suggestions.isShown { suggestions.hide() } else { ask?() }
    }

    /// The cursor is at the end of the word that the suggestions replace.
    private var atWord: Bool {
        pending.map { selectedRange() == NSRange(location: NSMaxRange($0), length: 0) } ?? false
    }

    /// While the list is open, the arrows, Return and Tab work in it and
    /// Esc closes it, as in Xcode.
    override func doCommand(by selector: Selector) {
        if !isEditable, selector == #selector(cancelOperation(_:)) {
            leave?()
            return
        }
        if suggestions.isShown {
            switch selector {
            case #selector(moveUp(_:)): suggestions.move(-1); return
            case #selector(moveDown(_:)): suggestions.move(1); return
            case #selector(insertNewline(_:)) where suggestions.selected != nil && atWord,
                 #selector(insertTab(_:)) where atWord:
                if let item = suggestions.selected ?? suggestions.items.first { suggestions.choose?(item) }
                return
            case #selector(cancelOperation(_:)): suggestions.hide(); return
            case #selector(insertNewline(_:)), #selector(insertTab(_:)): suggestions.hide()
            default: break
            }
        }
        // Rules in version 2 have more than one line, set in by two spaces.
        if isEditable, selector == #selector(insertNewline(_:)) || selector == #selector(insertTab(_:)), Hiss.isHiss(text: string) {
            insertText(selector == #selector(insertTab(_:)) ? "  " : "\n" + Hiss.indent(of: string, at: selectedRange().location), replacementRange: selectedRange())
            return
        }
        super.doCommand(by: selector)
    }

    override func resignFirstResponder() -> Bool {
        suggestions.hide()
        return super.resignFirstResponder()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            suggestions.hide()
            // The window's undo manager stays, and does not keep this view alive.
            undoManager?.removeAllActions(withTarget: self)
            // What was typed is registered for the text, not for the view.
            if let textStorage { undoManager?.removeAllActions(withTarget: textStorage) }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    /// The placeholder is a label on top of the text view, hidden while
    /// there is text. (Drawing it in draw(_:) left it on screen after
    /// typing: with TextKit 2 the text is drawn in layers of its own, so
    /// typing does not redraw the view's own drawing.)
    private lazy var hint: PlaceholderLabel = {
        let l = PlaceholderLabel(labelWithString: "")
        l.font = Self.font
        l.textColor = .placeholderTextColor
        l.lineBreakMode = .byTruncatingTail
        addSubview(l)
        return l
    }()

    var placeholder = "" {
        didSet {
            hint.stringValue = placeholder
            updatePlaceholder()
        }
    }

    override var string: String {
        didSet { updatePlaceholder() }
    }

    override func didChangeText() {
        super.didChangeText()
        updatePlaceholder()
    }

    override func layout() {
        super.layout()
        updatePlaceholder()
    }

    private func updatePlaceholder() {
        hint.isHidden = placeholder.isEmpty || !string.isEmpty
        guard !hint.isHidden else { return }
        // Where the first character goes (the view is flipped). A label
        // keeps 2 points on each side, taken off here to line them up.
        let x = textContainerInset.width + (textContainer?.lineFragmentPadding ?? 5) - 2
        hint.sizeToFit()
        hint.frame = NSRect(x: x, y: textContainerInset.height,
                            width: max(0, min(hint.frame.width, bounds.width - x)), height: hint.frame.height)
    }
}

/// A label that clicks go through, to the text view under it.
final class PlaceholderLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// File and folder names for completing a path.
enum RuleFiles {
    static func complete(_ typed: String) -> [RuleItem] {
        let expanded = (typed as NSString).expandingTildeInPath
        let isDirTyped = typed.hasSuffix("/")
        let folder = isDirTyped ? expanded : (expanded as NSString).deletingLastPathComponent
        let start = isDirTyped ? "" : (expanded as NSString).lastPathComponent.lowercased()
        let shownFolder = isDirTyped ? typed : String(typed.dropLast((typed as NSString).lastPathComponent.count))
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return [] }
        return names
            .filter { !$0.hasPrefix(".") && (start.isEmpty || $0.lowercased().hasPrefix(start)) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .prefix(40)
            .map { name in
                var dir: ObjCBool = false
                FileManager.default.fileExists(atPath: (folder as NSString).appendingPathComponent(name), isDirectory: &dir)
                let isBundle = name.hasSuffix(".app")
                return RuleItem(text: shownFolder + name + (dir.boolValue && !isBundle ? "/" : ""), kind: "path")
            }
    }
}
