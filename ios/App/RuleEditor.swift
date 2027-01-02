import SnakeKit
import SnakeMobile
import SwiftUI
import UIKit

/// The editor for a policy's rules: a UIKit text view, because SwiftUI's
/// TextEditor cannot underline a stretch of plain text or put words above
/// the keyboard.
///
/// - Colours: the core splits every line into parts (POST
///   /v1/rules/check), shown in system colours that follow light and
///   dark mode.
/// - Checking: a line the core would refuse on save gets a red dotted
///   underline, one that likely does not do what was meant an orange
///   one; the reasons are listed under the editor.
/// - Unsupported: a line that does nothing on an iPhone (PhoneRules) is
///   struck through and explained there too. It stays in the policy for
///   the computers that share it.
/// - Suggestions: what can go at the cursor shows in a bar above the
///   keyboard (UIResponder.inputAccessoryView, the documented place for
///   custom controls on the system keyboard; iOS has no completion list
///   for apps to fill). Tapping one puts it in.
struct RuleEditor: View {
    @Environment(AppModel.self) private var model
    @Binding var text: String
    let mode: RuleCheck.Mode
    /// Another box of the same policy: a rule here can use the tags in it.
    var others = ""
    let label: String
    let placeholder: String
    /// The first line the helper would refuse, for the page around it.
    var wrong: Binding<WrongRule?>?
    @State private var check = RuleCheck()

    var body: some View {
        if let opens = check.opens(text) { Text(verbatim: opens).font(.caption).foregroundStyle(.secondary) }
        RuleTextViewRepresentable(text: $text, check: $check, wrong: wrong, mode: mode, others: others, label: label, placeholder: placeholder,
                                  matchesApps: model.computer != nil || mode == .intercept, helper: model.helper)
            .frame(minHeight: 140)
        RuleProblems(check: check, text: text, matchesApps: model.computer != nil || mode == .intercept)
    }
}

/// The problems of the checked text, one row per line.
struct RuleProblems: View {
    let check: RuleCheck
    let text: String
    /// The rules are for a computer, which tells which app a connection is of.
    let matchesApps: Bool

