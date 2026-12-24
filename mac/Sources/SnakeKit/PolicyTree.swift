import Foundation

/// One row of the policy list: a folder's header or a policy.
public enum PolicyListRow: Hashable, Sendable {
    case folder(String)
    case policy(Int)

    public var isFolder: Bool {
        if case .folder = self { return true }
        return false
    }
}

/// The policy list as a tree: folders hold policies and folders.
///
/// The config keeps the list flat (`policies` in order, each with its
/// `folder`; `folders` with `parent`, and `at` for a folder with no
/// policies in it). The tree is how the list shows and how a drag moves
/// rows; `write(to:)` puts it back in the config.
public struct PolicyTree: Equatable, Sendable {
    /// What each folder holds, in order. The key nil is the top level.
    public private(set) var children: [String?: [PolicyListRow]] = [nil: []]
    /// The folders that hold what follows a router: no row goes in or out.
    public private(set) var closed: Set<String> = []

    /// The tree a config shows. Rows in one folder sort by where they
    /// are: a policy by its place in `policies`, a folder by its first
    /// policy (at any depth) or, with none, by its `at` (unset: the
    /// end); a folder goes before a policy at the same place, and
    /// folders at one place keep the order of `folders`. A policy whose
    /// folder is unknown, and a folder whose parent is unknown or that
    /// is in a loop of folders, show at the top level.
    public init(_ c: ClientConfig) {
        var order: [String: Int] = [:]  // the first folder of a name counts
        for (i, f) in c.folders.enumerated() where order[f.name] == nil && !f.name.isEmpty { order[f.name] = i }
        closed = Set(c.folders.filter { $0.from != nil }.map(\.name))
        // Each folder's parent, nil at the top level.
        var up: [String: String?] = [:]
        for name in order.keys {
            let p = c.folders[order[name]!].parent
            let known: String? = (p?.isEmpty == false && p != name && order[p!] != nil) ? p : nil
            up[name] = .some(known)
        }
        // A folder in a loop of folders shows at the top level.
        for name in order.keys {
            var seen: Set<String> = [name]
            var next = up[name] ?? nil
            while let n = next {
                if !seen.insert(n).inserted { up[name] = .some(nil); break }
                next = up[n] ?? nil
            }
        }
        func chain(_ name: String?) -> [String] {  // innermost first
            var out: [String] = []
            var next = name
            while let n = next, order[n] != nil, !out.contains(n) {
                out.append(n)
                next = up[n] ?? nil
            }
            return out
        }
        var first: [String: Int] = [:]  // each folder's first policy, at any depth
        var policyParent: [String?] = []
        for (i, p) in c.policies.enumerated() {
            let f = p.folder.flatMap { order[$0] != nil ? $0 : nil }
            policyParent.append(f)
            for name in chain(f) where first[name] == nil { first[name] = i }
        }
        // Sort key: place, folders first, order in `folders`.
        var keyed: [String?: [(key: (Int, Int, Int), row: PolicyListRow)]] = [:]
        var seenIDs = Set<Int>()
        for (i, p) in c.policies.enumerated() where seenIDs.insert(p.id).inserted {
            keyed[policyParent[i], default: []].append(((i, 1, 0), .policy(p.id)))
        }
        let total = c.policies.count
        for (name, n) in order {
            let at = first[name] ?? c.folders[n].at ?? total
            keyed[up[name] ?? nil, default: []].append(((min(max(at, 0), total), 0, n), .folder(name)))
        }
        for (parent, rows) in keyed {
            children[parent] = rows.sorted { $0.key < $1.key }.map(\.row)
        }
        for name in order.keys where children[name] == nil { children[name] = [] }
    }

    /// What a folder holds (nil: the top level), in order.
    public func rows(in folder: String?) -> [PolicyListRow] { children[folder] ?? [] }

