#if os(macOS)
import AppKit
import SwiftUI

// What the Activity page's details panel on the Mac is made of.

/// The top of the panel: what it is about. It stays while the rest scrolls.
public struct PanelHeader<Picture: View, Below: View>: View {
    private let title: String
    private let detail: String
    private let close: () -> Void
    private let picture: Picture
    private let below: Below

    public init(_ title: String, detail: String, close: @escaping () -> Void, @ViewBuilder picture: () -> Picture, @ViewBuilder below: () -> Below) {
        self.title = title
        self.detail = detail
        self.close = close
        self.picture = picture()
        self.below = below()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                picture.frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.headline)
                        .lineLimit(3)
                        .truncationMode(.middle)
                        .help(Text(verbatim: title))
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                Spacer(minLength: 0)
                Button(action: close) {
                    Label("Close", systemImage: "xmark")
                        .labelStyle(.iconOnly)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                    .help(Text("Close"))
            }
            below
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An app's icon, or a plain picture for a program without one and for
/// apps of another computer.
public struct AppPicture: View {
    private let path: String?
    @State private var icon: NSImage?

    public init(_ app: AppInfo, here: Bool) { path = here ? app.shownBundle : nil }

    public var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: "app.dashed").font(.title).foregroundStyle(.secondary)
            }
        }
        .accessibilityHidden(true) // its name stands beside it
        .task(id: path) {
            icon = path.flatMap { $0.hasSuffix(".app") && FileManager.default.fileExists(atPath: $0) ? NSWorkspace.shared.icon(forFile: $0) : nil }
        }
    }
}

/// A name and its value: on one line where both fit, else one below the
/// other, so that a long address is read from its start.
public struct PanelFact: View {
    private let name: String
    private let value: String
    private let warns: Bool

    public init(_ name: String, _ value: String, warns: Bool = false) {
        self.name = name
        self.value = value
        self.warns = warns
    }

    public var body: some View {
        Group {
            if value.contains(where: \.isNewline) {
                below // on one line only its first would show
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(verbatim: name)
                        Spacer(minLength: 12)
                        said
                    }
                    .lineLimit(1)
                    below
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var below: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: name)
            said
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var said: some View {
        Text(verbatim: value)
            .foregroundStyle(warns ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            .textSelection(.enabled)
    }
}

/// The steps of a connection, from the app to the site, one below the other.
public struct FlowStepsView: View {
    private let steps: [FlowStep]

    public init(_ steps: [FlowStep]) { self.steps = steps }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                row(step, next: i + 1 < steps.count ? steps[i + 1] : nil)
            }
        }
        .padding(.vertical, 4)
    }

    private func row(_ step: FlowStep, next: FlowStep?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 4) {
                Image(systemName: step.symbol)
                    .foregroundStyle(colour(step, plain: AnyShapeStyle(.tint)))
                    .frame(width: 22, height: 18)
                if let next {
                    DownLine()
                        .stroke(.secondary, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: next.state == .notReached ? [2, 5] : []))
                        .frame(width: 2)
                        .frame(minHeight: 10, maxHeight: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: step.title)
                    .fontWeight(.medium)
                    .foregroundStyle(colour(step, plain: AnyShapeStyle(.primary)))
                if let detail = step.detail {
                    Text(verbatim: detail).font(.callout).foregroundStyle(.secondary)
                }
            }
            .textSelection(.enabled)
            .padding(.bottom, next == nil ? 0 : 12)
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func colour(_ step: FlowStep, plain: AnyShapeStyle) -> AnyShapeStyle {
        switch step.state {
        case .fine: plain
        case .slow: AnyShapeStyle(.orange)
        case .failed: AnyShapeStyle(.red)
        case .notReached: AnyShapeStyle(.secondary)
        }
    }
}
#endif
