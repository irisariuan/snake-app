import Foundation

/// The coloured parts of a code text in an editor (snake-core shared/paint).
public struct CodeColours: Codable, Equatable, Sendable {
    /// Offsets are UTF-16 units of the whole text, kinds those of ParsedExchange.Run.
    @NullAsEmpty public var parts: [RulePart] = []

    public init(parts: [RulePart] = []) { self.parts = parts }

    /// The same colours in every app, as 0xRRGGBB. nil: as usual.
    public static func rgb(_ kind: String?, dark: Bool) -> UInt32? {
        switch kind {
        case "key": dark ? 0x79C0FF : 0x0550AE
        case "string": dark ? 0x7EE787 : 0x116329
        case "number": dark ? 0xFFA657 : 0x953800
        case "word": dark ? 0xD2A8FF : 0x8250DF
        case "comment": dark ? 0x9198A1 : 0x59636E
        case "tag": dark ? 0xFF9BCE : 0xA0306B
        case "call": dark ? 0x76E3EA : 0x1B7C83
        default: nil
        }
    }

    /// A text in pieces, one for each part and what is between them. Parts that
    /// do not fit the text are left out.
    static func runs(_ text: String, _ parts: [RulePart]) -> [ParsedExchange.Run] {
        let ns = text as NSString
        var out: [ParsedExchange.Run] = [], at = 0
        func add(_ kind: String?, _ to: Int) {
            if to > at { out.append(.init(kind: kind, text: ns.substring(with: NSRange(location: at, length: to - at)))) }
            at = max(at, to)
        }
        for p in parts where p.start >= at && p.len > 0 && p.start + p.len <= ns.length {
            add(nil, p.start)
            add(p.kind, p.start + p.len)
        }
        add(nil, ns.length)
        return out
    }

    /// The parts within a piece of their text, counted from its start.
    static func parts(_ parts: [RulePart], from: Int, length: Int) -> [RulePart] {
        parts.compactMap { p in
            let start = max(p.start, from), end = min(p.start + p.len, from + length)
            return end > start ? RulePart(start: start - from, len: end - start, kind: p.kind) : nil
        }
    }

    /// The content type of a body, for its colours, from its headers ("Name: value").
    static func type(headers: [String], format: String?) -> String {
        // The text that stands for Protobuf has the strings and numbers of JSON.
        if format == "protobuf" { return "application/json" }
        for h in headers {
            let half = h.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            if half.count == 2, half[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-type" {
                return half[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return ""
    }
}

/// What a box with code needs for its colours.
struct CodeType {
    let helper: any HelperAPI
    /// As in a Content-Type header; "" if it is not known.
    let type: String

    static func script(_ helper: any HelperAPI) -> CodeType { CodeType(helper: helper, type: "text/javascript") }
}
