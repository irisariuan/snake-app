import Foundation

/// A JSON value. The sync works on the fields of policies by name, so what a
/// newer app adds to one survives a device that does not know it.
public enum SyncValue: Codable, Equatable, Sendable {
    case bool(Bool), int(Int64), double(Double), string(String)
    case array([SyncValue]), object([String: SyncValue])
    case null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        // Text first: a wrong guess is slow, and rule lists are long.
        if let v = try? c.decode(String.self) {
            self = .string(v)
        } else if c.decodeNil() {
            self = .null
        } else if let v = try? c.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? c.decode(Int64.self) {
            self = .int(v)
        } else if let v = try? c.decode(Double.self) {
            self = .double(v)
        } else if let v = try? c.decode([SyncValue].self) {
            self = .array(v)
        } else {
            self = .object(try c.decode([String: SyncValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    /// Text by its bytes: a string is also the same as one that writes its é
    /// another way, and such a change of an extension would not go along.
    public static func == (a: SyncValue, b: SyncValue) -> Bool {
        switch (a, b) {
        case (.bool(let a), .bool(let b)): a == b
        case (.int(let a), .int(let b)): a == b
        case (.double(let a), .double(let b)): a == b
        case (.string(let a), .string(let b)): a.utf8.elementsEqual(b.utf8)
        case (.array(let a), .array(let b)): a == b
        case (.object(let a), .object(let b)): a == b
        case (.null, .null): true
        default: false
        }
    }

    var string: String? { if case .string(let s) = self { s } else { nil } }
    var strings: [String] { if case .array(let a) = self { a.compactMap(\.string) } else { [] } }
    var fields: SyncFields? { if case .object(let o) = self { o } else { nil } }

    /// The value as snake-core saves it: without what is empty, and without
    /// the switches that mean nothing when they are off. nil: nothing left.
    var tidied: SyncValue? {
        switch self {
        case .null: return nil
        case .string(let s): return s.isEmpty ? nil : self
        case .array(let a):
            // A content rule with no sites is one that does not say any.
            return a.isEmpty ? nil : .array(a.map { v in v.fields.map { .object($0.tidied) } ?? v })
        case .object(let o):
            let o = o.tidied
            return o.isEmpty ? nil : .object(o)
        default: return self
        }
    }
}

public typealias SyncFields = [String: SyncValue]

extension SyncFields {
    /// Off is the same as not said (Go's omitempty on a plain bool).
    private static let offIsNothing: Set<String> = ["all_traffic", "off", "own_dot", "own_doh", "mitm_auto"]

    var tidied: SyncFields {
        var out: SyncFields = [:]
        for (k, v) in self where !(v == .bool(false) && Self.offIsNothing.contains(k)) { out[k] = v.tidied }
        return out
    }

    /// The JSON fields of a value.
    init(of value: some Encodable) {
        let data = (try? JSONEncoder().encode(value)) ?? Data()
        self = ((try? JSONDecoder().decode(SyncFields.self, from: data)) ?? [:]).tidied
    }

    /// The value with these fields.
    func decoded<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: JSONEncoder().encode(self))
    }

    func text(_ key: String) -> String? { self[key]?.string }
    func texts(_ key: String) -> [String] { self[key]?.strings ?? [] }

    mutating func set(_ key: String, _ list: [String]) {
        self[key] = list.isEmpty ? nil : .array(list.map(SyncValue.string))
    }
}
