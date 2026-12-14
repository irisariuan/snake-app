// Temporary lab probe (not for main): logs the split views frame by frame.
import AppKit

private let labT0 = ProcessInfo.processInfo.systemUptime
private func log(_ s: String) {
    print(String(format: "%6.0f ", (ProcessInfo.processInfo.systemUptime - labT0) * 1000) + s)
    fflush(stdout)
}

private func mainWindow() -> NSWindow? {
    NSApp.windows.filter { $0.isVisible && $0.contentView != nil && !($0 is NSPanel) }
        .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
}

private func collect<T: NSView>(_ v: NSView, _ out: inout [T]) {
    if let s = v as? T { out.append(s) }
    for c in v.subviews { collect(c, &out) }
}

private func rootView(_ w: NSWindow) -> NSView? { w.contentView?.superview ?? w.contentView }

private func state() -> String {
    guard let w = mainWindow(), let root = rootView(w) else { return "no window" }
    var svs: [NSSplitView] = []
    collect(root, &svs)
    var s = "win x\(Int(w.frame.minX)) w\(Int(w.frame.width))"
    for (i, sv) in svs.enumerated() {
        s += " | sv\(i):"
        for sub in sv.arrangedSubviews {
            let r = sub.convert(sub.bounds, to: nil)
            s += " \(Int(sub.frame.width))@\(Int(r.minX))" + (sv.isSubviewCollapsed(sub) ? "c" : "") + (sub.isHidden ? "h" : "") + (sub.alphaValue < 1 ? "a\(Int(sub.alphaValue * 100))" : "")
        }
        if let c = sv.delegate as? NSSplitViewController {
            s += " items " + c.splitViewItems.map { "\($0.behavior.rawValue)\($0.isCollapsed ? "C" : "o")" }.joined(separator: ",")
        }
    }
    return s + " | sel - vis -"
}

private func structure() {
    guard let w = mainWindow(), let root = rootView(w) else { log("STRUCT no window"); return }
    log("STRUCT screen \(NSScreen.main?.frame ?? .zero) visible \(NSScreen.main?.visibleFrame ?? .zero)")
    log("STRUCT window \(w.frame) minSize \(w.minSize) contentMinSize \(w.contentMinSize) class \(type(of: w))")
    var svs: [NSSplitView] = []
    collect(root, &svs)
    for (i, sv) in svs.enumerated() {
        log("STRUCT sv\(i) \(type(of: sv)) vertical \(sv.isVertical) frame \(sv.frame) delegate \(sv.delegate.map { String(describing: type(of: $0)) } ?? "nil")")
        if let c = sv.delegate as? NSSplitViewController {
            log("STRUCT sv\(i) minimumThicknessForInlineSidebars \(c.minimumThicknessForInlineSidebars)")
            for it in c.splitViewItems {
                log("STRUCT sv\(i) item behavior \(it.behavior.rawValue) collapsed \(it.isCollapsed) canCollapse \(it.canCollapse) fromResize \(it.canCollapseFromWindowResize) collapseBehavior \(it.collapseBehavior.rawValue) min \(it.minimumThickness) max \(it.maximumThickness) hold \(it.holdingPriority.rawValue) fraction \(it.preferredThicknessFraction) autoMax \(it.automaticMaximumThickness) vc \(type(of: it.viewController)) width \(it.viewController.view.frame.width)")
            }
        }
    }
    var tables: [NSTableView] = []
    collect(root, &tables)
    for t in tables { log("STRUCT table \(type(of: t)) rows \(t.numberOfRows) width \(Int(t.frame.width))") }
}

private func click(row: Int) {
    guard let w = mainWindow(), let root = rootView(w) else { log("ACTION no window"); return }
    var tables: [NSTableView] = []
    collect(root, &tables)
    guard let t = tables.max(by: { $0.frame.width < $1.frame.width }), t.numberOfRows > row else {
        log("ACTION no table")
        return
    }
    let r = t.rect(ofRow: row)
    let p = t.convert(NSPoint(x: min(r.minX + 120, r.midX), y: r.midY), to: nil)
    log("ACTION click row \(row) at \(Int(p.x)),\(Int(p.y))")
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
            NSApp.postEvent(e, atStart: false)
        }
    }
}


enum LabProbe {
    private static var last = ""
    private static var timer: Timer?

    static func note(_ s: String) { log("EVENT " + s) }

    static func startIfAsked() {
        let env = ProcessInfo.processInfo.environment
        guard env["SNAKE_LAB"] == "1" else { return }
        let W = Double(env["LAB_W"] ?? "") ?? 980
        let edge = env["LAB_EDGE"] == "1"
        func after(_ s: Double, _ f: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f)
        }
        after(1.5) {
            NSApp.activate(ignoringOtherApps: true)
            if let w = mainWindow(), let vf = NSScreen.main?.visibleFrame {
                let x = edge ? vf.maxX - W : vf.minX + 20
                w.setFrame(NSRect(x: x, y: vf.maxY - 660, width: W, height: 640), display: true)
            }
        }
        after(2.5) {
            structure()
            let t = Timer(timeInterval: 0.004, repeats: true) { _ in
                let s = state()
                if s != last { last = s; log(s) }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        after(3.2) { click(row: 1) }
        after(6.0) { structure() }
        after(6.2) { click(row: 3) }
        after(8.2) {
            guard let w = mainWindow(), let root = rootView(w) else { return }
            var tables: [NSTableView] = []
            collect(root, &tables)
            log("ACTION deselect")
            tables.max(by: { $0.frame.width < $1.frame.width })?.deselectAll(nil)
        }
        after(10.5) { structure(); exit(0) }
    }
}
