import Foundation

// From version 2.2 of the rules on the text of a policy names its rule lists, each on a
// line such as use list "Work". Policy.lists has the same names then: the helper makes it
// from the text. What is a name, a note or only a text is told apart here as snake-hiss
// (lex.go) does it; Fixtures/list-uses.json has its answers.

/// A line in a text that brings in a rule list.
struct ListUse: Equatable, Sendable {
    var name: String
    /// All of it, and the name with its quotation marks: bytes of the text in UTF-8.
    var all: Range<Int>, at: Range<Int>
}

extension Hiss {
    /// Version 2.2 or a later one, as config.IsNewer22 of the core.
    public static func isNewer22(text: String) -> Bool {
        let w = words(head(of: text))
        return isNewer(text: text) && w.count > 1 && w[1] != "2.1" && w[1] != "2"
    }
    public static func isNewer22(_ lines: [String]) -> Bool { lines.first { !bare($0).isEmpty }.map { isNewer22(text: $0) } ?? false }

    /// The rule lists that rules name, each once. nil: they are from before version 2.2,
    /// where Policy.lists says it.
    public static func usedLists(_ lines: [String]) -> [String]? {
        guard isNewer22(lines) else { return nil }
        var out: [String] = []
        for u in listUses(lines.joined(separator: "\n")) where !out.contains(u.name) { out.append(u.name) }
        return out
    }

    /// Rules that name their lists with other names for them.
    static func renamingLists(_ lines: [String], _ to: [String: String]) -> [String] {
        guard isNewer22(lines) else { return lines }
        let text = lines.joined(separator: "\n"), uses = listUses(text)
        guard uses.contains(where: { to[$0.name] != nil && to[$0.name] != $0.name }) else { return lines }
        var bytes = Array(text.utf8)
        for u in uses.reversed() {
            if let name = to[u.name] { bytes.replaceSubrange(u.at, with: inQuotes(name).utf8) }
        }
        return String(decoding: bytes, as: UTF8.self).components(separatedBy: "\n")
    }

    /// A text in version 2.2 that names these rule lists: new ones stand at its end, for all
    /// that the policy is for, and the lines of those that it has stay where they are.
    public static func naming(_ lists: [String], in text: String) -> String {
        let uses = listUses(text)
        var bytes = Array(text.utf8)
        for u in uses.reversed() where !lists.contains(u.name) {
            let start = bytes[..<u.all.lowerBound].lastIndex(of: 10).map { $0 + 1 } ?? 0
            let end = bytes[u.all.upperBound...].firstIndex(of: 10) ?? bytes.count
            let before = String(decoding: bytes[start..<u.all.lowerBound], as: UTF8.self)
            let after = String(decoding: bytes[u.all.upperBound..<end], as: UTF8.self)
            if bare(before).isEmpty, bare(after).isEmpty || bare(after).hasPrefix("#") {
                bytes.removeSubrange(start..<min(end + 1, bytes.count))
            } else {
                bytes.removeSubrange(u.all)
            }
        }
        let new = lists.filter { n in !uses.contains { $0.name == n } }.map { "use list " + inQuotes($0) }
        let left = String(decoding: bytes, as: UTF8.self)
        guard !new.isEmpty else { return left }
        var lines = inBlock(left.components(separatedBy: "\n"))
        while lines.last.map({ bare($0).isEmpty }) == true { lines.removeLast() }
        return (lines + new).joined(separator: "\n") + "\n"
    }

    /// Rules whose place a line of its own says, with a block for that: only so can others
    /// stand below them.
    static func inBlock(_ lines: [String]) -> [String] {
        guard let at = lines.firstIndex(where: isPlaceLine) else { return lines }
        var rest = Array(lines[(at + 1)...])
        while rest.last.map({ bare($0).isEmpty }) == true { rest.removeLast() }
        return lines[..<at] + [words(lines[at].components(separatedBy: "#")[0]).joined(separator: " ") + " {"] + rest + ["}"]
    }

