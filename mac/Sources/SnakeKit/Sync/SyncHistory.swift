import Foundation

/// Says of each part of a document which change gave it its value, or took it
/// out of a thing that is still there, and which changes the document knows of.
/// By it iCloud and a home device can be joined by any device: a policy that only
/// one of the two has was taken out in the other if that one knows of its change,
/// and is new if not.
///
/// This device only writes it down. snake-core has the same in Go, and joins the
/// two by it (shared/policysync/history.go): a change here belongs there too.
struct SyncHistory: Equatable, Sendable {
    /// One round of one writer. No writer uses a number twice, or a part would be
    /// known where it never was, and so be taken out.
    struct Change: Hashable, Sendable {
        var by: String, n: Int
    }

    /// The names of a part: its kind, its key, and its unit.
    typealias Part = [String]

    /// Of each writer the highest number that the document knows of.
    var seen: [String: Int] = [:]
    /// Of the home device's document, which this device never writes: which line
    /// of versions it is from, and which link wrote it.
    var line, by: String?
    /// What most parts of a thing have is there once, by the unit "".
    private(set) var at: [Part: Change] = [:]
    /// The parts that were taken out of what is still there.
    private(set) var gone: [Part: Change] = [:]

    /// The next change of the writer; the histories are all that it may have
    /// written in.
    static func next(_ by: String, _ all: SyncHistory?...) -> Change {
        Change(by: by, n: (all.compactMap { $0?.seen[by] }.max() ?? 0) + 1)
    }

    func change(of p: Part) -> Change? { at[p] ?? at[Self.thing(p) + [""]] }

    /// The policy, or whatever else, that the part is of.
    private static func thing(_ p: Part) -> Part { Array(p.prefix(2)) }

    /// The history of `doc`, all of it new.
    init(_ doc: SyncDoc, new c: Change) { self.init(doc, by: c, from: nil) }

    /// The history of `doc`, which came from another document by the change `c`.
    init(_ doc: SyncDoc, by c: Change, from old: SyncDoc) { self.init(doc, by: c, from: Optional(old)) }

    private init(_ doc: SyncDoc, by c: Change, from old: SyncDoc?) {
        let was = old?.history, had = old?.parts ?? [:], now = doc.parts
        if let was { (seen, line, by) = (was.seen, was.line, was.by) }
        var all: [Part: Change] = [:]
        for (p, v) in now {
            if let o = had[p], Self.isSame(p, o, v), let known = was?.change(of: p) {
                all[p] = known
            } else {
                all[p] = c
                seen[c.by] = c.n
            }
        }
        at = Self.compact(all)
        let things = Set(now.keys.map(Self.thing))
        for p in had.keys where now[p] == nil {
            seen[c.by] = c.n
            if things.contains(Self.thing(p)), !Self.isSet(p) { gone[p] = c }
        }
        for (p, change) in was?.gone ?? [:] where now[p] == nil && things.contains(Self.thing(p)) && had[p] == nil { gone[p] = change }
    }

    /// Of an order only what both have counts: the rest came or went.
    private static func isSame(_ p: Part, _ a: SyncValue, _ b: SyncValue) -> Bool {
        guard p.first == "order" else { return a == b }
        let x = a.strings, y = b.strings, inX = Set(x), inY = Set(y)
        return x.filter(inY.contains) == y.filter(inX.contains)
    }

    /// The part is an entry of a set. One that is not in it was never there, or
    /// is out by the thing's other word.
    private static func isSet(_ p: Part) -> Bool { p.count == 4 && SyncDoc.sets[p[0]]?.contains(p[2]) == true }

    private static func compact(_ all: [Part: Change]) -> [Part: Change] {
        var out: [Part: Change] = [:]
        for (thing, parts) in Dictionary(grouping: all.keys, by: thing) {
            if parts == [thing] {
                out[thing] = all[thing]
                continue
            }
            var count: [Change: Int] = [:], most: Change?
            for p in parts.sorted(by: isBefore) {
                let c = all[p]!
                count[c, default: 0] += 1
                if count[c]! > most.map({ count[$0]! }) ?? 0 { most = c }
            }
            out[thing + [""]] = most
            for p in parts where all[p] != most { out[p] = all[p] }
        }
        return out
    }

    /// By their bytes, as snake-core has them.
    private static func isBefore(_ a: Part, _ b: Part) -> Bool {
        a.joined(separator: "\u{1f}").utf8.lexicographicallyPrecedes(b.joined(separator: "\u{1f}").utf8)
    }
}

extension SyncHistory: Codable {
    enum CodingKeys: String, CodingKey { case writers, seen, line, by, at, gone }