    /// The folder a row is in: `.some(nil)` at the top level, nil for a
    /// row that is not in the tree.
    public func parent(of row: PolicyListRow) -> String?? {
        for (folder, rows) in children where rows.contains(row) { return .some(folder) }
        return nil
    }

    /// Whether a row stays where it is: a policy that follows a router.
    public func stays(_ row: PolicyListRow) -> Bool {
        guard let folder = parent(of: row) ?? nil else { return false }
        return closed.contains(folder)
    }

    /// The folders a row is in, outermost first (empty at the top level).
    public func path(of row: PolicyListRow) -> [String] {
        var out: [String] = []
        var next = parent(of: row) ?? nil
        while let n = next, !out.contains(n) {
            out.insert(n, at: 0)
            next = parent(of: .folder(n)) ?? nil
        }
        return out
    }

    /// How deep a row sits (0: the top level).
    public func depth(of row: PolicyListRow) -> Int { path(of: row).count }

    /// True when `row` is inside the folder `name`, at any depth.
    public func isInside(_ row: PolicyListRow, folder name: String) -> Bool {
        path(of: row).contains(name)
    }

    /// Every row, top to bottom, with how deep it sits. What is in a
    /// folder of `closed` is left out.
    public func shown(closed: Set<String> = []) -> [(row: PolicyListRow, depth: Int)] {
        var out: [(row: PolicyListRow, depth: Int)] = []
        func walk(_ folder: String?, _ depth: Int) {
            for row in rows(in: folder) {
                out.append((row, depth))
                if case .folder(let name) = row, !closed.contains(name) { walk(name, depth + 1) }
            }
        }
        walk(nil, 0)
        return out
    }

    /// Moves a row (a folder with all in it) into `folder` (nil: the top
    /// level), to place `index` among what that folder holds without the
    /// moved row. Does nothing for an unknown row or folder, or for a
    /// folder moved into itself. Returns whether the tree changed.
    @discardableResult
    public mutating func move(_ row: PolicyListRow, into folder: String?, at index: Int) -> Bool {
        guard let from = parent(of: row), children[folder] != nil, !stays(row), folder.map(closed.contains) != true else { return false }
        if case .folder(let name) = row {
            if folder == name { return false }
            if let folder, isInside(.folder(folder), folder: name) { return false }
        }
        let before = self
        children[from]?.removeAll { $0 == row }
        let count = children[folder]?.count ?? 0
        children[folder]?.insert(row, at: min(max(index, 0), count))
        return self != before
    }

