// Temporary lab: which layout makes the sidebar flicker when an
// inspector opens in a narrow window. Not part of the app.
import AppKit
import SwiftUI

let env = ProcessInfo.processInfo.environment
let PLACE = env["LAB_PLACE"] ?? "detail"   // detail | outside | hstack
let VIS = env["LAB_VIS"] ?? "none"         // none | watch | bind
let STYLE = env["LAB_STYLE"] ?? "auto"     // auto | balanced | prominent
let CLICK = env["LAB_CLICK"] ?? "mouse"    // mouse | prog
let W = Double(env["LAB_W"] ?? "") ?? 980
let EDGE = env["LAB_EDGE"] == "1"
let LISTMIN = Double(env["LAB_LISTMIN"] ?? "") ?? 0
let WINMIN = Double(env["LAB_WINMIN"] ?? "") ?? 760
let INSP = env["LAB_INSP"] ?? "flex"       // flex | fixed | none
let CHURN = env["LAB_CHURN"] == "1"
let ANIM = env["LAB_ANIM"] ?? "on"          // on | off1 | off2
let MINAT = env["LAB_MINAT"] ?? (env["LAB_NOMIN"] == "1" ? "none" : "root")  // root | rootlead | none | list | detail | col | appkit
let RESIZE = env["LAB_RESIZE"] ?? "auto"   // auto | min
let t0 = ProcessInfo.processInfo.systemUptime

func log(_ s: String) {
    print(String(format: "%6.0f ", (ProcessInfo.processInfo.systemUptime - t0) * 1000) + s)
    fflush(stdout)
}

struct Item: Identifiable, Hashable {
    let id: Int
}

let items = (0..<40).map { Item(id: $0) }
let pages = ["Overview", "Policies", "Profiles", "All Apps", "Tunnels", "Router", "Activity", "Helper"]

@Observable final class Lab {
    var selected: Int?
    var page: String? = "Activity"
    var vis = NavigationSplitViewVisibility.automatic
    var width: CGFloat = 0
    var hid = false
    var search = ""
    var dns = true
    var tick = 0
    var detail: Int?
    var settled = true
}

let lab = Lab()

func visName(_ v: NavigationSplitViewVisibility) -> String {
    if v == .all { return "all" }
    if v == .detailOnly { return "detailOnly" }
    if v == .doubleColumn { return "double" }
    if v == .automatic { return "automatic" }
    return "?"
}

struct Details: View {
    let id: Int?
    var body: some View {
        Form {
            Section("Connection") {
                LabeledContent("Item", value: id.map(String.init) ?? "none")
                LabeledContent("Protocol", value: "TCP")
                LabeledContent("Address", value: "93.184.216.34:443")
                LabeledContent("Went", value: "Through Home")
            }
            Section("Program") {
                LabeledContent("Name", value: "Safari")
                LabeledContent("Process ID", value: "4242")
            }
        }
        .formStyle(.grouped)
    }
}

struct Root: View {
    @Bindable var lab: Lab

    var presented: Binding<Bool> {
        Binding(get: { CHURN ? lab.detail != nil : lab.selected != nil }, set: { new in
            log("EVENT inspector binding set \(new)")
            if !new && MINAT == "dyn4" { lab.settled = true }
            if !new { lab.selected = nil; lab.detail = nil }
        })
    }

    var quiet: Transaction {
        var t = Transaction()
        t.disablesAnimations = true
        return t
    }

    @ViewBuilder var details: some View {
        if INSP == "fixed" {
            Details(id: lab.selected).inspectorColumnWidth(320)
        } else if INSP == "none" {
            Details(id: lab.selected)
        } else {
            Details(id: lab.selected).inspectorColumnWidth(min: 260, ideal: 320, max: 480)
                .onAppear { log("EVENT details appear") }
                .onDisappear {
                    log("EVENT details disappear")
                    if MINAT == "dyn3" { lab.settled = true }
                }
        }
    }

