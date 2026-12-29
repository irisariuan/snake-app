import Foundation

/// The rules in a policy's lines for sites: one that has several lines (if:,
/// route:, drop: with an expression) is one text with "\n" between them. This
/// is match.Group of snake-core, step by step: the marks in `RulesHere` are
/// such texts, and the helper compares them. Tests/Fixtures/rule-lines.json
/// holds what both make of the same lines.
enum RuleLines {
    static func grouped(_ lines: [String]) -> [String] {
        var out: [String] = []
        out.reserveCapacity(lines.count)
        var i = 0
        while i < lines.count {
            let first = withoutComment(lines[i])
            let route = isRoute(first)
            guard route || isDropExpression(first) else {
                out.append(lines[i])
                i += 1
                continue
            }
            var parts = [lines[i]], depth = 0, last = Bytes()
            func see(_ entry: String) {
                for l in entry.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false) {
                    last = part(String(decoding: l, as: UTF8.self))
                    depth += scan(last).depth
                }
            }
            see(lines[i])
            while i + 1 < lines.count {
                let next = part(lines[i + 1])
                let goesOn = next.isEmpty ? depth > 0
                    : depth > 0 || route && (last.last == UInt8(ascii: ";") || next.first == UInt8(ascii: ";") || startsBranch(next))
                guard goesOn else { break }
                i += 1
                see(lines[i])
                parts.append(lines[i])
            }
            out.append(parts.joined(separator: "\n"))
            i += 1
        }
        return out
    }

    static func lines(_ rules: [String]) -> [String] {
        rules.flatMap { $0.contains("\n") ? $0.components(separatedBy: "\n") : [$0] }
    }

    private typealias Bytes = [UInt8]

    private static func trimmed(_ s: String) -> Bytes {
        let u = s.unicodeScalars
        guard let a = u.firstIndex(where: { !$0.properties.isWhitespace }), let b = u.lastIndex(where: { !$0.properties.isWhitespace }) else { return [] }
        return Bytes(String(u[a...b]).utf8)
    }

    private static func trimmed(_ b: ArraySlice<UInt8>) -> Bytes { trimmed(String(decoding: b, as: UTF8.self)) }

    private static func has(_ b: some Collection<UInt8>, prefix: String) -> Bool {
        let p = prefix.utf8
        guard b.count >= p.count else { return false }
        for (c, want) in zip(b, p) {
            let isUpper: Bool = c >= 65 && c <= 90
            if (isUpper ? c + 32 : c) != want { return false }
        }
        return true
    }

    private static func isRoute(_ b: Bytes) -> Bool {
        b.count > 3 && has(b, prefix: "if:") || b.count > 5 && (has(b, prefix: "route:") || has(b, prefix: "route["))
    }

    private static func isDropExpression(_ b: Bytes) -> Bool {
        let neg = b.first == UInt8(ascii: "!")
        let raw = neg ? b.dropFirst() : b[...]
        let comment = neg && (raw.first == UInt8(ascii: " ") || raw.first == UInt8(ascii: "\t"))
        let s = trimmed(raw)
        guard s.count > 4, has(s, prefix: "drop") else { return false }
        var rest = s.dropFirst(4)
        if rest.first == UInt8(ascii: "[") {
            guard let end = rest.indices.first(where: { rest[$0] == UInt8(ascii: "]") && $0 + 1 < rest.endIndex && rest[$0 + 1] == UInt8(ascii: ":") }) else { return false }
            rest = rest[(end + 2)...]
        } else if rest.first == UInt8(ascii: ":") {
            rest = rest.dropFirst()
        } else {
            return false
        }
        let r = trimmed(rest)
        return has(r, prefix: "and:") || has(r, prefix: "or:") || has(r, prefix: "not:") || !comment && r.first == UInt8(ascii: "(")
    }

    private static func startsBranch(_ b: Bytes) -> Bool { has(b, prefix: "then:") || has(b, prefix: "else:") || has(b, prefix: "finally:") }

    private static func withoutComment(_ line: String) -> Bytes {
        let s = trimmed(line)
        if s.first == UInt8(ascii: "#") { return [] }
        let t = s.first == UInt8(ascii: "!") ? s.dropFirst() : s[...]
        // A regular expression can have a # in it.
        guard t.first != UInt8(ascii: "/"), !t.starts(with: "re:".utf8) else { return s }
        guard s.count > 1, let i = s.indices.dropLast().first(where: { s[$0] == UInt8(ascii: " ") && s[$0 + 1] == UInt8(ascii: "#") }) else { return s }
        return trimmed(s[..<i])
    }

    /// A line of such a rule, without its comment.
    private static func part(_ line: String) -> Bytes {
        let s = trimmed(line)
        if s.first == UInt8(ascii: "#") { return [] }
        let at = scan(s)
        return at.open ? withoutComment(line) : trimmed(s[..<at.end])
    }

    /// The parentheses it opens less those it closes, outside regular
    /// expressions, where its comment begins, and whether an expression is
    /// left open.
    private static func scan(_ b: Bytes) -> (depth: Int, end: Int, open: Bool) {
        var depth = 0, open = false, previous: UInt8 = 0, word = 0, colon = false, k = 0
        while k < b.count {
            let c = b[k]
            if open {
                if c == UInt8(ascii: "\\") { k += 1 } else if c == UInt8(ascii: "/") { open = false }
            } else {
                switch c {
                case UInt8(ascii: "/") where previous == 0 || previous == UInt8(ascii: "(") || previous == UInt8(ascii: ",") || previous == UInt8(ascii: ":") && colon:
                    open = true
                case UInt8(ascii: "#") where k == 0 || b[k - 1] == UInt8(ascii: " "): return (depth, k, false)
                case UInt8(ascii: "("): depth += 1
                case UInt8(ascii: ")"): depth -= 1
                case UInt8(ascii: ":"):
                    let w = b[word..<k]
                    colon = w.last == UInt8(ascii: "]") || ["not", "if", "route", "drop"].contains { w.count == $0.utf8.count && has(w, prefix: $0) }
                default: break
                }
            }
            if c != UInt8(ascii: " "), c != UInt8(ascii: "\t") { previous = c }
            if "(),;: \t".utf8.contains(c) { word = k + 1 }
            k += 1
        }
        return (depth, b.count, open)
    }
}
