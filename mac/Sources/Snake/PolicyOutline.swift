import AppKit
import SnakeKit
import SwiftUI

/// The policy list: an AppKit outline view (NSOutlineView), the Mac's
/// own control for rows in folders. It brings the disclosure triangle
/// (acts on one click; Option-click opens all inside), the sliding open
/// and close, dragging with scrolling at the edges, and accessibility.
///
/// Where a dragged row lands is our own rule (PolicyTree.plan): the
/// pointer's height picks the place and how deep. The table's own drop
/// marks are off (NSTableView.DraggingDestinationFeedbackStyle.none
/// "exists to allow subclasses to implement their dragging destination
/// highlighting"); DropLineView draws ours.
///
/// Apple's guidance followed here:
/// - HIG Outline views: clicking a disclosure triangle expands only that
///   folder; "Retain people's expansion choices."
///   https://developer.apple.com/design/human-interface-guidelines/outline-views
/// - HIG Drag and drop: "dropping selected content within the same
///   container moves it"; "Display highlighting or other visual cues
///   only while the content is positioned above the destination";
///   "provide visual cues that help people identify one at a time."
///   https://developer.apple.com/design/human-interface-guidelines/drag-and-drop
struct PolicyOutline: NSViewRepresentable {
    var config: ClientConfig
    /// The running profile, whose switches the rows show and change
    /// (nil: each policy's own switch).
    var shownProfile: Int?
    @Binding var closed: Set<String>
    /// The line under a policy's name.
    var summary: (Policy) -> String
    /// Takes a changed config (shown at once, saved behind).
    var apply: (ClientConfig) -> Void
    var editPolicy: (Policy) -> Void
    var showPath: (Policy) -> Void
    /// Asks, then deletes.
    var deletePolicy: (Policy) -> Void
    /// A folder's settings, or what is followed for a router's.
    var editFolder: (String) -> Void
    /// Makes a router's policy the person's own (nil: the helper cannot).
    var makeOwn: ((Policy) -> Void)?
    /// What a folder's row says of its sync (nil: nothing).
    var folderNote: (String) -> String?
    /// The command that keeps something on this Mac, or syncs it again.
    var keepHere: (SyncedItem?) -> (title: String, act: () -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = PolicyOutlineView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .inset
        outline.rowSizeStyle = .custom
        outline.indentationPerLevel = 18
        outline.autoresizesOutlineColumn = false
        outline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outline.selectionHighlightStyle = .regular
        outline.allowsMultipleSelection = false
        outline.backgroundColor = .clear
        outline.gridStyleMask = [.solidHorizontalGridLineMask]
        // Our own drop line, not the table's marks.
        outline.draggingDestinationFeedbackStyle = .none
        outline.registerForDraggedTypes([Coordinator.dragType])
        outline.setDraggingSourceOperationMask(.move, forLocal: true)
        outline.setDraggingSourceOperationMask([], forLocal: false)
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.target = context.coordinator
        outline.doubleAction = #selector(Coordinator.doubleClicked(_:))
        outline.setAccessibilityLabel(tr("Policies"))
        outline.menuForRow = { [weak coordinator = context.coordinator] row in coordinator?.menu(forRow: row) }
        outline.keyOnRow = { [weak coordinator = context.coordinator] row, deletes in
            coordinator?.key(onRow: row, deletes: deletes) ?? false
        }
        outline.dragLeft = { [weak coordinator = context.coordinator] in coordinator?.hideLine() }
        context.coordinator.outline = outline

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = true
        outline.sizeLastColumnToFit()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update()
    }

    /// An outline view's item must be an object. One per row, kept, so
    /// the outline view knows a row again after a change.
    final class RowItem: NSObject {
        let row: PolicyListRow
        init(_ row: PolicyListRow) { self.row = row }
        override func isEqual(_ object: Any?) -> Bool { (object as? RowItem)?.row == row }
        override var hash: Int { row.hashValue }
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        static let dragType = NSPasteboard.PasteboardType("com.ariuan.snake.policy-row")

