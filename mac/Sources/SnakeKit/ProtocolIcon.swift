import Foundation

/// One step of an icon's outline, in the icon's 32 x 32 box, with
/// absolute coordinates.
public enum IconPathStep: Equatable, Sendable {
    case move(x: Double, y: Double)
    case line(x: Double, y: Double)
    case quad(cx: Double, cy: Double, x: Double, y: Double)
    case cubic(c1x: Double, c1y: Double, c2x: Double, c2y: Double, x: Double, y: Double)
    case close
}

/// Reads SVG path data (the "d" of a <path>) into steps the apps can draw
/// with SwiftUI's Path. It knows the commands the protocol icons use:
/// M L H V C Q Z, upper case (absolute) and lower case (relative), with a
/// command's numbers repeated as in SVG. See
/// https://www.w3.org/TR/SVG2/paths.html#PathData
public enum IconPath {
    public static func steps(_ d: String) -> [IconPathStep] {
        var tokens: [String] = []
        var number = ""
        func flush() { if !number.isEmpty { tokens.append(number); number = "" } }
        for ch in d {
            if ch.isLetter {
                flush()
                tokens.append(String(ch))
            } else if ch == "-" {
                // A minus starts a new number (the icons use no exponents).
                flush()
                number.append(ch)
            } else if ch == "." && number.contains(".") {
                flush()
                number.append(ch)
            } else if ch.isNumber || ch == "." {
                number.append(ch)
            } else {
                flush()
            }
        }
        flush()

        var steps: [IconPathStep] = []
        var i = 0
        var command: Character = "M"
        var x = 0.0, y = 0.0
        var startX = 0.0, startY = 0.0
        func next() -> Double? {
            guard i < tokens.count, let v = Double(tokens[i]) else { return nil }
            i += 1
            return v
        }
        while i < tokens.count {
            if let c = tokens[i].first, c.isLetter {
                command = c
                i += 1
                if c == "Z" || c == "z" {
                    steps.append(.close)
                    x = startX; y = startY
                    continue
                }
            }
            let relative = command.isLowercase
            let dx = relative ? x : 0, dy = relative ? y : 0
            switch command.uppercased() {
            case "M":
                guard let a = next(), let b = next() else { return steps }
                x = a + dx; y = b + dy
                startX = x; startY = y
                steps.append(.move(x: x, y: y))
                // More pairs after a move are lines (SVG 2, 9.3.3).
                command = relative ? "l" : "L"
            case "L":
                guard let a = next(), let b = next() else { return steps }
                x = a + dx; y = b + dy
                steps.append(.line(x: x, y: y))
            case "H":
                guard let a = next() else { return steps }
                x = a + dx
                steps.append(.line(x: x, y: y))
            case "V":
                guard let b = next() else { return steps }
                y = b + dy
                steps.append(.line(x: x, y: y))
            case "Q":
                guard let a = next(), let b = next(), let c = next(), let e = next() else { return steps }
                steps.append(.quad(cx: a + dx, cy: b + dy, x: c + dx, y: e + dy))
                x = c + dx; y = e + dy
            case "C":
                guard let a = next(), let b = next(), let c = next(), let e = next(), let f = next(), let g = next() else { return steps }
                steps.append(.cubic(c1x: a + dx, c1y: b + dy, c2x: c + dx, c2y: e + dy, x: f + dx, y: g + dy))
                x = f + dx; y = g + dy
            default:
                // A command the icons do not use: stop rather than draw it wrong.
                return steps
            }
        }
        return steps
    }
}

extension SnakeyProtocol {
    /// The icon's outline, read from iconPath.
    public var iconSteps: [IconPathStep] { IconPath.steps(iconPath) }
}
