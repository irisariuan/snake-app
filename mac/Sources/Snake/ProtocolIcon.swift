import AppKit
import SnakeKit
import SwiftUI

// The snakey protocol icons (assets/protocols), drawn from their path data
// as template images: SwiftUI paints them in the foreground colour, so they
// match the text beside them in light and dark mode, and they stay sharp at
// any size. ios/App/ProtocolIcon.swift has the same icon code.
extension SnakeyProtocol {
    /// The icon at a size in points. In a Label, Picker or menu item it
    /// takes the colour of the text.
    func icon(size: CGFloat = 16) -> Image {
        let steps = iconSteps
        let scale = size / 32
        return Image(size: CGSize(width: size, height: size), label: Text(name)) { context in
            var path = Path()
            func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * scale, y: y * scale) }
            for step in steps {
                switch step {
                case let .move(x, y): path.move(to: p(x, y))
                case let .line(x, y): path.addLine(to: p(x, y))
                case let .quad(cx, cy, x, y): path.addQuadCurve(to: p(x, y), control: p(cx, cy))
                case let .cubic(ax, ay, bx, by, x, y): path.addCurve(to: p(x, y), control1: p(ax, ay), control2: p(bx, by))
                case .close: path.closeSubpath()
                }
            }
            context.fill(path, with: .color(.black), style: FillStyle(eoFill: true))
        }
        .renderingMode(.template)
    }
}

/// A protocol's name with its icon in front.
struct ProtocolLabel: View {
    let snake: SnakeyProtocol
    var text: String? = nil

    var body: some View {
        Label { Text(text ?? snake.name) } icon: { snake.icon() }
    }
}

/// SNAKE_TEST_PROTOCOLS=<file.png>: every protocol icon as the app draws
/// it, at several sizes, light and dark, for a picture in CI.
enum ProtocolSheet {
    @MainActor static func write(to path: String) {
        func half(_ scheme: ColorScheme) -> some View {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(SnakeyProtocol.allCases, id: \.self) { p in
                    HStack(spacing: 18) {
                        ProtocolLabel(snake: p).frame(width: 110, alignment: .leading)
                        ForEach([12, 16, 24, 48] as [CGFloat], id: \.self) { s in
                            p.icon(size: s).frame(width: 56)
                        }
                        Text("connected over \(p.name)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(20)
            .foregroundStyle(.primary)
            .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.97))
            .environment(\.colorScheme, scheme)
        }
        let renderer = ImageRenderer(content: HStack(spacing: 0) { half(.light); half(.dark) })
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }
}