    var body: some View {
        if !matchesApps { unsupported }
        let rows = problems
        ForEach(rows.prefix(12), id: \.line) { p in
            Label {
                Text(verbatim: tr("Line \(p.line): \(said(p.text).sentence)"))
            } icon: {
                Image(systemName: p.error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(p.error ? .red : .orange)
            }
            .font(.caption)
        }
        if rows.count > 12 {
            Text(verbatim: tr("\(rows.count - 12) more"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// The lines this device does not support, a row for each reason.
    @ViewBuilder private var unsupported: some View {
        let phone = PhoneRules(text)
        if !phone.limiting.isEmpty {
            row(tr("\(PhoneRules.name(phone.limiting)): this policy is only for apps, so nothing in it works on this \(deviceName), its sites included. Sites meant for this \(deviceName) too go in a policy without app: lines."))
        }
        ForEach(phone.groups, id: \.why) { g in
            if g.why != .app || g.lines != phone.limiting {
                row(tr("\(PhoneRules.name(g.lines)): not supported on this \(deviceName). \(Self.reason(g.why))"))
            }
        }
    }

    private func row(_ words: String) -> some View {
        Label {
            Text(verbatim: words)
        } icon: {
            Image(systemName: "nosign").foregroundStyle(.secondary)
        }
        .font(.caption)
    }

    private static func reason(_ why: PhoneRules.Why) -> String {
        switch why {
        case .app: tr("iOS does not tell Snake which app a connection is from.")
        case .leftOut: tr("iOS does not tell Snake which app a connection is from, so the app is not left out here.")
        case .appSite: tr("iOS does not tell Snake which app a connection is from, so a site for one app only is never matched.")
        }
    }

    private struct Problem { var line: Int; var text: String; var error: Bool }

    private var problems: [Problem] {
        var out: [Problem] = []
        for l in check.lines {
            if let p = l.problem {
                out.append(Problem(line: l.line, text: p, error: l.error != nil))
            }
        }
        return out
    }
}

/// Colours for the parts of a line, in both versions of the rules, which the core names.
enum RuleColors {
    static func color(_ kind: String) -> UIColor {
        switch kind {
        case "comment": return .secondaryLabel
        case "keyword", "trigger", "action": return .systemPurple
        case "negate", "mistake": return .systemRed
        case "operator", "wildcard": return .systemOrange
        case "regex": return .systemTeal
        case "number", "text", "escape": return .systemBlue
        case "path", "argument": return .systemBrown
        case "name", "fact", "function", "type", "variable": return .systemIndigo
        default: return .label
        }
    }
}

struct RuleTextViewRepresentable: UIViewRepresentable {
    @Binding var text: String
    @Binding var check: RuleCheck
    let wrong: Binding<WrongRule?>?
    let mode: RuleCheck.Mode
    let others: String
    let label: String
    let placeholder: String
    /// The rules are for a computer, which tells which app a connection is of.
    let matchesApps: Bool
    let helper: any HelperAPI

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> RuleTextView {
        // The designated initializer: init(usingTextLayoutManager:) is a
        // convenience (factory) initializer, and on a subclass it left
        // this class's own properties unset (crash seen in CI).
        let tv = RuleTextView(frame: .zero, textContainer: nil)
        tv.isScrollEnabled = false
        tv.backgroundColor = .clear
        tv.font = RuleTextView.font
        tv.adjustsFontForContentSizeCategory = true
        tv.textContainerInset = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        tv.textContainer.lineFragmentPadding = 0
        tv.autocorrectionType = .no
        tv.autocapitalizationType = .none
        tv.spellCheckingType = .no
        tv.smartQuotesType = .no
        tv.smartDashesType = .no
        tv.smartInsertDeleteType = .no
        tv.inlinePredictionType = .no
        tv.dataDetectorTypes = []
        // A text to look for can be in any language.
        tv.keyboardType = mode == .intercept ? .default : .asciiCapable
        tv.typingAttributes = [.font: RuleTextView.font, .foregroundColor: UIColor.label]
        tv.accessibilityLabel = label
        tv.placeholder = placeholder
        tv.delegate = context.coordinator
        tv.text = text
        tv.choose = { [weak coordinator = context.coordinator] item in coordinator?.insert(item) }
        context.coordinator.view = tv
        context.coordinator.recheck(cursor: nil)
        // SNAKE_TEST_COMPLETE=1: types the start of a rule and shows the
        // suggestions, for a picture. Other text is typed as it is.
        if let typed = ProcessInfo.processInfo.environment["SNAKE_TEST_COMPLETE"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak tv] in
                guard let tv else { return }
                tv.becomeFirstResponder()
                tv.selectedRange = NSRange(location: (tv.text as NSString).length, length: 0)
                tv.insertText(typed == "1" ? "\nbad site.com\napp:(name:curl):example.com\na" : "\n" + typed)
            }
        }
        return tv
    }

    func updateUIView(_ tv: RuleTextView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.sent.isNew(text, shown: tv.text) {
            // Changed from outside.
            context.coordinator.replace(with: text, in: tv)
            context.coordinator.recheck(cursor: nil)
        } else if context.coordinator.tagged != PolicyRules.taggedApps(in: others, for: text) {
            context.coordinator.recheck(cursor: nil)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: RuleTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(fit.height, 140))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RuleTextViewRepresentable
        weak var view: RuleTextView?
        private var task: Task<Void, Never>?
        /// The lines of the other box that the last check knew.
        private(set) var tagged: [String] = []
        var sent = SentTexts()
        /// `parent.text` has this change already.
        private var replacing = false
        /// A text is put in here, which is not to be asked about again.
        private var putting = false
        /// The last suggestions and the range they replace.
        private var completion: RuleCompletion?

        init(_ parent: RuleTextViewRepresentable) { self.parent = parent }

        /// Rules in version 2 have more than one line, set in by two spaces: Return
        /// keeps them, and so does Tab on a keyboard.
        func textView(_ tv: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard !putting, !replacing, tv.markedTextRange == nil, tv.undoManager?.isUndoing != true, tv.undoManager?.isRedoing != true else { return true }
            if TwoSpaces.isSecond(text, in: range, of: tv.text) { return !put(text, in: range, of: tv) }
            guard Hiss.isHiss(text: tv.text) else { return true }
            let new: String
            switch text {
            case "\t": new = "  "
            case "\n": new = "\n" + Hiss.indent(of: tv.text, at: range.location)
            // Rules that say their place in a line go in as a block.
            default:
                guard parent.mode != .apps, parent.mode != .intercept, let block = Hiss.pasted(text, into: tv.text, at: range) else { return true }
                new = block
            }
            return new == text || !put(new, in: range, of: tv)
        }

        /// Puts a text in, in place of what was typed. False: it could not.
        private func put(_ new: String, in range: NSRange, of tv: UITextView) -> Bool {
            guard let from = tv.position(from: tv.beginningOfDocument, offset: range.location),
                  let to = tv.position(from: from, offset: range.length), let there = tv.textRange(from: from, to: to) else { return false }
            putting = true
            tv.replace(there, withText: new)
            putting = false
            // For the user's changes only, as in insert.
            if parent.text != tv.text { textViewDidChange(tv) }
            return true
        }

        /// The text comes from outside. The form of rules in version 2 (Format) can be undone.
        func replace(with text: String, in tv: RuleTextView) {
            replacing = true
            defer { replacing = false }
            guard tv.markedTextRange == nil, Hiss.isHiss(text: tv.text), !Hiss.differ(tv.text, text),
                  let all = tv.textRange(from: tv.beginningOfDocument, to: tv.endOfDocument) else {
                // What could be undone was typed in the other version.
                if Hiss.differ(tv.text, text) { tv.undoManager?.removeAllActions() }
                tv.text = text
                return
            }
            let old = tv.selectedRange.location, new = Hiss.place(old, in: tv.text, after: text)
            tv.undoManager?.beginUndoGrouping()
            tv.step(CursorStep(at: old, undoing: true))
            tv.replace(all, withText: text)
            tv.step(CursorStep(at: new, undoing: false))
            tv.undoManager?.endUndoGrouping()
            tv.selectedRange = NSRange(location: new, length: 0)
        }

        func textViewDidChange(_ tv: UITextView) {
            guard !replacing else { return }
            sent.send(tv.text)
            parent.text = tv.text
            (tv as? RuleTextView)?.setNeedsDisplay()
            recheck(cursor: tv.selectedRange.length == 0 ? tv.selectedRange.location : nil)
        }

        func textViewDidChangeSelection(_ tv: UITextView) {
            if (tv as? RuleTextView)?.keepCursor() == true { return }
            // While typing (the text is newer than the binding) the strip
            // stays until the next answer, so it does not blink at every
            // key; a tap on it does nothing meanwhile.
            if tv.text != parent.text {
                completion = nil
                return
            }
            // Moving the cursor away from the suggested word drops them.
            if let c = completion, tv.selectedRange.location != c.end || tv.selectedRange.length != 0 {
                show(nil)
            }
        }

        func textViewDidEndEditing(_ tv: UITextView) { show(nil) }

        /// Asks the core again, a moment after the last key.
        func recheck(cursor: Int?) {
            task?.cancel()
            let text = view?.text ?? parent.text
            let mode = parent.mode
            let helper = parent.helper
            // Behind the text, so that its lines keep their numbers.
            let more = PolicyRules.taggedApps(in: parent.others, for: text)
            tagged = more
            task = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(cursor == nil ? 250 : 120))
                guard !Task.isCancelled else { return }
                var result = try? await helper.checkRules(([text] + more).joined(separator: "\n"), mode: mode, apps: nil, cursor: cursor)
                if !more.isEmpty {
                    let own = text.components(separatedBy: "\n").count
                    result?.lines.removeAll { $0.line > own }
                }
                guard !Task.isCancelled else { return }
                guard let result else { self?.show(nil); return }
                guard let self, let tv = self.view, tv.text == text else { return }
                // Colours would end what an input method is composing; its
                // end is a change of the text, checked again.
                guard tv.markedTextRange == nil else { return }
                self.apply(result, to: tv)
                if let cursor, tv.isFirstResponder, tv.selectedRange == NSRange(location: cursor, length: 0) {
                    var c = result.completion
                    if c?.end != cursor { c = nil }
                    if mode == .intercept {
                        c?.items.removeAll { $0.text == "app=" } // iOS does not tell which app it is
                        if c?.items.isEmpty == true { c = nil }
                    }
                    if !self.parent.matchesApps { c = PhoneRules.completion(c, in: text) }
                    self.show(c)
                } else {
                    self.show(nil)
                }
            }
        }

        private func apply(_ result: RuleCheck, to tv: RuleTextView) {
            parent.check = result
            // Here, not when `check` changes: two texts can have the same one.
            let refused = WrongRule(result, in: tv.text)
            if let wrong = parent.wrong, wrong.wrappedValue != refused { wrong.wrappedValue = refused }
            let storage = tv.textStorage
            let ns = tv.text as NSString
            // Line starts in UTF-16 units, split on "\n" only, as the core
            // does (a Swift Character holds "\r\n" as one).
            var starts: [Int] = [0]
            for (i, u) in tv.text.utf16.enumerated() where u == 0x0A {
                starts.append(i + 1)
            }
            let selected = tv.selectedRange
            let all = NSRange(location: 0, length: ns.length)
            let idle = parent.matchesApps ? [] : PhoneRules(tv.text).idle
            storage.beginEditing()
            storage.setAttributes([.font: RuleTextView.font, .foregroundColor: UIColor.label], range: all)
            for l in result.lines where l.line - 1 < starts.count && l.line >= 1 {
                let base = starts[l.line - 1]
                for p in l.parts {
                    let r = NSRange(location: base + p.start, length: p.len)
                    guard r.location >= 0, NSMaxRange(r) <= ns.length else { continue }
                    storage.addAttribute(.foregroundColor, value: RuleColors.color(p.kind), range: r)
                    if p.kind == "action" { storage.addAttribute(.font, value: RuleTextView.bold, range: r) }
                }
                if idle.contains(l.line) {
                    let end = l.line < starts.count ? starts[l.line] - 1 : ns.length
                    storage.addAttributes([
                        .foregroundColor: UIColor.secondaryLabel,
                        .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    ], range: NSRange(location: base, length: max(end - base, 0)))
                }
                if let mark = l.mark, l.problem != nil {
                    var r = NSRange(location: base + mark.start, length: max(mark.len, 1))
                    if NSMaxRange(r) > ns.length { r.length = ns.length - r.location }
                    guard r.location >= 0, r.length > 0 else { continue }
                    storage.addAttributes([
                        .underlineStyle: NSUnderlineStyle.thick.rawValue | NSUnderlineStyle.patternDot.rawValue,
                        .underlineColor: l.error != nil ? UIColor.systemRed : UIColor.systemOrange,
                    ], range: r)
                }
            }
            storage.endEditing()
            tv.selectedRange = selected
            tv.typingAttributes = [.font: RuleTextView.font, .foregroundColor: UIColor.label]
        }

        private func show(_ c: RuleCompletion?) {
            completion = (c?.items.isEmpty ?? true) ? nil : c
            view?.suggestions = completion?.items ?? []
        }

        /// Puts a suggestion in place of what it completes.
        func insert(_ item: RuleItem) {
            guard let tv = view, let c = completion else { return }
            let ns = tv.text as NSString
            guard c.start >= 0, c.start <= c.end, c.end <= ns.length,
                  let from = tv.position(from: tv.beginningOfDocument, offset: c.start),
                  let to = tv.position(from: tv.beginningOfDocument, offset: c.end),
                  let range = tv.textRange(from: from, to: to) else { return }
            show(nil)
            // Through UITextInput, so undo and the delegate see it.
            tv.replace(range, withText: item.text)
            // Apple documents textViewDidChange for the user's changes only:
            // make sure the text is taken over and checked.
            if parent.text != tv.text { textViewDidChange(tv) }
        }
    }
}

/// The text view, with a bar of suggestions above the keyboard and a
/// placeholder while empty.
final class RuleTextView: UITextView {
    static var font: UIFont { font(.regular) }
    static var bold: UIFont { font(.bold) }

