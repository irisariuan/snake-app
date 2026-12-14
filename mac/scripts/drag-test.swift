// Drags a row of the policy list with the mouse, as a person would, to
// check dragging in the real app (CI, sample data).
//
//   drag-test <rows file> <from> <over> <part> [picture.png]
//
// <rows file> is what the app writes with SNAKE_TEST_ROWS (one row per
// line: name, x, y, width, height, depth; points from the top left of
// the screen). The row <from> is dragged until the pointer is <part>
// (0 top to 1 bottom, may be more than 1) down the row <over>. A
// picture is taken while the row is held there, then it is dropped.
import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 5, let text = try? String(contentsOfFile: args[1], encoding: .utf8), let part = Double(args[4]) else {
    print("usage: drag-test <rows file> <from> <over> <part> [picture.png]")
    exit(2)
}
var rows: [String: CGRect] = [:]
for line in text.split(separator: "\n") {
    let f = line.split(separator: "\t").map(String.init)
    guard f.count >= 5, let x = Double(f[1]), let y = Double(f[2]), let w = Double(f[3]), let h = Double(f[4]) else { continue }
    rows[f[0]] = CGRect(x: x, y: y, width: w, height: h)
}
guard let from = rows[args[2]], let over = rows[args[3]] else {
    print("rows \(args[2]) or \(args[3]) are not in \(args[1]): \(rows.keys.sorted())")
    exit(2)
}

func post(_ type: CGEventType, _ p: CGPoint) {
    let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
    e?.post(tap: .cghidEventTap)
    usleep(15_000)
}

// Hold the row at its middle, on the text (clear of the switch).
let x = from.minX + from.width * 0.45
var p = CGPoint(x: x, y: from.midY)
let end = CGPoint(x: x, y: over.minY + CGFloat(part) * over.height)
post(.mouseMoved, p)
usleep(200_000)
post(.leftMouseDown, p)
usleep(150_000)
let steps = max(Int(abs(end.y - p.y) / 3), 8)
for i in 1...steps {
    p.y = from.midY + (end.y - from.midY) * CGFloat(i) / CGFloat(steps)
    post(.leftMouseDragged, p)
}
// A last small move, so the app sees the pointer at rest there.
post(.leftMouseDragged, CGPoint(x: end.x + 1, y: end.y))
post(.leftMouseDragged, end)
usleep(500_000)
if args.count > 5 {
    let shot = Process()
    shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    shot.arguments = ["-x", args[5]]
    try? shot.run()
    shot.waitUntilExit()
}
post(.leftMouseUp, end)
print("dragged \(args[2]) to \(args[4]) of \(args[3])")
