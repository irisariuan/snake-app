import Foundation

// The app's words in the reader's language (Chinese, Korean, Japanese).
//
// The code holds the English text; i18n/phrases.py collects it, and the
// translations are in i18n/*.json, one file per language for every Snake
// app. Three ways a text gets there:
//
// - Text("Turn On"), Button("Cancel"), .help("…") and the like: SwiftUI
//   looks a plain literal up by itself (Localizable.strings).
// - tr("Delete the tunnel “\(name)”?"): every other text the app words
//   itself, when it is a String.
// - said(text): text the helper worded (a refusal, how a policy is
//   connected), which arrives in English.
//
// A text without a translation shows in English.

/// A text with values in it, as `tr` takes it. Its key has {0}, {1}, …
/// where the values go: "Delete the tunnel “{0}”?".
public struct Phrase: ExpressibleByStringInterpolation, Sendable {
    public let key: String
    let values: [String]

    public struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var values: [String] = []

        public init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity + interpolationCount * 3)
        }

        public mutating func appendLiteral(_ literal: String) { key += literal }

        public mutating func appendInterpolation<T>(_ value: T) {
            key += "{\(values.count)}"
            values.append(String(describing: value))
        }
    }

    public init(stringLiteral value: String) {
        key = value
        values = []
    }

    public init(stringInterpolation: StringInterpolation) {
        key = stringInterpolation.key
        values = stringInterpolation.values
    }
}

/// The app's own text in the reader's language.
public func tr(_ phrase: Phrase) -> String { Phrasebook.current.text(phrase) }

/// The helper's text in the reader's language.
public func said(_ text: String) -> String { Phrasebook.current.said(text) }

/// The translations of one language.
public final class Phrasebook: @unchecked Sendable {
    /// phrases.json as i18n/phrases.py writes it.
    struct File: Decodable {
        /// The texts of the app's own code.
        var app: [String: String]
        /// The texts of the helper (snake-core).
        var core: [String: String]
    }

    /// The language macOS or iOS picked for the app: the bundle answers
    /// with the file of that language's folder, and with none for English.
    static let current: Phrasebook = {
        guard let url = Bundle.main.url(forResource: "phrases", withExtension: "json"),
              let data = try? Data(contentsOf: url), let book = try? Phrasebook(data) else { return Phrasebook() }
        return book
    }()

    private let app: [String: String]
    private let core: [String: String]
    /// The helper's texts with values in them, the most telling first.
    private let patterns: [(parts: [String], text: String)]
    /// What `said` found before: the lists ask for the same few texts again and again.
    private var found: [String: String] = [:]
    private let lock = NSLock()

    init() {
        app = [:]
        core = [:]
        patterns = []
    }

    convenience init(_ data: Data) throws { self.init(try JSONDecoder().decode(File.self, from: data)) }

    init(_ file: File) {
        app = file.app
        core = file.core
        patterns = file.core.compactMap { key, text in
            let parts = Self.parts(key)
            return parts.count > 1 ? (parts, text) : nil
        }.sorted { a, b in
            let (x, y) = (a.parts.joined().count, b.parts.joined().count)
            return x == y ? a.text < b.text : x > y
        }
    }

    func text(_ phrase: Phrase) -> String {
        let text = app[phrase.key] ?? phrase.key
        return phrase.values.isEmpty ? text : Self.fill(text, phrase.values)
    }

    func said(_ text: String) -> String {
        guard !core.isEmpty, !text.isEmpty else { return text }
        lock.lock()
        defer { lock.unlock() }
        if let known = found[text] { return known }
        let words = translated(text, depth: 0)
        if found.count >= 500 { found = [:] }
        found[text] = words
        return words
    }