        var parent: PolicyOutline
        weak var outline: PolicyOutlineView?
        /// What the outline view shows now.
        private var config = ClientConfig()
        private var tree = PolicyTree(ClientConfig())
        private var loaded = false
        private var items: [PolicyListRow: RowItem] = [:]
        /// The row being dragged and where it would land.
        private var dragged: PolicyListRow?
        private var plan: PolicyDropPlan?
        private let line = DropLineView()
        /// True while we open and close folders ourselves (not the person).
        private var syncing = false

        init(_ parent: PolicyOutline) { self.parent = parent }

        private func item(for row: PolicyListRow) -> RowItem {
            if let known = items[row] { return known }
            let made = RowItem(row)
            items[row] = made
            return made
        }

        private func folderName(_ item: Any?) -> String? {
            if case .folder(let name)? = (item as? RowItem)?.row { return name }
            return nil
        }

        // MARK: Showing the config

        /// Takes the page's config and closed folders.
        func update() {
            guard let outline else { return }
            let new = PolicyTree(parent.config)
            config = parent.config
            if !loaded || new != tree {
                let old = loaded ? tree : nil
                tree = new
                loaded = true
                if let old, slide(from: old) {
                    syncExpansion(under: nil)
                    refreshCells()
                } else {
                    reload()
                }
            } else {
                refreshCells()
                syncExpansion(under: nil)
            }
            if outline.window != nil { writeRowsForTest() }
        }

        /// Policies that came or went slide in and out, and the others keep
        /// their place and mark. False: more than that changed.
        private func slide(from old: PolicyTree) -> Bool {
            guard let outline, dragged == nil else { return false }
            let (before, after) = (old.shown().map(\.row), tree.shown().map(\.row))
            let (gone, came) = (Set(before).subtracting(after), Set(after).subtracting(before))
            guard gone.count + came.count == 1, !gone.union(came).contains(where: \.isFolder),
                  before.filter({ !gone.contains($0) }) == after.filter({ !came.contains($0) }),
                  let row = gone.first ?? came.first else { return false }
            let folder = (gone.isEmpty ? tree : old).path(of: row).last
            // The others are where they were, in the same folders.
            for other in after where other != row && old.path(of: other) != tree.path(of: other) { return false }
            let inside = folder.map { item(for: .folder($0)) }
            guard inside == nil || outline.isItemExpanded(inside) && outline.row(forItem: inside) >= 0,
                  let at = (gone.isEmpty ? tree : old).rows(in: folder).firstIndex(of: row) else { return false }
            if gone.isEmpty {
                outline.insertItems(at: [at], inParent: inside, withAnimation: [.effectFade, .slideDown])
            } else {
                outline.removeItems(at: [at], inParent: inside, withAnimation: [.effectFade, .slideUp])
                items[row] = nil
            }
            return true
        }

        private func reload() {
            guard let outline else { return }
            syncing = true
            outline.reloadData()
            syncing = false
            syncExpansion(under: nil)
            writeRowsForTest()
        }

        /// Opens and closes folders (without sliding) to match `closed`.
        private func syncExpansion(under folder: String?) {
            guard let outline else { return }
            let was = syncing
            syncing = true
            defer { syncing = was }
            for row in tree.rows(in: folder) {
                guard case .folder(let name) = row else { continue }
                let item = item(for: row)
                let open = !parent.closed.contains(name)
                if open != outline.isItemExpanded(item) {
                    if open { outline.expandItem(item) } else { outline.collapseItem(item) }
                }
                if open { syncExpansion(under: name) }
            }
        }

        /// New texts and switches for the rows on screen, without a reload.
        private func refreshCells() {
            guard let outline else { return }
            for r in 0..<outline.numberOfRows {
                guard let item = outline.item(atRow: r) as? RowItem,
                      let view = outline.view(atColumn: 0, row: r, makeIfNecessary: false) else { continue }
                configure(view, for: item.row)
            }
        }