    @ViewBuilder var list: some View {
        let l = List(selection: ANIM == "off2" ? $lab.selected.transaction(quiet) : $lab.selected) {
            ForEach(items.map { Item(id: $0.id + lab.tick * 1000) }) { i in
                VStack(alignment: .leading, spacing: 3) {
                    Text("Connection \(i.id % 1000)").fontWeight(.medium)
                    Text("example.com:443 · Through Home · Work Policy").foregroundStyle(.secondary)
                }
                .padding(.vertical, 3)
            }
        }
        .listStyle(.inset)
        if MINAT == "dyn3" || MINAT == "dyn4" {
            l.frame(minWidth: lab.selected == nil && lab.settled ? 560 : 240, minHeight: 380)
                .onChange(of: lab.selected) { _, new in
                    if new != nil { lab.settled = false }
                    log("EVENT settled \(lab.settled)")
                }
        } else if MINAT == "dyn" {
            l.frame(minWidth: lab.selected != nil ? 240 : 560, minHeight: 380)
        } else if MINAT == "dyn2" {
            l.frame(minWidth: 240, minHeight: 380)
        } else if MINAT == "list" {
            l.frame(minWidth: 400, minHeight: 480)
        } else if MINAT == "col" {
            l.frame(minHeight: 480)
        } else if LISTMIN > 0 { l.frame(minWidth: LISTMIN) } else { l }
    }

    @ViewBuilder var detailColumn: some View {
        if MINAT == "detail" {
            detailInner.frame(minWidth: 560, minHeight: 480)
        } else if MINAT == "col" {
            detailInner.navigationSplitViewColumnWidth(min: 560, ideal: 700)
        } else {
            detailInner
        }
    }

    @ViewBuilder var detailInner: some View {
        Group {
            if PLACE == "detail" && ANIM == "off1" {
                list.inspector(isPresented: presented) { details }
                    .transaction { $0.disablesAnimations = true; $0.animation = nil }
            } else if PLACE == "detail" {
                list.inspector(isPresented: presented) { details }
            } else if PLACE == "hstack" {
                HStack(spacing: 0) {
                    list
                    if lab.selected != nil {
                        Divider()
                        Details(id: lab.selected).frame(width: 320)
                    }
                }
            } else {
                list
            }
        }
        .navigationTitle("Activity")
        .searchable(text: $lab.search, prompt: "App, PID, site, policy or DNS")
        .toolbar {
            ToolbarItem {
                Toggle("Show DNS Lookups", systemImage: "text.magnifyingglass", isOn: $lab.dns)
            }
        }
    }

    @ViewBuilder var sidebar: some View {
        List(pages, id: \.self, selection: $lab.page) { p in
            Label(p, systemImage: "circle")
        }
        .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 260)
    }

    @ViewBuilder var rawSplit: some View {
        if VIS == "none" {
            NavigationSplitView { sidebar } detail: { detailColumn }
        } else {
            NavigationSplitView(columnVisibility: $lab.vis) { sidebar } detail: { detailColumn }
        }
    }

    @ViewBuilder var split: some View {
        if STYLE == "balanced" {
            rawSplit.navigationSplitViewStyle(.balanced)
        } else if STYLE == "prominent" {
            rawSplit.navigationSplitViewStyle(.prominentDetail)
        } else {
            rawSplit
        }
    }

    @ViewBuilder var placed: some View {
        if PLACE == "outside" {
            split.inspector(isPresented: presented) { details }
        } else {
            split
        }
    }

    var body: some View {
        placed
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { lab.width = $0 }
            .onChange(of: lab.vis) { log("EVENT vis -> \(visName(lab.vis))") }
            .onChange(of: lab.selected) { log("EVENT selected -> \(lab.selected.map(String.init) ?? "nil")"); if let s = lab.selected { lab.detail = s } }
            .onChange(of: lab.selected != nil) {
                guard VIS == "bind" else { return }
                if lab.selected != nil {
                    lab.hid = lab.vis != .detailOnly
                    if lab.width < 880 { lab.vis = .detailOnly }
                } else if lab.hid {
                    lab.hid = false
                    lab.vis = .all
                }
            }
    }
}

func mainWindow() -> NSWindow? {
    NSApp.windows.filter { $0.isVisible && $0.contentView != nil && !($0 is NSPanel) }
        .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
}

func collect<T: NSView>(_ v: NSView, _ out: inout [T]) {
    if let s = v as? T { out.append(s) }
    for c in v.subviews { collect(c, &out) }
}

func rootView(_ w: NSWindow) -> NSView? { w.contentView?.superview ?? w.contentView }

