import AppKit
import SnakeKit
import SwiftUI

// The rule editor's suggestion list: a small floating panel under the
// word being typed, on Liquid Glass, laid out like Xcode's code
// completion (a kind badge, the suggestion, its detail on the right).
//
// Apple: Liquid Glass is for the functional layer that floats above the
// content; use the regular variant for components with a lot of text, as
// popovers (HIG Materials). AppKit puts a view on glass with
// NSGlassEffectView (macOS 26), as its contentView.
// https://developer.apple.com/design/human-interface-guidelines/materials
// https://developer.apple.com/documentation/appkit/nsglasseffectview
// https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass

/// What the list shows; the text view moves the selection with the keys.
@MainActor @Observable
final class SuggestionList {
    var items: [RuleItem] = []
    /// -1: none yet, so that Return stays a new line.
    var selected = 0
}

@MainActor
final class RuleSuggestions {
    static let rowHeight: CGFloat = 24
    static let width: CGFloat = 380
    static let maxRows = 9

    private let list = SuggestionList()
    private var panel: SuggestionPanel?
    /// Called with the suggestion that was picked (Return, Tab or a click).
    var choose: ((RuleItem) -> Void)?

    var isShown: Bool { panel?.isVisible == true }
    var items: [RuleItem] { list.items }
    var selected: RuleItem? { list.items.indices.contains(list.selected) ? list.items[list.selected] : nil }

    /// Shows the list with its top left corner under `word` (screen
    /// coordinates), inside `window`. Without `pick` no row is selected yet.
    func show(_ items: [RuleItem], under word: NSRect, in window: NSWindow, pick: Bool = true) {
        guard !items.isEmpty else { hide(); return }
        if list.items != items || !isShown {
            list.items = items
            list.selected = pick ? 0 : -1
        } else if pick, list.selected < 0 {
            list.selected = 0
        }
        let panel = self.panel ?? makePanel()
        let rows = CGFloat(min(items.count, Self.maxRows))
        let size = NSSize(width: Self.width, height: rows * Self.rowHeight + 12)
        // Lined up with the word's first character, as Xcode does; above
        // the word when there is no room below it.
        var origin = NSPoint(x: word.minX - 30, y: word.minY - 4 - size.height)
        if let screen = window.screen?.visibleFrame {
            if origin.y < screen.minY { origin.y = word.maxY + 4 }
            origin.x = min(max(origin.x, screen.minX), screen.maxX - size.width)
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        if panel.parent != window {
            panel.parent?.removeChildWindow(panel)
            window.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    func move(_ by: Int) {
        guard !list.items.isEmpty else { return }
        let from = list.selected < 0 && by < 0 ? 0 : list.selected
        list.selected = (from + by + list.items.count) % list.items.count
    }

    private func makePanel() -> SuggestionPanel {
        let p = SuggestionPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.hidesOnDeactivate = true
        p.isReleasedWhenClosed = false
        p.setAccessibilityRole(.list)
        p.setAccessibilityLabel(tr("Suggestions"))
        let glass = NSGlassEffectView()
        glass.cornerRadius = 12
        glass.contentView = FirstClickHostingView(rootView: SuggestionView(list: list) { [weak self] item in
            self?.choose?(item)
        })
        p.contentView = glass
        panel = p
        return p
    }
}

/// The panel never becomes key, so the first click on a row must count.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Never takes the keyboard from the text view (keys stay in the editor).
final class SuggestionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct SuggestionView: View {
    let list: SuggestionList
    let choose: (RuleItem) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(list.items.enumerated()), id: \.offset) { i, item in
                        SuggestionRow(item: item, selected: i == list.selected)
                            .id(i)
                            .contentShape(Rectangle())
                            .onTapGesture { choose(item) }
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.never)
            .onChange(of: list.selected) { _, i in proxy.scrollTo(max(i, 0)) }
        }
    }
}

struct SuggestionRow: View {
    let item: RuleItem
    let selected: Bool

    var body: some View {
        HStack(spacing: 8) {
            // A coloured letter for the kind, like Xcode's completion list.
            Text(Self.letter(item.kind))
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 16, height: 16)
                .background(Self.color(item.kind), in: .rect(cornerRadius: 4))
            Text(item.text)
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 8)
            if let detail = item.detail {
                Text(said(detail))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: RuleSuggestions.rowHeight)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.tint.opacity(0.3))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    static func letter(_ kind: String) -> String {
        switch kind {
        case "keyword": "K"
        case "recent": "R"
        case "path": "F"
        case "name": "A"
        default: "•"
        }
    }

    static func color(_ kind: String) -> Color {
        switch kind {
        case "keyword": Color(nsColor: RuleColors.color("keyword"))
        case "path": Color(nsColor: RuleColors.color("path"))
        case "name": Color(nsColor: RuleColors.color("name"))
        default: .gray
        }
    }
}