        private func configure(_ view: NSView, for row: PolicyListRow) {
            switch row {
            case .policy(let id):
                guard let cell = view as? PolicyCell, let i = config.policies.firstIndex(where: { $0.id == id }) else { return }
                let policy = config.policies[i]
                cell.show(number: i + 1, of: config.policies.count, name: policy.name,
                          summary: parent.summary(policy), isOn: config.isOn(id, in: parent.shownProfile))
                cell.setAccessibilityIdentifier("policy-row-\(id)")
                cell.toggled = { [weak self] on in
                    guard let self else { return }
                    var c = self.config
                    c.setOn(on, policy: id, in: self.parent.shownProfile)
                    self.parent.apply(c)
                }
            case .folder(let name):
                guard let cell = view as? FolderCell else { return }
                let isOpen = !parent.closed.contains(name)
                let count = config.policies.filter { tree.isInside(.policy($0.id), folder: name) }.count
                cell.show(name: name, isOpen: isOpen, count: count, followed: tree.closed.contains(name), note: parent.folderNote(name),
                          isOn: !(config.folders.first { $0.name == name }?.off ?? false))
                cell.setAccessibilityIdentifier("folder-row-" + name)
                cell.toggled = { [weak self] on in
                    guard let self, let i = self.config.folders.firstIndex(where: { $0.name == name }) else { return }
                    var c = self.config
                    c.folders[i].off = on ? nil : true
                    self.parent.apply(c)
                }
                cell.openSettings = { [weak self] in self?.parent.editFolder(name) }
            }
        }

        // MARK: NSOutlineViewDataSource

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            if item != nil, folderName(item) == nil { return 0 }
            return tree.rows(in: folderName(item)).count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            self.item(for: tree.rows(in: folderName(item))[index])
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            folderName(item) != nil
        }

