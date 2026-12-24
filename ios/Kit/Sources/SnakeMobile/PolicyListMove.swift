import Foundation

extension ClientConfig {
    /// The rows the iPhone's policy list shows, with their depth.
    public func listRows(closed: Set<String>) -> [(row: PolicyListRow, depth: Int)] {
        PolicyTree(self).shown(closed: closed)
    }

    /// Applies a move as SwiftUI's `List.onMove` reports it: the row at
    /// `from` dropped in the gap in front of the row at `to` (`to ==
    /// rows.count`: the end), on the rows `listRows(closed:)` gives.
    ///
    /// iOS reports only the gap, not the pointer's height, so this asks
    /// the shared drop rules (`PolicyTree.plan`, the same as on every
    /// platform) with the pointer at the line between the two rows.
    /// Where a gap allows more than one depth, that picks the outer one
    /// (after a folder rather than as its last row); "Move to Folder"
    /// in a row's menu reaches the end of a folder.
    ///
    /// Returns whether anything changed.
    @discardableResult
    public mutating func listMove(from: Int, to: Int, closed: Set<String>) -> Bool {
        let tree = PolicyTree(self)
        let shown = tree.shown(closed: closed)
        guard shown.indices.contains(from), (0...shown.count).contains(to) else { return false }
        let item = shown[from].row
        // The dragged block: the row and, for an open folder, what shows in it.
        var end = from + 1
        if case .folder(let name) = item {
            while end < shown.count, tree.isInside(shown[end].row, folder: name) { end += 1 }
        }
        // Dropped back where it was (or among its own rows): nothing moves.
        if (from...end).contains(to) { return false }
        let boxes = shown.enumerated().map { i, s in
            PolicyRowBox(row: s.row, depth: s.depth, minY: Double(i), maxY: Double(i + 1))
        }
        guard let plan = tree.plan(dragging: item, boxes: boxes, y: Double(to)), plan.moves else { return false }
        return move(item, into: plan.folder, at: plan.index)
    }

    /// Folders a row can be moved into: every folder, except a folder
    /// itself, the folders inside it and those of routers' policies.
    public func folders(for row: PolicyListRow) -> [String] {
        let tree = PolicyTree(self)
        return tree.shown().compactMap { s -> String? in
            guard case .folder(let name) = s.row, !tree.closed.contains(name) else { return nil }
            if case .folder(let me) = row, name == me || tree.isInside(.folder(name), folder: me) { return nil }
            return name
        }
    }
}
