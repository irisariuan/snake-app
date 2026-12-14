import Foundation

/// One row of the policy list as shown: a folder's header or a policy.
/// The list is flat, so one drag can move a policy past a folder or a
/// whole folder (with all in it) past other rows. Folders can be in
/// folders.
public enum PolicyListRow: Hashable, Sendable {
    case folder(String)
    case policy(Int)
}

/// Where a dragged row would land: in the gap in front of
/// `rows[gap]` (rows as `dropRows` gives them, without the dragged
/// rows; `gap == rows.count`: at the end), `depth` levels in.
public struct PolicyDrop: Hashable, Sendable {
    public var gap: Int
    public var depth: Int
    public init(gap: Int, depth: Int) { self.gap = gap; self.depth = depth }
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

    /// The folder a row is in (nil: the top level).
    public func parent(of row: PolicyListRow) -> String? {
        switch row {
        case .policy(let id):
            let f = policies.first { $0.id == id }?.folder
            return f?.isEmpty == false && folders.contains(where: { $0.name == f }) ? f : nil
        case .folder(let name):
            let p = folders.first { $0.name == name }?.parent
            return p?.isEmpty == false && p != name && folders.contains(where: { $0.name == p }) ? p : nil
        }
    }

    /// How deep a row sits (0: the top level), for indenting it.
    public func depth(of row: PolicyListRow) -> Int {
        guard let p = parent(of: row) else { return 0 }
        return folderChain(p).count
    }

    /// True when `folder` is `ancestor` or inside it, at any depth.
    public func folder(_ folder: String?, isIn ancestor: String) -> Bool {
        folderChain(folder).contains { $0.name == ancestor }
    }

    /// The rows in list order: each folder's header comes before what is
    /// in it (left out while the folder is closed).
    public func policyRows(closed: Set<String> = []) -> [PolicyListRow] {
        var rows: [PolicyListRow] = []
        var hiddenUnder: Int? = nil  // depth of a closed folder being skipped
        for row in treeSequence() {
            let d = depth(of: row)
            if let h = hiddenUnder {
                if d > h { continue }
                hiddenUnder = nil
            }
            rows.append(row)
            if case .folder(let name) = row, closed.contains(name) { hiddenUnder = d }
        }
        return rows
    }