func state() -> String {
    guard let w = mainWindow(), let root = rootView(w) else { return "no window" }
    var svs: [NSSplitView] = []
    collect(root, &svs)
    var s = "win x\(Int(w.frame.minX)) w\(Int(w.frame.width))"
    for (i, sv) in svs.enumerated() {
        let f = sv.convert(sv.bounds, to: nil)
        s += " | sv\(i)[\(Int(f.minX))..\(Int(f.maxX))]:"
        for sub in sv.arrangedSubviews {
            let r = sub.convert(sub.bounds, to: nil)
            s += " \(Int(sub.frame.width))@\(Int(r.minX))" + (sv.isSubviewCollapsed(sub) ? "c" : "") + (sub.isHidden ? "h" : "") + (sub.alphaValue < 1 ? "a\(Int(sub.alphaValue * 100))" : "")
        }
        if let c = sv.delegate as? NSSplitViewController {
            s += " items " + c.splitViewItems.map { "\($0.behavior.rawValue)\($0.isCollapsed ? "C" : "o")" }.joined(separator: ",")
        }
    }
    var tables: [NSTableView] = []
    collect(root, &tables)
    for t in tables {
        let f = t.convert(t.visibleRect, to: nil)
        s += " | tbl\(t.numberOfRows)[\(Int(f.minX))..\(Int(f.maxX))]"
    }
    return s + " | sel \(lab.selected.map(String.init) ?? "-") vis \(visName(lab.vis))"
}

func structure() {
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

func click(row: Int) {
    if CLICK == "prog" {
        log("ACTION set selection \(row)")
        lab.selected = row
        return
    }
    guard let w = mainWindow(), let root = rootView(w) else { log("ACTION no window"); return }
    var tables: [NSTableView] = []
    collect(root, &tables)
    guard let t = tables.max(by: { $0.frame.width < $1.frame.width }), t.numberOfRows > row else {
        log("ACTION no table, falling back to setting the selection")
        lab.selected = row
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

final class Driver: NSObject, NSApplicationDelegate {
    var last = ""
    var timer: Timer?

    func after(_ s: Double, _ f: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f)
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        after(1.0) {
            if let w = mainWindow(), let vf = NSScreen.main?.visibleFrame {
                let x = EDGE ? vf.maxX - W : vf.minX + 20
                if MINAT == "appkit" { w.contentMinSize = NSSize(width: 760, height: 480) }
                w.setFrame(NSRect(x: x, y: vf.maxY - 660, width: W, height: 640), display: true)
            }
        }
        after(1.8) {
            structure()
            let t = Timer(timeInterval: 0.004, repeats: true) { _ in
                let s = state()
                if s != self.last { self.last = s; log(s) }
            }
            RunLoop.main.add(t, forMode: .common)
            self.timer = t
        }
        if CHURN {
            let c = Timer(timeInterval: 1.0, repeats: true) { _ in lab.tick += 1; log("EVENT churn \(lab.tick)") }
            RunLoop.main.add(c, forMode: .common)
        }
        after(2.2) { NSApp.activate(ignoringOtherApps: true); mainWindow()?.makeKeyAndOrderFront(nil) }
        after(2.5) { click(row: 2) }
        after(4.3) { structure() }
        after(4.5) { click(row: 5) }
        after(6.0) { log("ACTION clear selection"); lab.selected = nil; lab.detail = nil }
        after(7.5) { structure(); exit(0) }
    }
}

@main struct LabApp: App {
    @NSApplicationDelegateAdaptor(Driver.self) var driver
    var body: some Scene {
        #if LABWINDOW
        Window("Lab", id: "main") {
            if MINAT == "root" {
                Root(lab: lab).frame(minWidth: WINMIN, minHeight: 480)
            } else if MINAT == "rootlead" {
                Root(lab: lab).frame(minWidth: WINMIN, minHeight: 480, alignment: .topLeading)
            } else {
                Root(lab: lab)
            }
        }
        .defaultSize(width: W, height: 640)
        .windowResizability(RESIZE == "min" ? .contentMinSize : .automatic)
        #else
        WindowGroup {
            Root(lab: lab).frame(minWidth: WINMIN, minHeight: 480)
        }
        .defaultSize(width: W, height: 640)
        #endif
    }
}