    /// Puts the tree back in a config: the order of `policies`, each
    /// policy's `folder`, each folder's `parent`, the `at` of folders
    /// with no policies in them, and the order of `folders` (as the
    /// headers show, top to bottom).
    public func write(to c: inout ClientConfig) {
        let old = PolicyTree(c)
        var byID: [Int: Policy] = [:]
        for p in c.policies where byID[p.id] == nil { byID[p.id] = p }
        var policies: [Policy] = []
        var folderNames: [String] = []
        var before: [String: Int] = [:]   // policies in front of each folder
        var holds: [String: Int] = [:]    // policies in each folder, at any depth
        func walk(_ folder: String?) {
            for row in rows(in: folder) {
                switch row {
                case .policy(let id):
                    guard var p = byID.removeValue(forKey: id) else { continue }
                    // Only a row that moved gets a new folder, so a name
                    // this app does not know is kept as it was.
                    if old.parent(of: row) != .some(folder) { p.folder = folder }
                    policies.append(p)
                case .folder(let name):
                    folderNames.append(name)
                    before[name] = policies.count
                    walk(name)
                    holds[name] = policies.count - (before[name] ?? 0)
                }
            }
        }
        walk(nil)
        // Policies the tree does not have (the same id twice) stay, at the end.
        var seen = Set<Int>()
        policies.append(contentsOf: c.policies.filter { !seen.insert($0.id).inserted })
        c.policies = policies
        let rank = Dictionary(folderNames.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        var folders = c.folders
        for i in folders.indices {
            let name = folders[i].name
            guard rank[name] != nil else { continue }
            let up = parent(of: .folder(name)) ?? nil
            if old.parent(of: .folder(name)) != .some(up) { folders[i].parent = up }
            // Unset: a folder that has policies (they place it), and the
            // end of the list (the default).
            let at = holds[name] == 0 ? before[name] : nil
            folders[i].at = at == policies.count ? nil : at
        }
        c.folders = folders.enumerated().sorted {
            (rank[$0.element.name] ?? Int.max, $0.offset) < (rank[$1.element.name] ?? Int.max, $1.offset)
        }.map(\.element)
    }
}

/// A shown row and where it is on screen, top to bottom.
public struct PolicyRowBox: Equatable, Sendable {
    public var row: PolicyListRow
    public var depth: Int
    public var minY: Double
    public var maxY: Double
    public init(row: PolicyListRow, depth: Int, minY: Double, maxY: Double) {
        self.row = row; self.depth = depth; self.minY = minY; self.maxY = maxY
    }
    var midY: Double { (minY + maxY) / 2 }
}

/// Where a dragged row lands, and where the drop line shows it.
public struct PolicyDropPlan: Equatable, Sendable {
    /// The folder it goes into (nil: the top level).
    public var folder: String?
    /// Its place among what that folder holds without the dragged row.
    public var index: Int
    /// How deep it lands: the indent of the drop line.
    public var depth: Int
    /// Where the drop line is drawn (same scale as the boxes).
    public var lineY: Double
    /// False when the row would stay where it is.
    public var moves: Bool
}

extension PolicyTree {
    /// Where the dragged row lands with the pointer at height `y`.
    ///
    /// `boxes` are the rows on screen, top to bottom, the dragged row
    /// (and what is in it) still among them.
    ///
    /// The rules (the same on every platform):
    /// 1. A drop goes between two rows: the row above (A) and the row
    ///    below (B), not counting the dragged row and what is in it.
    ///    The pointer picks the pair it is between, measured from the
    ///    middle of A to the middle of B.
    /// 2. Between A and B the row can land at these depths: from B's
    ///    depth (0 at the end of the list) up to A's depth, and one
    ///    more when A is a folder, open or closed (into that folder).
    /// 3. With more than one depth, the pointer's height picks: the
    ///    part nearest A is the deepest, and each equal part further
    ///    down is one depth out. So just under a folder's last row is
    ///    "into the folder", a little lower is "after the folder".
    /// 4. Where the dragged row already sits between A and B: over the
    ///    row itself nothing changes; the lower half of A picks the
    ///    deeper depths, the upper half of B the outer ones.
    /// 5. The line is drawn where A and B meet; its indent is the
    ///    depth. At the row's own place it is drawn above the row, or
    ///    under it when the row moves out to an outer depth.
    /// 6. The row lands in the folder at that depth on the way to A
    ///    (A itself when A is a folder one depth out): in front of B
    ///    when B is in that folder, else as its last row.
    /// 7. Nothing goes in or out of the folder of a router's policies: its
    ///    depth is not one of those of rule 2, and between two of its rows
    ///    there is no place.
    public func plan(dragging item: PolicyListRow, boxes: [PolicyRowBox], y: Double) -> PolicyDropPlan? {
        guard !stays(item), let own = boxes.first(where: { $0.row == item }), let last = boxes.last else { return nil }
        let isDragged = { (r: PolicyListRow) -> Bool in
            if r == item { return true }
            if case .folder(let name) = item { return isInside(r, folder: name) }
            return false
        }
        let draggedMaxY = boxes.last { isDragged($0.row) }?.maxY ?? own.maxY
        let rest = boxes.filter { !isDragged($0.row) }
        // Rule 1.
        let slot = rest.filter { $0.midY <= y }.count
        let ownSlot = rest.filter { $0.minY < own.minY }.count
        let above = slot > 0 ? rest[slot - 1] : nil
        let below = slot < rest.count ? rest[slot] : nil
        // Rule 2.
        var way: [String] = []  // the folders down to A, outermost first
        if let above {
            way = path(of: above.row)
            if case .folder(let name) = above.row { way.append(name) }
        }
        var top = above.map { $0.depth + ($0.row.isFolder ? 1 : 0) } ?? 0
        let low = min(below?.depth ?? 0, top)
        if top > 0, top <= way.count, closed.contains(way[top - 1]) {  // Rule 7.
            if low == top { return nil }
            top -= 1
        }
        // Rules 3 and 4.
        var depth = top
        let zoneStart = above?.midY ?? (boxes.first?.minY ?? 0)
        let zoneEnd = below?.midY ?? (last.maxY + (last.maxY - last.minY) / 2)
        func part(_ y: Double, from a: Double, to b: Double, of deepest: Int, downTo shallowest: Int) -> Int {
            let count = deepest - shallowest + 1
            guard count > 1, b > a else { return deepest }
            let n = Int(((y - a) / (b - a) * Double(count)).rounded(.down))
            return deepest - min(max(n, 0), count - 1)
        }
        if slot == ownSlot {
            let stay = min(max(own.depth, low), top)
            if y < own.minY {
                depth = stay == top ? stay : part(y, from: zoneStart, to: own.minY, of: top, downTo: stay + 1)
            } else if y >= draggedMaxY {
                depth = stay == low ? stay : part(y, from: draggedMaxY, to: zoneEnd, of: stay - 1, downTo: low)
            } else {
                depth = stay
            }
        } else {
            depth = part(y, from: zoneStart, to: zoneEnd, of: top, downTo: low)
        }
        // Rule 6.
        let folder: String? = depth == 0 || depth > way.count ? nil : way[depth - 1]
        let siblings = rows(in: folder).filter { $0 != item }
        let index = below.flatMap { siblings.firstIndex(of: $0.row) } ?? siblings.count
        var after = self
        let moves = after.move(item, into: folder, at: index)
        // Rule 5.
        let lineY: Double
        if slot == ownSlot { lineY = depth < own.depth ? draggedMaxY : own.minY }
        else { lineY = below?.minY ?? last.maxY }
        return PolicyDropPlan(folder: folder, index: index, depth: depth, lineY: lineY, moves: moves)
    }
}

extension ClientConfig {
    /// The folder named `name` and the folders it is in, innermost first.
    /// A loop or a missing folder ends the chain.
    public func folderChain(_ name: String?) -> [Folder] {
        var chain: [Folder] = []
        var seen = Set<String>()
        var next = name
        while let n = next, !n.isEmpty, !seen.contains(n), let f = folders.first(where: { $0.name == n }) {
            seen.insert(n)
            chain.append(f)
            next = f.parent
        }
        return chain
    }

    /// True when `folder` is `ancestor` or inside it, at any depth.
    public func folder(_ folder: String?, isIn ancestor: String) -> Bool {
        folderChain(folder).contains { $0.name == ancestor }
    }

    /// Keeps each folder's policies (and folders) next to each other, as
    /// the list shows them, and places the folders with no policies.
    public mutating func groupFolders() {
        PolicyTree(self).write(to: &self)
    }

    /// Moves a row (a folder with all in it) into `folder` (nil: the top
    /// level) at place `index` among what it holds without the row.
    /// Returns whether anything changed.
    @discardableResult
    public mutating func move(_ row: PolicyListRow, into folder: String?, at index: Int) -> Bool {
        var tree = PolicyTree(self)
        guard tree.move(row, into: folder, at: index) else { return false }
        tree.write(to: &self)
        return true
    }

    /// Puts a row in a folder (nil: the top level) as its last row.
    @discardableResult
    public mutating func move(_ row: PolicyListRow, toEndOf folder: String?) -> Bool {
        move(row, into: folder, at: Int.max)
    }
}
