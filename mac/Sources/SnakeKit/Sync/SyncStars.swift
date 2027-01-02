import Foundation

// "*" and "**" in the MITM rules of a document. Once both meant every site;
// since format 10 "*" alone on a line is the sites in the policy's own rules, and
// "**" behind a command opens every site. An app from before would open more
// sites than such a rule says, so the format tells it to stop. In a document of
// format 9 or lower all are from before. As snake-hiss sitelist/star.go and
// snake-core shared/policysync/stars.go.

enum Stars {
    private static let verb = try! NSRegularExpression(pattern: #"^[ \t\r]*(?:drop|record|replace|remove|append|header|rewrite|slow|extension|fake)\s*[:\[]"#, options: .caseInsensitive)
    private static let lone = try! NSRegularExpression(pattern: #"^(\s*)\*(\s*|\s+#.*)$"#)
    private static let site = try! NSRegularExpression(pattern: #"^(\s*(?:https?://)?\s*)\*\*(\s*(?:[/?#;].*)?|\s+#.*)$"#, options: .caseInsensitive)

    /// A line from before as it is written now. Others stay the same.
    static func upgraded(_ line: String) -> String {
        guard line.contains("*") else { return line }
        let all = NSRange(line.startIndex..., in: line)
        if lone.firstMatch(in: line, range: all) != nil {
            return lone.stringByReplacingMatches(in: line, range: all, withTemplate: "$1**$2")
        }
        guard let head = verb.firstMatch(in: line, range: all)?.range, let at = siteStart(Array(line.utf16), from: head.location + head.length) else { return line }
        return site.stringByReplacingMatches(in: line, range: NSRange(location: at, length: all.length - at), withTemplate: "$1*$2")
    }

    /// Where the site begins of a line whose command and its ":" or "[" end at
    /// from; nil: the options do not end. As Parts.brackets in action.go.
    private static func siteStart(_ s: [UInt16], from: Int) -> Int? {
        func byte(_ c: Unicode.Scalar) -> UInt16 { UInt16(c.value) }
        guard s[from - 1] == byte("[") else { return from }
        func skipSpaces(_ i: Int) -> Int { s[i...].firstIndex { $0 != byte(" ") && $0 != byte("\t") } ?? s.count }
        var i = from, depth = 0, isValue = false
        while i < s.count {
            switch s[i] {
            case byte("\\"): i += 1
            case byte("="):
                let q = skipSpaces(i + 1)
                if !isValue, depth == 0, q < s.count, s[q] == byte("\"") || s[q] == byte("'") {
                    i = q + 1
                    while i < s.count, s[i] != s[q] { i += s[i] == byte("\\") ? 2 : 1 }
                }
                isValue = true
            case byte("["): depth += 1
            case byte(";"): if depth == 0 { isValue = false }
            case byte("]"):
                depth -= 1
                if depth < 0 {
                    let colon = skipSpaces(i + 1)
                    return colon < s.count && s[colon] == byte(":") ? colon + 1 : nil
                }
            default: break
            }
            i += 1
        }
        return nil
    }

    static func isLone(_ line: String) -> Bool { lone.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil }

    /// An app from before reads it as something else.
    static func isNew(_ line: String) -> Bool { upgraded(line) != line }
}

extension SyncFields {
    fileprivate func hasNewStars(_ key: String) -> Bool { texts(key).contains(where: Stars.isNew) }

    fileprivate mutating func upgradeStars(_ key: String) {
        if hasNewStars(key) { set(key, texts(key).map(Stars.upgraded)) }
    }
}

extension SyncDoc {
    static let starsFormat = 10
    static let newerFormat = 11
    static let namedListsFormat = 12

    /// A policy or rule list is in version 2.1 or later, as Doc.newer of snake-core
    /// shared/policysync.
    var hasNewer: Bool { (policies + lists).contains { f in ["domains", "mitm"].contains { Hiss.isNewer(f.texts($0)) } } }
    var hasNewer22: Bool { (policies + lists).contains { f in ["domains", "mitm"].contains { Hiss.isNewer22(f.texts($0)) } } }

    var hasNewStars: Bool { policies.contains { $0.hasNewStars("mitm") } || mitmLists.contains { $0.hasNewStars("lines") } }

    var withStarsUpgraded: SyncDoc {
        guard format <= Self.exitsFormat, hasNewStars else { return self }
        var d = self
        for i in d.policies.indices { d.policies[i].upgradeStars("mitm") }
        for i in d.mitmLists.indices { d.mitmLists[i].upgradeStars("lines") }
        return d
    }
}

extension SyncState {
    /// The same for what the devices shared last, or it would look as if the
    /// person had changed these rules here.
    mutating func upgradeStars() {
        held = held?.mapValues {
            guard $0.stars != true else { return $0 }
            var h = HeldPolicy(doc: $0.doc, local: $0.local)
            h.doc.upgradeStars("mitm")
            h.local.upgradeStars("mitm")
            return h
        }
        guard let old = base, old.format <= SyncDoc.exitsFormat else { return }
        for p in old.policies where p.hasNewStars("mitm") {
            if let i = local.policies.firstIndex(where: { $0.text("uid") == p.text("uid") }) { local.policies[i].upgradeStars("mitm") }
        }
        for l in old.mitmLists where l.hasNewStars("lines") {
            if let i = local.mitmLists.firstIndex(where: { $0.text("name") == l.text("name") }) { local.mitmLists[i].upgradeStars("lines") }
        }
        base = old.withStarsUpgraded
    }
}

extension SyncDoc {
    /// For a document from before exits, which cannot tell an older app that it
    /// reads new stars as something else: a policy or list with them keeps the
    /// lines it has in theirs, and a new one its others, until iCloud's is
    /// written anew with exits.
    func withoutNewStars(_ theirs: SyncDoc) -> SyncDoc {
        var d = self
        func keep(_ list: WritableKeyPath<SyncDoc, [SyncFields]>, _ key: String, _ lines: String) {
            let old = theirs[keyPath: list].byKey(key)
            for i in d[keyPath: list].indices where d[keyPath: list][i].hasNewStars(lines) {
                let had = old[d[keyPath: list][i].text(key) ?? ""]
                if let had { d[keyPath: list][i][lines] = had[lines] } else { d[keyPath: list][i].set(lines, d[keyPath: list][i].texts(lines).filter { !Stars.isNew($0) }) }
            }
        }
        keep(\.policies, "uid", "mitm")
        keep(\.mitmLists, "name", "lines")
        return d
    }
}

extension SyncLocal {
    /// The lines of doc where it does not say what whole says.
    mutating func leaveUnsaid(_ doc: SyncDoc, of whole: SyncDoc) {
        for (said, all) in zip(doc.policies, whole.policies) where said != all {
            if let i = policies.firstIndex(where: { $0.text("uid") == said.text("uid") }) { policies[i]["mitm"] = said["mitm"] }
        }
        for (said, all) in zip(doc.mitmLists, whole.mitmLists) where said != all {
            if let i = mitmLists.firstIndex(where: { $0.text("name") == said.text("name") }) { mitmLists[i]["lines"] = said["lines"] }
        }
    }
}