        // MARK: NSOutlineViewDelegate

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let row = (item as? RowItem)?.row else { return nil }
            let id = NSUserInterfaceItemIdentifier(row.isFolder ? "folder" : "policy")
            let view: NSView
            if let reused = outlineView.makeView(withIdentifier: id, owner: nil) {
                view = reused
            } else {
                view = row.isFolder ? FolderCell() : PolicyCell()
                view.identifier = id
            }
            configure(view, for: row)
            return view
        }

        func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            folderName(item) != nil ? 32 : 44
        }

        func outlineViewItemDidExpand(_ notification: Notification) { expansionChanged(notification, open: true) }
        func outlineViewItemDidCollapse(_ notification: Notification) { expansionChanged(notification, open: false) }

        /// The person opened or closed a folder: remembered between launches.
        private func expansionChanged(_ notification: Notification, open: Bool) {
            guard !syncing, let name = folderName(notification.userInfo?["NSObject"]) else { return }
            var closed = parent.closed
            if open { closed.remove(name) } else { closed.insert(name) }
            if closed != parent.closed { parent.closed = closed }
            if let outline, let view = outline.view(atColumn: 0, row: outline.row(forItem: item(for: .folder(name))), makeIfNecessary: false) as? FolderCell {
                view.showOpen(open)
            }
            // Folders inside it show as they were left.
            if open { syncExpansion(under: name) }
            writeRowsForTest()
        }

        /// A double-click on a folder's header opens or closes it (the
        /// triangle itself acts on one click); on a policy it opens the editor.
        @objc func doubleClicked(_ sender: Any?) {
            guard let outline, outline.clickedRow >= 0,
                  let item = outline.item(atRow: outline.clickedRow) as? RowItem else { return }
            switch item.row {
            case .folder:
                if outline.isItemExpanded(item) { outline.animator().collapseItem(item) }
                else { outline.animator().expandItem(item) }
            case .policy(let id):
                if let policy = config.policies.first(where: { $0.id == id }) { parent.editPolicy(policy) }
            }
        }

        /// Return opens a policy's editor or a folder's settings; Delete
        /// asks, then deletes a policy, as the menu does.
        func key(onRow r: Int, deletes: Bool) -> Bool {
            guard let row = (outline?.item(atRow: r) as? RowItem)?.row else { return false }
            switch row {
            case .folder(let name):
                if deletes { return false }
                parent.editFolder(name)
            case .policy(let id):
                guard let policy = config.policies.first(where: { $0.id == id }) else { return false }
                if deletes {
                    // A followed one would come back.
                    if policy.from != nil { return false }
                    parent.deletePolicy(policy)
                } else {
                    parent.editPolicy(policy)
                }
            }
            return true
        }

        // MARK: Dragging

        func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
            // A router's policy stays in its folder.
            guard let row = (item as? RowItem)?.row, !tree.stays(row) else { return nil }
            let board = NSPasteboardItem()
            board.setString(String(describing: row), forType: Self.dragType)
            return board
        }

        func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
                         willBeginAt screenPoint: NSPoint, forItems draggedItems: [Any]) {
            dragged = (draggedItems.first as? RowItem)?.row
            plan = nil
            // The picture that follows the pointer: the row's own content
            // on nothing (no box behind it), a little see-through (HIG
            // Drag and drop: "a translucent representation of the content").
            guard let first = draggedItems.first else { return }
            let row = outlineView.row(forItem: first)
            guard row >= 0, let view = outlineView.view(atColumn: 0, row: row, makeIfNecessary: false),
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            let size = view.bounds.size
            let image = NSImage(size: size, flipped: false) { rect in
                rep.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.75, respectFlipped: true, hints: nil)
            }
            let frame = outlineView.convert(view.bounds, from: view)
            session.enumerateDraggingItems(options: [], for: outlineView, classes: [NSPasteboardItem.self],
                                           searchOptions: [:]) { item, _, _ in
                item.setDraggingFrame(frame, contents: image)
            }
        }

        func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
                         endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragged = nil
            hideLine()
        }

        func outlineView(_ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo,
                         proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
            guard let dragged, (info.draggingSource as? NSOutlineView) === outlineView else {
                hideLine()
                return []
            }
            let y = outlineView.convert(info.draggingLocation, from: nil).y
            var boxes: [PolicyRowBox] = []
            for r in 0..<outlineView.numberOfRows {
                guard let row = (outlineView.item(atRow: r) as? RowItem)?.row else { continue }
                let rect = outlineView.rect(ofRow: r)
                boxes.append(PolicyRowBox(row: row, depth: outlineView.level(forRow: r),
                                          minY: Double(rect.minY), maxY: Double(rect.maxY)))
            }
            guard let plan = tree.plan(dragging: dragged, boxes: boxes, y: Double(y)) else {
                hideLine()
                return []
            }
            if plan != self.plan {
                self.plan = plan
                showLine(plan)
            }
            return .move
        }

        func outlineView(_ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo,
                         item: Any?, childIndex index: Int) -> Bool {
            defer { hideLine() }
            guard let dragged, let plan else { return false }
            guard plan.moves else { return true }
            let moved = self.item(for: dragged)
            let oldParent = outlineView.parent(forItem: moved)
            let oldIndex = outlineView.childIndex(forItem: moved)
            var c = config
            guard c.move(dragged, into: plan.folder, at: plan.index) else { return true }
            config = c
            tree = PolicyTree(c)
            let newParent = plan.folder.map { self.item(for: .folder($0)) }
            let place = tree.rows(in: plan.folder).firstIndex(of: dragged)
            if oldIndex >= 0, let place, newParent == nil || outlineView.isItemExpanded(newParent) {
                // The row slides to its new place.
                outlineView.beginUpdates()
                outlineView.moveItem(at: oldIndex, inParent: oldParent, to: place, inParent: newParent)
                outlineView.endUpdates()
                syncExpansion(under: nil)
                refreshCells()
            } else {
                reload()
            }
            logMove(dragged, plan)
            // Shown at once; saved behind (undone with a message if refused).
            parent.apply(c)
            writeRowsForTest()
            return true
        }

        private func showLine(_ plan: PolicyDropPlan) {
            guard let outline, outline.numberOfRows > 0 else { return }
            // Where a row's content starts at the top level; the ring
            // sits where that depth's triangle would be.
            let cell = outline.plainFrameOfCell(row: 0)
            let start = cell.minX - CGFloat(outline.level(forRow: 0)) * outline.indentationPerLevel
            let x = start - 9 + CGFloat(plan.depth) * outline.indentationPerLevel
            let frame = NSRect(x: x, y: CGFloat(plan.lineY) - DropLineView.height / 2,
                               width: max(cell.maxX - x, 24), height: DropLineView.height)
            if line.superview !== outline { outline.addSubview(line, positioned: .above, relativeTo: nil) }
            line.frame = frame
            line.isHidden = false
            line.needsDisplay = true
        }

        func hideLine() {
            plan = nil
            line.isHidden = true
        }

        // MARK: Menus

        func menu(forRow r: Int) -> NSMenu? {
            guard let outline, r >= 0, let row = (outline.item(atRow: r) as? RowItem)?.row else { return nil }
            let menu = NSMenu()
            let folders = tree.shown().compactMap { shown -> String? in
                if case .folder(let name) = shown.row, !tree.closed.contains(name) { return name }
                return nil
            }
            func moveMenu(allowed: [String]) -> NSMenuItem {
                let item = NSMenuItem(title: tr("Move to Folder"), action: nil, keyEquivalent: "")
                let sub = NSMenu()
                sub.addItem(ActionItem(tr("None")) { [weak self] in self?.move(row, toEndOf: nil) })
                for f in allowed {
                    sub.addItem(ActionItem(f) { [weak self] in self?.move(row, toEndOf: f) })
                }
                item.submenu = sub
                return item
            }
            func addKeepHere(_ item: SyncedItem?) {
                if let k = parent.keepHere(item) { menu.addItem(ActionItem(k.title, k.act)) }
            }
            switch row {
            case .policy(let id):
                menu.addItem(ActionItem(tr("Edit…")) { [weak self] in
                    if let p = self?.config.policies.first(where: { $0.id == id }) { self?.parent.editPolicy(p) }
                })
                menu.addItem(ActionItem(tr("Show Path…")) { [weak self] in
                    if let p = self?.config.policies.first(where: { $0.id == id }) { self?.parent.showPath(p) }
                })
                if !tree.stays(row) { menu.addItem(moveMenu(allowed: folders)) }
                let policy = config.policies.first { $0.id == id }
                if policy?.from != nil, parent.makeOwn != nil {
                    menu.addItem(ActionItem(tr("Make It Your Own…")) { [weak self] in
                        if let p = self?.config.policies.first(where: { $0.id == id }) { self?.parent.makeOwn?(p) }
                    })
                }
                addKeepHere(policy?.synced)
                // A followed one would come back.
                if policy?.from == nil { menu.addItem(ActionItem(tr("Delete…")) { [weak self] in
                    if let p = self?.config.policies.first(where: { $0.id == id }) { self?.parent.deletePolicy(p) }
                }) }
            case .folder(let name):
                menu.addItem(moveMenu(allowed: folders.filter { $0 != name && !tree.isInside(.folder($0), folder: name) }))
                addKeepHere(.folder(name))
                menu.addItem(ActionItem(tr("Folder Settings…")) { [weak self] in self?.parent.editFolder(name) })
            }
            return menu
        }

        /// The menu's "Move to Folder": into a folder as its last row;
        /// "None": to the top level, right after the folder it was in.
        private func move(_ row: PolicyListRow, toEndOf folder: String?) {
            var c = config
            if let folder {
                c.move(row, toEndOf: folder)
            } else if let outer = tree.path(of: row).first,
                      let at = tree.rows(in: nil).firstIndex(of: .folder(outer)) {
                c.move(row, into: nil, at: at + 1)
            }
            if c != config { parent.apply(c) }
        }

        // MARK: For tests by hand and in CI

        /// SNAKE_TEST_MOVES=<file>: a log of the drops.
        private func logMove(_ row: PolicyListRow, _ plan: PolicyDropPlan) {
            guard let path = ProcessInfo.processInfo.environment["SNAKE_TEST_MOVES"] else { return }
            func walk(_ folder: String?) -> String {
                tree.rows(in: folder).map {
                    switch $0 {
                    case .policy(let id): return String(id)
                    case .folder(let f): return f + "[" + walk(f) + "]"
                    }
                }.joined(separator: " ")
            }
            append("drop \(row) into \(plan.folder ?? "-") at \(plan.index) depth \(plan.depth): \(walk(nil))\n", to: path)
        }

        /// SNAKE_TEST_ROWS=<file>: where each row is on screen (points
        /// from the top left of the main screen), for a scripted drag.
        private func writeRowsForTest() {
            guard let path = ProcessInfo.processInfo.environment["SNAKE_TEST_ROWS"] else { return }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, let outline = self.outline, let window = outline.window,
                      let screen = NSScreen.screens.first else { return }
                var text = ""
                for r in 0..<outline.numberOfRows {
                    guard let row = (outline.item(atRow: r) as? RowItem)?.row else { continue }
                    let inWindow = outline.convert(outline.rect(ofRow: r), to: nil)
                    let onScreen = window.convertToScreen(inWindow)
                    let name: String
                    switch row {
                    case .policy(let id): name = "policy:\(id)"
                    case .folder(let f): name = "folder:\(f)"
                    }
                    text += "\(name)\t\(Int(onScreen.minX))\t\(Int(screen.frame.maxY - onScreen.maxY))\t\(Int(onScreen.width))\t\(Int(onScreen.height))\t\(outline.level(forRow: r))\n"
                }
                try? text.write(toFile: path, atomically: true, encoding: .utf8)
            }
        }

        private func append(_ text: String, to path: String) {
            if !FileManager.default.fileExists(atPath: path) {
                FileManager.default.createFile(atPath: path, contents: nil)
            }
            guard let handle = FileHandle(forWritingAtPath: path) else { return }
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        }
    }
}