    /// The helper puts reasons inside reasons ("tunnel “X”: no answer"),
    /// so the values are looked up too; not one in quotes, which is a
    /// name somebody gave.
    private func translated(_ text: String, depth: Int) -> String {
        if let whole = core[text] { return whole }
        guard depth < 4 else { return text }
        if let list = list(text, depth: depth) { return list }
        for p in patterns {
            if let values = Self.match(text, p.parts) {
                let words = values.enumerated().map { i, value in
                    Self.named(p.parts[i], p.parts[i + 1]) ? value : translated(value, depth: depth + 1)
                }
                // "{0}: {1}" fits any text with a colon. When it finds
                // nothing to translate, the text is not the helper's: a
                // name, or one of the app's own that is translated already.
                if words == values, !p.parts.contains(where: { $0.contains(where: \.isLetter) }) { return text }
                return Self.fill(p.text, words)
            }
        }
        return text
    }

    /// "a is not connected; b is still connecting": every reason by itself.
    /// nil when one of them is not the helper's, or there is only one.
    private func list(_ text: String, depth: Int) -> String? {
        let reasons = Self.reasons(text)
        guard reasons.count > 1, let joined = core["{0}; {1}"], reasons.allSatisfy({ reason in
            core[reason] != nil || patterns.contains { p in p.parts.contains { $0.contains(where: \.isLetter) } && Self.match(reason, p.parts) != nil }
        }) else { return nil }
        let parts = Self.parts(joined)
        return reasons.map { translated($0, depth: depth + 1) }.joined(separator: parts.count == 3 ? parts[1] : "; ")
    }

    /// Splits at "; ", but not in brackets.
    private static func reasons(_ text: String) -> [String] {
        guard text.contains("; ") else { return [text] }
        var (all, now, open) = ([String](), "", 0)
        for c in text {
            if c == "(" { open += 1 } else if c == ")" { open -= 1 }
            if c == " ", open == 0, now.last == ";" {
                all.append(String(now.dropLast()))
                now = ""
            } else {
                now.append(c)
            }
        }
        return all + [now]
    }

    private static func named(_ before: String, _ after: String) -> Bool {
        guard let a = before.last, let b = after.first else { return false }
        return "\"“".contains(a) && "\"”".contains(b)
    }

    /// "Paused {0} by {1}" as ["Paused ", " by ", ""].
    static func parts(_ key: String) -> [String] {
        var parts = [""]
        var rest = Substring(key)
        while let (number, after) = Self.slot(in: rest) {
            parts[parts.count - 1] += rest[..<number.lowerBound]
            parts.append("")
            rest = rest[after...]
        }
        parts[parts.count - 1] += rest
        return parts
    }

    /// The first {number} of a text: where it is and what follows it.
    private static func slot(in text: Substring) -> (Range<Substring.Index>, Substring.Index)? {
        var from = text.startIndex
        while let open = text[from...].firstIndex(of: "{") {
            let digits = text[text.index(after: open)...].prefix { $0.isASCII && $0.isNumber }
            if !digits.isEmpty, digits.endIndex < text.endIndex, text[digits.endIndex] == "}" {
                let after = text.index(after: digits.endIndex)
                return (open..<after, after)
            }
            from = text.index(after: open)
        }
        return nil
    }

    /// The values that make the parts this text, or nil. Each value is
    /// as short as it can be, and none is empty.
    static func match(_ text: String, _ parts: [String]) -> [String]? {
        guard let first = parts.first, let last = parts.last, text.hasPrefix(first), text.hasSuffix(last),
              text.count > first.count + last.count else { return nil }
        var rest = text.dropFirst(first.count).dropLast(last.count)
        var values: [String] = []
        for part in parts.dropFirst().dropLast() {
            guard let at = rest.dropFirst().range(of: part) else { return nil }
            values.append(String(rest[..<at.lowerBound]))
            rest = rest[at.upperBound...]
        }
        guard !rest.isEmpty else { return nil }
        return values + [String(rest)]
    }

    /// Puts the values in. A translation may use them in another order, or leave one out.
    static func fill(_ text: String, _ values: [String]) -> String {
        var out = ""
        var rest = Substring(text)
        while let (range, after) = slot(in: rest) {
            out += rest[..<range.lowerBound]
            let number = Int(rest[range].dropFirst().dropLast()) ?? values.count
            out += number < values.count ? values[number] : String(rest[range])
            rest = rest[after...]
        }
        return out + rest
    }
}
