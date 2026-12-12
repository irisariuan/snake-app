import AppKit

/// The snake's head as the menu bar symbol.
///
/// The shape is the project's icon (snake.svg: tongue, head, eyes, on a
/// 128 x 128 canvas), drawn as a template image: one colour with the
/// eyes cut out, so the system tints it for light and dark menu bars
/// like its own symbols (Human Interface Guidelines, "The menu bar":
/// a menu bar extra uses a template image).
enum MenuGlyph {
    /// - dimmed: drawn faint, for "not routing now".
    static func image(dimmed: Bool) -> NSImage {
        let side: CGFloat = 18
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            // The drawing spans x 14...114 and y 4...128 of the canvas.
            let scale = (side - 2) / 124
            ctx.translateBy(x: (side - 100 * scale) / 2 - 14 * scale, y: 1 - 4 * scale)
            ctx.scaleBy(x: scale, y: scale)
            ctx.setFillColor(NSColor.black.withAlphaComponent(dimmed ? 0.4 : 1).cgColor)

            let tongue = CGMutablePath()
            tongue.move(to: CGPoint(x: 59, y: 52))
            tongue.addLine(to: CGPoint(x: 59, y: 32))
            tongue.addCurve(to: CGPoint(x: 48, y: 10), control1: CGPoint(x: 59, y: 24), control2: CGPoint(x: 51, y: 19))
            tongue.addQuadCurve(to: CGPoint(x: 64, y: 22), control: CGPoint(x: 58, y: 15))
            tongue.addQuadCurve(to: CGPoint(x: 80, y: 4), control: CGPoint(x: 69, y: 13))
            tongue.addCurve(to: CGPoint(x: 69, y: 32), control1: CGPoint(x: 77, y: 16), control2: CGPoint(x: 69, y: 23))
            tongue.addLine(to: CGPoint(x: 69, y: 52))
            tongue.closeSubpath()

            let head = CGMutablePath()
            head.move(to: CGPoint(x: 64, y: 43))
            head.addCurve(to: CGPoint(x: 96, y: 68), control1: CGPoint(x: 82, y: 43), control2: CGPoint(x: 81, y: 55))
            head.addCurve(to: CGPoint(x: 114, y: 99), control1: CGPoint(x: 108, y: 79), control2: CGPoint(x: 114, y: 88))
            head.addCurve(to: CGPoint(x: 85, y: 128), control1: CGPoint(x: 114, y: 117), control2: CGPoint(x: 89, y: 114))
            head.addLine(to: CGPoint(x: 43, y: 128))
            head.addCurve(to: CGPoint(x: 14, y: 99), control1: CGPoint(x: 39, y: 114), control2: CGPoint(x: 14, y: 117))
            head.addCurve(to: CGPoint(x: 32, y: 68), control1: CGPoint(x: 14, y: 88), control2: CGPoint(x: 20, y: 79))
            head.addCurve(to: CGPoint(x: 64, y: 43), control1: CGPoint(x: 47, y: 55), control2: CGPoint(x: 46, y: 43))
            head.closeSubpath()

            let eyes = CGMutablePath()
            eyes.move(to: CGPoint(x: 52, y: 73))
            eyes.addQuadCurve(to: CGPoint(x: 29, y: 96), control: CGPoint(x: 51, y: 93))
            eyes.addQuadCurve(to: CGPoint(x: 52, y: 73), control: CGPoint(x: 30, y: 79))
            eyes.closeSubpath()
            eyes.move(to: CGPoint(x: 76, y: 73))
            eyes.addQuadCurve(to: CGPoint(x: 99, y: 96), control: CGPoint(x: 77, y: 93))
            eyes.addQuadCurve(to: CGPoint(x: 76, y: 73), control: CGPoint(x: 98, y: 79))
            eyes.closeSubpath()

            // One transparency layer, so the tongue and the head, which
            // overlap, do not add up where the glyph is drawn faint.
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.addPath(tongue)
            ctx.fillPath()
            ctx.addPath(head)
            ctx.fillPath()
            ctx.setBlendMode(.clear)
            ctx.addPath(eyes)
            ctx.fillPath()
            ctx.endTransparencyLayer()
            return true
        }
        image.isTemplate = true
        return image
    }
}
