import SnakeMobile
import SwiftUI

// The snakey protocol icons (assets/protocols), drawn from their path data
// as template images: SwiftUI paints them in the foreground colour, so they
// match the text beside them in light and dark mode, and they stay sharp at
// any size. mac/Sources/Snake/ProtocolIcon.swift has the same icon code.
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
