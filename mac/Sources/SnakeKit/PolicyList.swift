import Foundation

/// One row of the policy list as shown: a folder's header or a policy.
/// The list is flat, so one drag can move a policy past a folder or a
/// whole folder past other rows.
public enum PolicyListRow: Hashable, Sendable {
    case folder(String)
    case policy(Int)
}

extension ClientConfig {
    /// The rows in list order: each folder's header comes before its
    /// policies (left out while the folder is closed); empty folders come
    /// last.
    public func policyRows(closed: Set<String> = []) -> [PolicyListRow] {
        var rows: [PolicyListRow] = []
        var seen = Set<String>()
        for p in policies {
            if let f = p.folder, !f.isEmpty {
                if !seen.contains(f) {
                    seen.insert(f)
                    rows.append(.folder(f))
                }
                if !closed.contains(f) { rows.append(.policy(p.id)) }
            } else {
                rows.append(.policy(p.id))
            }
        }
        for f in folders where !seen.contains(f.name) {
            seen.insert(f.name)
            rows.append(.folder(f.name))
        }
        return rows
    }

    /// Moves the row at `from` so it lands in the gap in front of the row
    /// at `to` (`to == rows.count`: at the end), as a list drag reports it.
    ///
    /// A policy dropped in front of a policy in a folder joins that
    /// folder; dropped anywhere else (in front of a folder's header, a
    /// policy in no folder, or at the very end) it is in no folder. One
    /// exception keeps a folder's last place reachable: a policy of a
    /// folder dropped right after that folder's last policy stays in it,
    /// unless that is the end of the list (else a folder at the bottom
    /// could not be left).
    ///
    /// A folder's header moves the whole folder; folders do not nest, so
    /// a folder dropped inside another one goes in front of it.
    public mutating func moveRow(in rows: [PolicyListRow], from: Int, to: Int) {
        guard rows.indices.contains(from), (0...rows.count).contains(to), to != from else { return }
        let below: PolicyListRow? = to < rows.count ? rows[to] : nil
        // The row above the gap, not counting the dragged row itself (a
        // drop just under itself can still change its folder: the last
        // policy of a folder at the bottom, dropped at the end).
        let aboveAt = to - 1 == from ? from - 1 : to - 1
        let above: PolicyListRow? = aboveAt >= 0 ? rows[aboveAt] : nil
        func folder(of id: Int) -> String? {
            policies.first { $0.id == id }?.folder.flatMap { $0.isEmpty ? nil : $0 }
        }

        switch rows[from] {
        case .policy(let id):
            let own = folder(of: id)
            if case .policy(let b)? = below, let f = folder(of: b) {
                movePolicy(id, folder: f, before: b)
            } else if below != nil, case .policy(let a)? = above, let f = own, folder(of: a) == f {
                // Last in its own folder.
                movePolicy(id, folder: f, after: a)
            } else if case .policy(let b)? = below {
                movePolicy(id, folder: nil, before: b)
            } else if case .folder(let g)? = below, let b = policies.first(where: { $0.folder == g && $0.id != id })?.id {
                movePolicy(id, folder: nil, before: b)
            } else if case .folder(let g)? = below, own == g {
                // The folder's only policy, above its own header: it
                // leaves the folder where it is.
                movePolicy(id, folder: nil, before: policies.firstIndex { $0.id == id }.flatMap {
                    $0 + 1 < policies.count ? policies[$0 + 1].id : nil
                })
            } else {
                // At the end, or in front of an empty folder (they come last).
                movePolicy(id, folder: nil)
            }
        case .folder(let name):
            var target: PolicyListRow? = below
            if case .policy(let b)? = below, let g = folder(of: b) {
                if g == name { return }
                target = .folder(g)
            }
            moveFolder(name, before: target)
        }
    }

    /// Moves a folder's policies, together, in front of a row (nil: to
    /// the end). Empty folders keep their place among the folders.
    public mutating func moveFolder(_ name: String, before row: PolicyListRow?) {
        let block = policies.filter { $0.folder == name }
        var rest = policies.filter { $0.folder != name }
        var at = rest.count
        switch row {
        case .policy(let b)?:
            if let i = rest.firstIndex(where: { $0.id == b }) { at = i }
        case .folder(let g)?:
            if let i = rest.firstIndex(where: { $0.folder == g }) { at = i }
            // Among the folders too (that order is what empty ones show in).
            if let from = folders.firstIndex(where: { $0.name == name }) {
                let f = folders.remove(at: from)
                let to = folders.firstIndex { $0.name == g } ?? folders.count
                folders.insert(f, at: to)
            }
        case nil:
            break
        }
        rest.insert(contentsOf: block, at: at)
        policies = rest
    }
}