    /// A name as rules write it (quote in explain.go).
    static func inQuotes(_ s: String) -> String {
        if !s.contains(where: { "'\n\r\t".contains($0) }), s.contains(where: { "\"\\$".contains($0) }) { return "'" + s + "'" }
        var out = "\""
        for c in s.unicodeScalars {
            switch c {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "$": out += "\\$"
            default: out.unicodeScalars.append(c)
            }
        }
        return out + "\""
    }

    /// The lines of a text that bring in rule lists, also of one with mistakes.
    static func listUses(_ text: String) -> [ListUse] {
        guard text.contains("list") else { return [] }
        let version = words(head(of: text))
        if version.first == "@rules", version.count > 1, version[1] == "2" || version[1] == "2.1" { return [] }
        let s = Array(text.utf8)
        var out: [ListUse] = []
        // The last two parts, and whether the last one is a sign.
        var words: [(text: ArraySlice<UInt8>, from: Int)] = [], end = -1, isSign = false
        let use = Array("use".utf8), list = Array("list".utf8)
        func lineEnd(_ i: Int) -> Int { s[i...].firstIndex(of: 10) ?? s.count }
        func space(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 13 }
        var i = s.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        while i < s.count {
            let c = s[i], glued = end == i
            switch c {
            case _ where space(c): i += 1
            case 10:
                i += 1
                words = []
            case UInt8(ascii: "#") where i == 0 || space(s[i - 1]) || s[i - 1] == 10 || !glued || isSign:
                i = lineEnd(i)
            case UInt8(ascii: "\""), UInt8(ascii: "'"):
                if let (name, to) = string(s, i) {
                    if words.count == 2, words[0].text.elementsEqual(use), words[1].text.elementsEqual(list) {
                        out.append(ListUse(name: name, all: words[0].from..<to, at: i..<to))
                    }
                    i = to
                } else {
                    i = lineEnd(i)
                }
                (words, end, isSign) = ([], i, false)
            case UInt8(ascii: "/") where !(glued && s[i - 1] == UInt8(ascii: ")")):
                i = pattern(s, i) ?? lineEnd(i)
                (words, end, isSign) = ([], i, false)
            default:
                if let n = sign(s, i) {
                    i += n
                    (words, end, isSign) = ([], i, true)
                } else {
                    let to = word(s, i)
                    words = words.suffix(1) + [(s[i..<to], i)]
                    i = to
                    (end, isSign) = (i, false)
                }
            }
        }
        return out
    }

    /// A text in quotation marks at i: what it says and its end. nil: it is none.
    private static func string(_ s: [UInt8], _ i: Int) -> (String, Int)? {
        if s[i] == UInt8(ascii: "'") {
            guard let to = s[(i + 1)...].firstIndex(where: { $0 == s[i] || $0 == 10 }), s[to] == s[i] else { return nil }
            return (String(decoding: s[(i + 1)..<to], as: UTF8.self), to + 1)
        }
        var out: [UInt8] = [], i = i + 1
        while i < s.count, s[i] != 10 {
            switch s[i] {
            case UInt8(ascii: "\""): return (String(decoding: out, as: UTF8.self), i + 1)
            case UInt8(ascii: "$"):
                guard isName(s, i + 1) || i + 1 >= s.count || !isLetter(s[i + 1]) && s[i + 1] != UInt8(ascii: "{") else { return nil }
                out.append(s[i])
            case UInt8(ascii: "\\"):
                i += 1
                guard i < s.count else { return nil }
                switch s[i] {
                case UInt8(ascii: "n"): out.append(10)
                case UInt8(ascii: "r"): out.append(13)
                case UInt8(ascii: "t"): out.append(9)
                case UInt8(ascii: "$"), UInt8(ascii: "\\"), UInt8(ascii: "\""), UInt8(ascii: "'"): out.append(s[i])
                default: return nil
                }
            default: out.append(s[i])
            }
            i += 1
        }
        return nil
    }

    private static func isLetter(_ c: UInt8) -> Bool { (65...90).contains(c) || (97...122).contains(c) }