    private static func font(_ weight: UIFont.Weight) -> UIFont {
        UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 15, weight: weight))
    }

    /// The cursor that undoing just set. UIKit selects its own once more when the undo is over,
    /// still in the same call.
    private var keep: NSRange?

    /// Takes back what UIKit selected after the undo. True: it did.
    func keepCursor() -> Bool {
        guard let keep, undoManager?.isUndoing != true, undoManager?.isRedoing != true, selectedRange != keep else { return false }
        self.keep = nil
        selectedRange = keep
        return true
    }

    /// Registers the step for the next undo, or the next redo.
    func step(_ step: CursorStep) { undoManager?.registerUndo(withTarget: self, selector: #selector(take(_:)), object: step) }

    @objc private func take(_ step: CursorStep) {
        if step.counts(undoing: undoManager?.isUndoing == true) {
            let cursor = NSRange(location: min(step.at, (text as NSString).length), length: 0)
            selectedRange = cursor
            keep = cursor
            DispatchQueue.main.async { [weak self] in self?.keep = nil }
        }
        self.step(step)
    }

    var placeholder = "" { didSet { setNeedsDisplay() } }
    /// Text set from outside (not typed) also hides or shows the placeholder.
    override var text: String! { didSet { setNeedsDisplay() } }
    var choose: (@MainActor (RuleItem) -> Void)?
    var suggestions: [RuleItem] = [] { didSet { if suggestions != oldValue { bar.show(suggestions) } } }

    private lazy var bar: SuggestionBar = {
        let b = SuggestionBar(frame: CGRect(x: 0, y: 0, width: 320, height: SuggestionBar.height))
        b.choose = { [weak self] in self?.choose?($0) }
        return b
    }()

    override var inputAccessoryView: UIView? {
        get { bar }
        set {}
    }

    override func draw(_ rect: CGRect) {
        super.draw(rect)
        guard text.isEmpty, !placeholder.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: UIColor.placeholderText]
        (placeholder as NSString).draw(at: CGPoint(x: textContainerInset.left + textContainer.lineFragmentPadding,
                                                   y: textContainerInset.top),
                                       withAttributes: attrs)
    }
}

