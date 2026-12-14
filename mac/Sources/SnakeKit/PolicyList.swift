import Foundation

/// One row of the policy list as shown: a folder's header or a policy.
/// The list is flat, so one drag can move a policy past a folder or a
/// whole folder (with all in it) past other rows. Folders can be in
/// folders.
public enum PolicyListRow: Hashable, Sendable {
    case folder(String)
    case policy(Int)
    /// A thin line under an open folder's last row. It gives each folder
    /// edge two drop places: above the line, into the folder; below it,
    /// out of it. It cannot be dragged.
    case folderEnd(String)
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
        case .folderEnd(let name):
            return name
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
        for row in treeSequence(markers: true) {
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
    func treeSequence(markers: Bool = false) -> [PolicyListRow] {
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
            case .folderEnd:
                return (Int.max, 2, 0)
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
                    if markers { out.append(.folderEnd(name)) }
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
            case .folderEnd: break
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

    /// Moves the row at `from` so it lands in the gap in front of the row
    /// at `to` (`to == rows.count`: at the end), as a list drag reports it.
    /// `rows` are the rows shown (policyRows with the closed folders).
    ///
    /// Where it lands: at the level of the row above the gap. Under a
    /// policy: in that policy's folder. Under an open folder's header:
    /// into the folder. Under a folder's end line or a closed folder:
    /// beside that folder, out of it. So each folder edge has two drop
    /// places, above and below its end line. A folder moves with all that
    /// is in it and never into itself.
    public mutating func moveRow(in rows: [PolicyListRow], from: Int, to: Int) {
        guard rows.indices.contains(from), (0...rows.count).contains(to) else { return }
        let item = rows[from]
        if case .folderEnd = item { return }
        // Dropped where it is (the gap just above or below itself, which
        // the list reports either way): only its level can change.
        let inPlace = to == from || to == from + 1
        let belowAt = inPlace ? from + 1 : to
        let below: PolicyListRow? = belowAt < rows.count ? rows[belowAt] : nil
        let aboveAt = inPlace ? from - 1 : to - 1
        let above: PolicyListRow? = aboveAt >= 0 ? rows[aboveAt] : nil

        let into: String?
        switch above {
        case nil:
            into = nil
        case .policy?:
            into = parent(of: above!)
        case .folderEnd(let a)?:
            into = parent(of: .folder(a))
        case .folder(let a)?:
            // Open: what follows the header is in it (its end line, or the
            // dragged row itself dropped in place).
            let open = (below.map { isInside($0, a) } ?? false) || (inPlace && isInside(item, a))
            into = open ? a : parent(of: .folder(a))
        }
        if case .folder(let name) = item, folder(into, isIn: name) { return }
        if inPlace, into == parent(of: item) { return }

        // The dragged rows: the item and, for a folder, all in it.
        let full = treeSequence(markers: true)
        guard let start = full.firstIndex(of: item) else { return }
        var end = start + 1
        if case .folder(let name) = item {
            while end < full.count, isInside(full[end], name) { end += 1 }
        }
        let chunk = Array(full[start..<end])
        var rest = full
        rest.removeSubrange(start..<end)
        // Where in the full list: in front of the row below, else right
        // after the row above (and all in it, if it is a closed folder),
        // else the end.
        var at = rest.count
        if let below, let i = rest.firstIndex(of: below) {
            at = i
        } else if let above, let i = rest.firstIndex(of: above) {
            at = i + 1
            if case .folder(let a) = above, into != a {
                while at < rest.count, isInside(rest[at], a) { at += 1 }
            }
        }
        rest.insert(contentsOf: chunk, at: at)

        switch item {
        case .policy(let id):
            if let i = policies.firstIndex(where: { $0.id == id }) { policies[i].folder = into }
        case .folder(let name):
            if let i = folders.firstIndex(where: { $0.name == name }) { folders[i].parent = into }
        case .folderEnd:
            return
        }
        apply(sequence: rest.filter { if case .folderEnd = $0 { return false } else { return true } })
    }

    /// True when a row is inside the folder `name`, at any depth.
    private func isInside(_ row: PolicyListRow, _ name: String) -> Bool {
        switch row {
        case .policy: return folder(parent(of: row), isIn: name)
        case .folder(let f): return f != name && folder(f, isIn: name)
        case .folderEnd(let f): return folder(f, isIn: name)
        }
    }

    /// Moves a folder (with all in it) in front of a row (nil: to the end).
    public mutating func moveFolder(_ name: String, before row: PolicyListRow?) {
        let rows = treeSequence()
        guard let from = rows.firstIndex(of: .folder(name)) else { return }
        moveRow(in: rows, from: from, to: row.flatMap { rows.firstIndex(of: $0) } ?? rows.count)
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