    /// name or {name} at i, behind a $.
    private static func isName(_ s: [UInt8], _ i: Int) -> Bool {
        guard i < s.count else { return false }
        if (97...122).contains(s[i]) { return true }
        guard s[i] == UInt8(ascii: "{"), i + 1 < s.count, (97...122).contains(s[i + 1]) else { return false }
        let end = s[(i + 1)...].firstIndex { !((97...122).contains($0) || (48...57).contains($0) || $0 == 95) }
        return end.map { s[$0] == UInt8(ascii: "}") } ?? false
    }

    /// The end of a regular expression at i. nil: it is none.
    private static func pattern(_ s: [UInt8], _ from: Int) -> Int? {
        var i = from + 1, inClass = false
        while i < s.count, s[i] != 10 {
            switch s[i] {
            case UInt8(ascii: "\\"): i += 1
            case UInt8(ascii: "["): inClass = true
            case UInt8(ascii: "]"): inClass = false
            case UInt8(ascii: "/") where !inClass:
                i += 1
                if i < s.count, s[i] == UInt8(ascii: "i") { i += 1 }
                return i == s.count || " \t\r\n(),|".utf8.contains(s[i]) ? i : nil
            default: break
            }
            i += 1
        }
        return nil
    }

    private static let signs = ["->", "=>", "<>", "==", "!=", "<=", ">=", "<", ">", "(", ")", "{", "}", ",", "|", "!", "=", "[", "]"].map { Array($0.utf8) }

    /// How long the sign at i is. nil: a word begins there.
    private static func sign(_ s: [UInt8], _ i: Int) -> Int? {
        guard let p = signs.first(where: { s[i...].starts(with: $0) }) else { return nil }
        if p == [UInt8(ascii: "=")], i + 1 < s.count, !" \t\r\n".utf8.contains(s[i + 1]), i == 0 || " \t\r\n(|!".utf8.contains(s[i - 1]) { return nil }
        return p.count
    }

    /// The end of the word at start.
    private static func word(_ s: [UInt8], _ start: Int) -> Int {
        func closing(_ i: Int) -> Int { s[i...].firstIndex { $0 == UInt8(ascii: "}") || $0 == 10 } ?? s.count }
        var i = start + 1
        while i < s.count {
            let c = s[i]
            if " \t\r\n(),|\"'<>![]".utf8.contains(c) || c == UInt8(ascii: "=") { return i }
            if c == UInt8(ascii: "-"), i + 1 < s.count, s[i + 1] == UInt8(ascii: ">") { return i }
            if c == UInt8(ascii: "$"), i + 1 < s.count, s[i + 1] == UInt8(ascii: "{") {
                i = closing(i)
                if i == s.count { return i }
            } else if c == UInt8(ascii: "{") || c == UInt8(ascii: "}") {
                guard s[start] == UInt8(ascii: "$"), i == start + 1 else { return i }
                i = closing(i)
                if i == s.count { return i }
            }
            i += 1
        }
        return i
    }
}

extension Policy {
    /// Its rule lists are those that its text names, if it names them.
    public mutating func readLists() {
        if let used = Hiss.usedLists(domains) { lists = used }
    }
    /// The same while the text is being typed.
    public mutating func readLists(in text: String) {
        if let used = Hiss.usedLists([text]), used != lists { lists = used }
    }

    /// A rule list switched on or off in the editor, which has this text: from version 2.2 on
    /// that is a line in it.
    public mutating func use(list: String, _ on: Bool, in text: inout String) {
        lists.removeAll { $0 == list }
        if on { lists.append(list) }
        guard Hiss.isNewer22(text: text) else { return }
        // Those that it names already, without one that is gone.
        let named = Hiss.usedLists([text]) ?? []
        lists = on ? named.filter { $0 != list } + [list] : named.filter { $0 != list }
        text = Hiss.naming(lists, in: text)
        readLists(in: text)
    }

    /// Gives rule lists other names, by those that they have.
    mutating func renameLists(_ to: [String: String]) {
        domains = Hiss.renamingLists(domains, to)
        lists = lists.map { to[$0] ?? $0 }
    }
}