/// The suggestions above the keyboard: one solid strip, so that the page
/// behind it never runs through the words.
/// Nothing shows, and taps reach the page, while there is nothing to suggest.
final class SuggestionBar: UIView {
    /// The strip and the gaps around it. The text sizes stop growing
    /// where the strip would no longer hold them.
    static let height: CGFloat = 60
    var choose: (@MainActor (RuleItem) -> Void)?
    /// Counts the lists shown, so each one starts scrolled to its beginning.
    private var shown = 0
    private lazy var strip: UIView & UIContentView = content([]).makeContentView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = .flexibleWidth
        backgroundColor = .clear
        strip.backgroundColor = .clear
        strip.isHidden = true
        strip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(strip)
        NSLayoutConstraint.activate([
            strip.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 8),
            strip.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -8),
            strip.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            strip.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    func show(_ items: [RuleItem]) {
        strip.isHidden = items.isEmpty
        // The old words go too: they must not flash when the strip returns.
        shown += 1
        strip.configuration = content(Array(items.prefix(30)))
    }

    private func content(_ items: [RuleItem]) -> any UIContentConfiguration {
        UIHostingConfiguration {
            SuggestionStrip(items: items) { [weak self] in self?.choose?($0) }
                .id(shown)
                // The bar's constraints keep it clear of the sides; a home
                // indicator below must not squeeze the words.
                .ignoresSafeArea()
        }
        .margins(.all, 0)
    }
}