/// The outline view, with a menu per row and a call when a drag leaves.
final class PolicyOutlineView: NSOutlineView {
    var menuForRow: ((Int) -> NSMenu?)?
    var dragLeft: (() -> Void)?
    /// Return and Delete on the marked row; false: not for it.
    var keyOnRow: ((_ row: Int, _ deletes: Bool) -> Bool)?

    /// How far a folder's triangle starts to the left of its row's content.
    private var triangleLead: CGFloat?

    /// A row's place as the outline view lays it out (content after the
    /// triangle's column).
    func plainFrameOfCell(row: Int) -> NSRect { super.frameOfCell(atColumn: 0, row: row) }

    /// A policy has no triangle, so its row starts where a folder's
    /// triangle of the same level starts: rows of one level line up.
    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        guard row >= 0, row < numberOfRows, let leaf = item(atRow: row), !isExpandable(leaf) else { return frame }
        if triangleLead == nil {
            for r in 0..<numberOfRows where item(atRow: r).map({ isExpandable($0) }) == true {
                let triangle = frameOfOutlineCell(atRow: r)
                if triangle.width > 0 {
                    // The arrow is drawn a little inside its frame.
                    triangleLead = max(super.frameOfCell(atColumn: 0, row: r).minX - triangle.minX - 5, 0)
                }
                break
            }
        }
        let lead = triangleLead ?? 0
        frame.origin.x -= lead
        frame.size.width += lead
        return frame
    }

    override func keyDown(with event: NSEvent) {
        // Return, Enter; Delete, Forward Delete. With Command and the like: not ours.
        let plain = event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
        // A switch in a row passes on what it does not use, and a key held down comes again.
        if plain, !event.isARepeat, window?.firstResponder === self, selectedRow >= 0, let key = event.specialKey {
            let opens = key == .carriageReturn || key == .enter
            let deletes = key == .delete || key == .deleteForward
            if opens || deletes, keyOnRow?(selectedRow, deletes) == true { return }
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        menuForRow?(row(at: convert(event.locationInWindow, from: nil)))
    }

    // HIG Drag and drop: the cue goes away "when people drag the content away".
    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        super.draggingExited(sender)
        dragLeft?()
    }
}