    /// Every row, open or not, in list order. Folders and policies in one
    /// folder sort by where they are: a policy by its place in the list,
    /// a folder by its first policy (at any depth) or, empty, by `at`; a
    /// folder goes before a policy at the same place.
    func treeSequence() -> [PolicyListRow] {
        let index = Dictionary(policies.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        // The first policy of each folder, at any depth.
        var first: [String: Int] = [:]
        for (i, p) in policies.enumerated() {
            for f in folderChain(p.folder) where first[f.name] == nil { first[f.name] = i }
        }
        let order = Dictionary(folders.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
        func key(_ row: PolicyListRow) -> (Int, Int, Int) {
            switch row {
            case .policy(let id): return (index[id] ?? 0, 1, 0)
            case .folder(let name):
                let at = first[name] ?? folders.first { $0.name == name }?.at ?? policies.count
                return (min(max(at, 0), policies.count), 0, order[name] ?? 0)
            }
        }
        var children: [String: [PolicyListRow]] = [:]  // "" = the top level
        for p in policies { children[parent(of: .policy(p.id)) ?? "", default: []].append(.policy(p.id)) }
        var seen = Set<String>()
        for f in folders where !seen.contains(f.name) {
            seen.insert(f.name)
            // A folder in a loop of folders shows at the top level.
            let p = parent(of: .folder(f.name))
            let looped = p.map { folder($0, isIn: f.name) } ?? false
            children[looped ? "" : (p ?? ""), default: []].append(.folder(f.name))
        }
        var out: [PolicyListRow] = []
        var visited = Set<String>()
        func walk(_ parent: String) {
            for row in (children[parent] ?? []).sorted(by: { key($0) < key($1) }) {
                out.append(row)
                if case .folder(let name) = row, !visited.contains(name) {
                    visited.insert(name)
                    walk(name)
                }
            }
        }
        walk("")
        return out
    }

    /// Takes a full list order (as treeSequence gives, after a change):
    /// the policies follow it, empty folders get their `at`, and the
    /// folders are kept in the order their headers show.
    mutating func apply(sequence rows: [PolicyListRow]) {
        var byID: [Int: Policy] = [:]
        for p in policies { byID[p.id] = p }
        var newPolicies: [Policy] = []
        var placed: [String: Int] = [:]
        for row in rows {
            switch row {
            case .policy(let id): if let p = byID.removeValue(forKey: id) { newPolicies.append(p) }
            case .folder(let name): placed[name] = newPolicies.count
            }
        }
        newPolicies.append(contentsOf: policies.filter { byID[$0.id] != nil })
        policies = newPolicies
        var hasPolicies = Set<String>()
        for p in policies { for f in folderChain(p.folder) { hasPolicies.insert(f.name) } }
        let rank = Dictionary(rows.enumerated().compactMap { i, r -> (String, Int)? in
            if case .folder(let n) = r { return (n, i) } else { return nil }
        }, uniquingKeysWith: { a, _ in a })
        for i in folders.indices {
            // nil for none and for the end (the default).
            let at = hasPolicies.contains(folders[i].name) ? nil : placed[folders[i].name]
            folders[i].at = at == policies.count ? nil : at
        }
        folders = folders.enumerated().sorted {
            (rank[$0.element.name] ?? Int.max, $0.offset) < (rank[$1.element.name] ?? Int.max, $1.offset)
        }.map(\.element)
    }

    /// The rows shown while `item` is dragged: the shown rows without
    /// it and, for a folder, without all in it.
    public func dropRows(_ rows: [PolicyListRow], dragging item: PolicyListRow) -> [PolicyListRow] {
        rows.filter { $0 != item && !isInside($0, item) }
    }

    /// The levels a row dropped in the gap in front of `rows[gap]` can
    /// take (rows from dropRows): from the level of the row below (it
    /// must stay where it is) to the level of the row above, one more
    /// under a folder's header (into a closed folder: as its last row).
    public func dropLevels(_ rows: [PolicyListRow], gap: Int, closed: Set<String> = []) -> ClosedRange<Int> {
        let above: PolicyListRow? = gap > 0 && gap <= rows.count ? rows[gap - 1] : nil
        let below: PolicyListRow? = gap >= 0 && gap < rows.count ? rows[gap] : nil
        var top = 0
        if let above {
            top = depth(of: above)
            // Under a folder's header, open or closed: into it too.
            if case .folder = above { top += 1 }
        }
        let low = min(below.map { depth(of: $0) } ?? 0, top)
        return low...top
    }

    /// Where a drop lands with the pointer over `row` (a shown row), at
    /// `y` (0 top to 1 bottom of that row). The upper half of a row is
    /// the gap above it, the lower half the gap below. When that gap
    /// allows more than one level, the space from the middle of the row
    /// above to the middle of the row below is cut in bands: nearest the
    /// row above is the deepest level (into its folder), lower down each
    /// band is one level out.
    public func dropTarget(rows: [PolicyListRow], dragging item: PolicyListRow, over row: PolicyListRow,
                           y: Double, closed: Set<String> = []) -> PolicyDrop {
        let d = dropRows(rows, dragging: item)
        let y = min(max(y, 0), 0.999)
        let gap: Int
        var t: Double  // 0 nearest the row above, 1 nearest the row below
        if let p = d.firstIndex(of: row) {
            if y < 0.5 {
                gap = p
                t = p == 0 ? y * 2 : 0.5 + y
            } else {
                gap = p + 1
                t = gap == d.count ? (y - 0.5) * 2 : y - 0.5
            }
        } else {
            // Over the dragged rows: the gap they came from.
            let start = rows.firstIndex(of: item) ?? 0
            gap = rows[..<start].filter { d.contains($0) }.count
            t = y
        }
        let levels = dropLevels(d, gap: gap, closed: closed)
        let band = min(levels.count - 1, Int(t * Double(levels.count)))
        return PolicyDrop(gap: gap, depth: levels.upperBound - band)
    }

    /// Moves `item` (a shown row; a folder with all in it) to `drop`
    /// (from dropTarget, for the same rows). It goes into the folder that
    /// is `drop.depth` levels in on the way to the row above the gap.
    /// A folder never goes into itself.
    public mutating func drop(_ item: PolicyListRow, rows: [PolicyListRow], at drop: PolicyDrop,
                              closed: Set<String> = []) {
        let d = dropRows(rows, dragging: item)
        guard (0...d.count).contains(drop.gap), rows.contains(item) else { return }
        let levels = dropLevels(d, gap: drop.gap, closed: closed)
        let level = min(max(drop.depth, levels.lowerBound), levels.upperBound)
        let above: PolicyListRow? = drop.gap > 0 ? d[drop.gap - 1] : nil
        let below: PolicyListRow? = drop.gap < d.count ? d[drop.gap] : nil
        // The folders from the top level down to the row above.
        var path: [String] = []
        if let above {
            var inner = parent(of: above)
            if case .folder(let a) = above { inner = a }
            path = folderChain(inner).reversed().map(\.name)
        }
        let into: String? = level == 0 || level > path.count ? nil : path[level - 1]
        if case .folder(let name) = item, folder(into, isIn: name) { return }

        // The dragged rows, then where they go in the full list: in front
        // of the row below, else at the end.
        let full = treeSequence()
        guard let start = full.firstIndex(of: item) else { return }
        var end = start + 1
        while end < full.count, isInside(full[end], item) { end += 1 }
        let chunk = Array(full[start..<end])
        var rest = full
        rest.removeSubrange(start..<end)
        let at = below.flatMap { rest.firstIndex(of: $0) } ?? rest.count
        rest.insert(contentsOf: chunk, at: at)

        switch item {
        case .policy(let id):
            if let i = policies.firstIndex(where: { $0.id == id }) { policies[i].folder = into }
        case .folder(let name):
            if let i = folders.firstIndex(where: { $0.name == name }) { folders[i].parent = into }
        }
        apply(sequence: rest)
    }

    /// True when `row` is inside the folder `item` (false for a policy).
    private func isInside(_ row: PolicyListRow, _ item: PolicyListRow) -> Bool {
        if case .folder(let name) = item { return isInside(row, name) }
        return false
    }

    /// True when a row is inside the folder `name`, at any depth.
    private func isInside(_ row: PolicyListRow, _ name: String) -> Bool {
        switch row {
        case .policy: return folder(parent(of: row), isIn: name)
        case .folder(let f): return f != name && folder(f, isIn: name)
        }
    }

    /// Moves a folder (with all in it) in front of a row (nil: to the
    /// end), at that row's level.
    public mutating func moveFolder(_ name: String, before row: PolicyListRow?) {
        let rows = treeSequence()
        let d = dropRows(rows, dragging: .folder(name))
        let gap = row.flatMap { d.firstIndex(of: $0) } ?? d.count
        drop(.folder(name), rows: rows, at: PolicyDrop(gap: gap, depth: row.map { depth(of: $0) } ?? 0))
    }

    /// Puts a folder in another one (nil: the top level), as its last item.
    public mutating func setParent(of name: String, to parent: String?) {
        guard let i = folders.firstIndex(where: { $0.name == name }), !folder(parent, isIn: name) else { return }
        let rows = treeSequence()
        folders[i].parent = parent
        var rest = rows
        guard let start = rest.firstIndex(of: .folder(name)) else { return }
        var end = start + 1
        while end < rest.count, isInside(rest[end], name) { end += 1 }
        let chunk = Array(rest[start..<end])
        rest.removeSubrange(start..<end)
        var at = rest.count
        if let parent, let p = rest.firstIndex(of: .folder(parent)) {
            at = p + 1
            while at < rest.count, isInside(rest[at], parent) { at += 1 }
        }
        rest.insert(contentsOf: chunk, at: at)
        apply(sequence: rest)
    }
}