struct SuggestionStrip: View {
    let items: [RuleItem]
    let choose: @MainActor (RuleItem) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    if i > 0 { Divider().padding(.vertical, 12) }
                    Button { choose(item) } label: { label(item) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Suggestion \(item.text)")
                        .accessibilityValue(said(item.detail ?? ""))
                }
            }
            .padding(.horizontal, 6)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(.capsule)
        // Solid, not Liquid Glass: page text right behind glass still
        // showed through the words (seen in the Simulator).
        // The shadow sets it off from the rules card, which has its colour.
        .background {
            Capsule()
                .fill(Color(uiColor: .tertiarySystemBackground))
                .shadow(color: .black.opacity(0.25), radius: 5, y: 1)
        }
        .overlay { Capsule().strokeBorder(Color(uiColor: .separator)) }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func label(_ item: RuleItem) -> some View {
        AtMost(width: 260) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: item.text)
                    .font(.system(.subheadline, design: .monospaced, weight: .medium))
                    .truncationMode(.middle)
                if let detail = item.detail {
                    // The examples are for the wider lists on a computer.
                    Text(verbatim: said(detail.components(separatedBy: ", such as ")[0]))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .contentShape(.rect)
    }
}

/// Its content's own width, up to a limit. (A frame's maxWidth does not
/// limit what is in a horizontal scroll view, which proposes no width.)
struct AtMost: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let v = subviews.first else { return .zero }
        let ideal = v.sizeThatFits(.unspecified)
        return ideal.width <= width ? ideal : v.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
