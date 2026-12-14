import AppKit
import SnakeKit

/// The snake's head as the menu bar symbol.
///
/// The shape is the project's icon (snake.svg: tongue, head, eyes, on a
/// 128 x 128 canvas), drawn as a template image: one colour with the
/// eyes cut out, so the system tints it for light and dark menu bars
/// like its own symbols (Human Interface Guidelines, "The menu bar":
/// a menu bar extra uses a template image).
///
/// Each state gets the same head with a small badge in its lower right
/// corner, cut out of the head so it reads on its own, the way the
/// system's own menu bar symbols add a slash or a badge (HIG "The menu
/// bar", menu bar extras: black and clear shapes that the system tints;
/// HIG "SF Symbols": badges and slashes as variants of one symbol).
/// https://developer.apple.com/design/human-interface-guidelines/the-menu-bar
/// https://developer.apple.com/design/human-interface-guidelines/sf-symbols
///   routing     head only
///   atHome      house: the router carries the traffic
///   connecting  three dots: waiting for a tunnel's server
///   trouble     exclamation mark: a tunnel is off or failing
///   paused      faint head, pause bars
///   off         faint head, slash across it
///   noHelper    faint head, cross
enum MenuGlyph {
    static func image(for state: MenuSummary.State) -> NSImage {
        let image = draw(dimmed: state.dimmed, badge: state)
        image.accessibilityDescription = "Snake"
        return image
    }

    /// - dimmed: drawn faint, for "not routing now".
    static func image(dimmed: Bool) -> NSImage { draw(dimmed: dimmed, badge: .routing) }

    private static func draw(dimmed: Bool, badge: MenuSummary.State) -> NSImage {
        let side: CGFloat = 18
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            // The drawing spans x 14...114 and y 4...128 of the canvas.
            let scale = (side - 2) / 124
            ctx.translateBy(x: (side - 100 * scale) / 2 - 14 * scale, y: 1 - 4 * scale)
            ctx.scaleBy(x: scale, y: scale)
            // Faint: the whole layer below is composited at this alpha.
            ctx.setAlpha(dimmed ? 0.4 : 1)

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
            ctx.restoreGState()
            Self.badge(badge, in: ctx, side: side)
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Draws the state's badge (18 x 18 points, y down) at full strength
    /// over the head, with a clear gap around it.
    private static func badge(_ state: MenuSummary.State, in ctx: CGContext, side: CGFloat) {
        let black = NSColor.black.cgColor
        let c = CGPoint(x: side - 4.5, y: side - 4.5)
        func cut(_ path: CGPath, width: CGFloat) {
            ctx.saveGState()
            ctx.setBlendMode(.clear)
            ctx.addPath(path)
            ctx.setLineWidth(width)
            ctx.setLineCap(.round)
            ctx.strokePath()
            ctx.restoreGState()
        }
        func circleGap() {
            ctx.saveGState()
            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
            ctx.restoreGState()
        }
        ctx.setFillColor(black)
        ctx.setStrokeColor(black)
        ctx.setLineCap(.round)
        switch state {
        case .routing:
            return
        case .off:
            // A slash from top left to bottom right, with a gap on its
            // upper side, as in the system's ".slash" symbols.
            let slash = CGMutablePath()
            slash.move(to: CGPoint(x: 2, y: 2))
            slash.addLine(to: CGPoint(x: side - 2, y: side - 2))
            let gap = CGMutablePath()
            gap.move(to: CGPoint(x: 3.2, y: 0.8))
            gap.addLine(to: CGPoint(x: side - 0.8, y: side - 3.2))
            cut(gap, width: 2)
            ctx.addPath(slash)
            ctx.setLineWidth(1.6)
            ctx.strokePath()
        case .atHome:
            circleGap()
            let house = CGMutablePath()
            house.move(to: CGPoint(x: c.x - 3.4, y: c.y))
            house.addLine(to: CGPoint(x: c.x, y: c.y - 3.4))
            house.addLine(to: CGPoint(x: c.x + 3.4, y: c.y))
            house.addLine(to: CGPoint(x: c.x + 2.4, y: c.y))
            house.addLine(to: CGPoint(x: c.x + 2.4, y: c.y + 3.2))
            house.addLine(to: CGPoint(x: c.x - 2.4, y: c.y + 3.2))
            house.addLine(to: CGPoint(x: c.x - 2.4, y: c.y))
            house.closeSubpath()
            ctx.addPath(house)
            ctx.fillPath()
        case .connecting:
            circleGap()
            for dx in [-2.8, 0, 2.8] as [CGFloat] {
                ctx.fillEllipse(in: CGRect(x: c.x + dx - 0.9, y: c.y - 0.9, width: 1.8, height: 1.8))
            }
        case .trouble:
            circleGap()
            ctx.fill(CGRect(x: c.x - 0.8, y: c.y - 3.6, width: 1.6, height: 4.6))
            ctx.fillEllipse(in: CGRect(x: c.x - 0.9, y: c.y + 2, width: 1.8, height: 1.8))
        case .paused:
            circleGap()
            ctx.fill(CGRect(x: c.x - 2.4, y: c.y - 3.2, width: 1.7, height: 6.4))
            ctx.fill(CGRect(x: c.x + 0.7, y: c.y - 3.2, width: 1.7, height: 6.4))
        case .noHelper:
            circleGap()
            let cross = CGMutablePath()
            cross.move(to: CGPoint(x: c.x - 2.4, y: c.y - 2.4))
            cross.addLine(to: CGPoint(x: c.x + 2.4, y: c.y + 2.4))
            cross.move(to: CGPoint(x: c.x + 2.4, y: c.y - 2.4))
            cross.addLine(to: CGPoint(x: c.x - 2.4, y: c.y + 2.4))
            ctx.addPath(cross)
            ctx.setLineWidth(1.5)
            ctx.strokePath()
        }
    }
}

extension MenuGlyph {
    /// SNAKE_TEST_GLYPHS=<file.png>: every state's icon, large, on a
    /// light and a dark bar, for a picture in CI.
    static func writeSheet(to path: String) {
        let states = MenuSummary.State.allCases
        let cell: CGFloat = 72, scale: CGFloat = 3
        let size = NSSize(width: cell * CGFloat(states.count), height: cell * 2)
        let sheet = NSImage(size: size, flipped: true) { _ in
            for (row, dark) in [false, true].enumerated() {
                (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
                NSRect(x: 0, y: CGFloat(row) * cell, width: size.width, height: cell).fill()
                for (i, state) in states.enumerated() {
                    let glyph = image(for: state)
                    let tinted = NSImage(size: glyph.size, flipped: false) { r in
                        glyph.draw(in: r)
                        (dark ? NSColor.white : NSColor.black).set()
                        r.fill(using: .sourceAtop)
                        return true
                    }
                    let w = glyph.size.width * scale
                    tinted.draw(in: NSRect(x: CGFloat(i) * cell + (cell - w) / 2, y: CGFloat(row) * cell + 6, width: w, height: w))
                    let label = state.rawValue as NSString
                    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10),
                                                                .foregroundColor: dark ? NSColor.white : NSColor.black]
                    let lw = label.size(withAttributes: attrs).width
                    label.draw(at: NSPoint(x: CGFloat(i) * cell + (cell - lw) / 2, y: CGFloat(row) * cell + cell - 16), withAttributes: attrs)
                }
            }
            return true
        }
        guard let tiff = sheet.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }
}