/// A menu item that runs a closure.
private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}

/// The blue line that shows where a dragged row lands. The ring at its
/// start sits at the depth the row will take.
final class DropLineView: NSView {
    static let height: CGFloat = 8

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.setStroke()
        NSColor.controlAccentColor.setFill()
        let ring = NSBezierPath(ovalIn: NSRect(x: 1, y: 1, width: 6, height: 6))
        ring.lineWidth = 2
        ring.stroke()
        NSBezierPath(rect: NSRect(x: 8, y: 3, width: max(bounds.width - 8, 0), height: 2)).fill()
    }
}

/// A policy's row: its number, name, what it does, and its switch.
final class PolicyCell: NSTableCellView {
    private let number = NSTextField(labelWithString: "")
    private let name = NSTextField(labelWithString: "")
    private let summary = NSTextField(labelWithString: "")
    private let toggle = NSSwitch()
    private var numberWidth: NSLayoutConstraint!
    var toggled: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        number.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        number.textColor = .secondaryLabelColor
        number.alignment = .right
        name.lineBreakMode = .byTruncatingTail
        summary.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingTail
        toggle.target = self
        toggle.action = #selector(flip)
        let texts = NSStackView(views: [name, summary])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2
        for view in [number, texts, toggle] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        for label in [name, summary] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        texts.setContentHuggingPriority(.defaultLow, for: .horizontal)
        numberWidth = number.widthAnchor.constraint(equalToConstant: 12)
        NSLayoutConstraint.activate([
            numberWidth,
            number.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            number.firstBaselineAnchor.constraint(equalTo: name.firstBaselineAnchor),
            texts.leadingAnchor.constraint(equalTo: number.trailingAnchor, constant: 8),
            texts.centerYAnchor.constraint(equalTo: centerYAnchor),
            toggle.leadingAnchor.constraint(greaterThanOrEqualTo: texts.trailingAnchor, constant: 10),
            toggle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            toggle.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        textField = name
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(number n: Int, of count: Int, name: String, summary text: String, isOn: Bool) {
        number.stringValue = String(n)
        // As wide as the longest number in the list, so numbers line up.
        let widest = String(repeating: "0", count: String(count).count) as NSString
        numberWidth.constant = ceil(widest.size(withAttributes: [.font: number.font as Any]).width) + 4
        self.name.stringValue = name
        summary.stringValue = text
        summary.toolTip = text
        toggle.state = isOn ? .on : .off
        toggle.setAccessibilityLabel(name)
    }

    @objc private func flip() { toggled?(toggle.state == .on) }
}

/// A folder's header: its name, how many policies it holds while
/// closed, a switch for all in it, and its settings.
final class FolderCell: NSTableCellView {
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let toggle = NSSwitch()
    private let settings = NSButton()
    private var policies = 0
    private var followed = false
    private var note: String?
    var toggled: ((Bool) -> Void)?
    var openSettings: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        count.textColor = .secondaryLabelColor
        count.lineBreakMode = .byTruncatingTail
        count.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        toggle.controlSize = .mini
        toggle.target = self
        toggle.action = #selector(flip)
        settings.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: tr("Folder Settings"))
        settings.isBordered = false
        settings.imagePosition = .imageOnly
        settings.toolTip = tr("Folder Settings")
        settings.target = self
        settings.action = #selector(open)
        settings.setAccessibilityLabel(tr("Folder Settings"))
        for view in [icon, name, count, toggle, settings] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.widthAnchor.constraint(equalToConstant: 18),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            count.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 8),
            toggle.leadingAnchor.constraint(greaterThanOrEqualTo: count.trailingAnchor, constant: 10),
            settings.leadingAnchor.constraint(equalTo: toggle.trailingAnchor, constant: 8),
            settings.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
        ])
        textField = name
        imageView = icon
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// followed: it holds the policies of a router, and nothing else.
    func show(name: String, isOpen: Bool, count policies: Int, followed: Bool, note: String?, isOn: Bool) {
        self.note = note
        self.name.stringValue = name
        self.followed = followed
        self.policies = policies
        toggle.state = isOn ? .on : .off
        toggle.setAccessibilityLabel(name)
        showOpen(isOpen)
    }

    /// Closed, the header says how many policies are inside.
    func showOpen(_ isOpen: Bool) {
        icon.image = NSImage(systemSymbolName: followed ? "wifi.router" : isOpen ? "folder" : "folder.fill", accessibilityDescription: nil)
        let inside = policies == 1 ? tr("1 policy") : tr("\(policies) policies")
        count.stringValue = [followed ? tr("Follows this router") : nil, isOpen ? nil : inside, note].compactMap { $0 }.joined(separator: " · ")
    }

    @objc private func flip() { toggled?(toggle.state == .on) }
    @objc private func open() { openSettings?() }
}