    /// The writers have numbers, and each part is where its names lead.
    func encode(to encoder: Encoder) throws {
        let writers = seen.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        let number = Dictionary(uniqueKeysWithValues: writers.enumerated().map { ($1, $0) })
        func tree(_ all: [Part: Change]) -> SyncFields {
            var out: SyncFields = [:]
            for (p, c) in all { out.put(.string("\(number[c.by] ?? 0).\(c.n)"), at: p[...]) }
            return out
        }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(writers, forKey: .writers)
        try c.encode(writers.map { seen[$0]! }, forKey: .seen)
        try c.encodeIfPresent(line, forKey: .line)
        try c.encodeIfPresent(by, forKey: .by)
        try c.encode(tree(at), forKey: .at)
        if !gone.isEmpty { try c.encode(tree(gone), forKey: .gone) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let writers = try c.decode([String].self, forKey: .writers), counts = try c.decode([Int].self, forKey: .seen)
        guard writers.count == counts.count, Set(writers).count == writers.count, counts.allSatisfy({ (1...SyncDoc.mostCounted).contains($0) }) else { throw SyncError.unreadable }
        seen = Dictionary(uniqueKeysWithValues: zip(writers, counts))
        line = try c.decodeIfPresent(String.self, forKey: .line)
        by = try c.decodeIfPresent(String.self, forKey: .by)
        func read(_ fields: SyncFields, _ names: Part = [], into all: inout [Part: Change]) throws {
            for (k, v) in fields {
                if let inside = v.fields {
                    try read(inside, names + [k], into: &all)
                    continue
                }
                let word = (v.string ?? "").split(separator: ".", omittingEmptySubsequences: false)
                guard word.count == 2, let i = Int(word[0]), let n = Int(word[1]), writers.indices.contains(i), (1...counts[i]).contains(n) else { throw SyncError.unreadable }
                all[names + [k]] = Change(by: writers[i], n: n)
            }
        }
        try read(c.decode(SyncFields.self, forKey: .at), into: &at)
        try read(c.decodeIfPresent(SyncFields.self, forKey: .gone) ?? [:], into: &gone)
        // Only what is in a thing.
        let kinds = Set(SyncDoc.kinds.map(\.name) + ["global", "dns"])
        guard gone.keys.allSatisfy({ $0.count > 2 && kinds.contains($0[0]) }) else { throw SyncError.unreadable }
    }
}

private extension SyncFields {
    mutating func put(_ v: SyncValue, at names: ArraySlice<String>) {
        guard let first = names.first else { return }
        guard names.count > 1 else {
            self[first] = v
            return
        }
        var inside = self[first]?.fields ?? [:]
        inside.put(v, at: names.dropFirst())
        self[first] = .object(inside)
    }
}

extension SyncDoc {
    fileprivate static var kinds: [(name: String, list: KeyPath<SyncDoc, [SyncFields]>, key: String)] {
        [("policies", \.policies, "uid"), ("profiles", \.profiles, "uid"), ("folders", \.folders, "name"), ("lists", \.lists, "name"),
         ("mitm_lists", \.mitmLists, "name"), ("extensions", \.extensions, "name"), ("exits", \.exits, "uid")]
    }

    /// The fields that are sets: each entry is a part.
    fileprivate static let sets: [String: Set<String>] = ["profiles": ["policies", "routers"], "exits": [OwnTunnels.field]]

    /// All values in it that change on their own.
    fileprivate var parts: [SyncHistory.Part: SyncValue] {
        var out: [SyncHistory.Part: SyncValue] = [:]
        func add(_ f: SyncFields, _ names: SyncHistory.Part, sets: Set<String> = []) {
            for (u, v) in SyncUnits(f).parts {
                if sets.contains(u) {
                    for x in v.strings { out[names + [u, x]] = .bool(true) }
                } else if let group = ["at_routers", "exits"].first(where: { u.hasPrefix($0 + "/") }) {
                    out[names + [group, String(u.dropFirst(group.count + 1))]] = v
                } else {
                    out[names + [u]] = v
                }
            }
        }
        for k in Self.kinds {
            let all = self[keyPath: k.list]
            for f in all { add(f, [k.name, f.text(k.key) ?? ""], sets: Self.sets[k.name] ?? []) }
            if !all.isEmpty { out[["order", k.name]] = .array(all.map { .string($0.text(k.key) ?? "") }) }
        }
        add(global, ["global", ""])
        add(dns ?? [:], ["dns", ""])
        if let defaultProfile, !defaultProfile.isEmpty { out[["default_profile"]] = .string(defaultProfile) }
        for (ref, t) in tunnels { out[["tunnels", ref]] = .object(["name": .string(t.name), "type": .string(t.type)]) }
        return out
    }
}

extension SyncState {
    /// The history of the document that goes in the place of `cloud`, and how far
    /// this device has counted with it.
    /// - Parameter last: what the last round left there.
    func history(of doc: SyncDoc, over cloud: SyncDoc?, last: SyncDoc?, newID: () -> String) -> (SyncHistory, counted: Int) {
        // The count of a device begins again in another document, so it is another
        // writer there.
        var by = "\(device ?? "")@\(doc.id ?? "")"
        var was = cloud
        if cloud == nil || doc.id != cloud?.id {
            was = nil
        } else if let there = cloud, there.history == nil {
            // An app that knows no history wrote it. It does not say how far this
            // device had counted.
            by = newID()
            if let last, last.history != nil, last.id == there.id, last.count ?? 0 <= there.count ?? 0 {
                was?.history = SyncHistory(there, by: .init(by: by, n: 1), from: last)
            } else {
                was?.history = SyncHistory(there, new: .init(by: newID(), n: 1))
            }
        }
        var c = SyncHistory.next(by, was?.history, last?.history)
        c.n = max(c.n, (counted ?? 0) + 1)
        return (was.map { SyncHistory(doc, by: c, from: $0) } ?? SyncHistory(doc, new: .init(by: newID(), n: 1)), c.n)
    }
}
