import Foundation

/// A small JSON value. Replies from the bridge are loosely typed, and the Android app read them leniently
/// (org.json's `opt…` calls: a missing or odd field is an empty value, never a crash). This does the same.
public enum JSON: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    // MARK: Reading, leniently

    public subscript(key: String) -> JSON {
        if case .object(let o) = self { return o[key] ?? .null }
        return .null
    }

    public subscript(index: Int) -> JSON {
        if case .array(let a) = self, a.indices.contains(index) { return a[index] }
        return .null
    }

    public var isNull: Bool { if case .null = self { return true }; return false }
    public var objectValue: [String: JSON]? { if case .object(let o) = self { return o }; return nil }
    public var arrayValue: [JSON] { if case .array(let a) = self { return a }; return [] }
    public var string: String? { if case .string(let s) = self { return s }; return nil }
    /// The string, or "" (org.json's optString).
    public var stringValue: String { string ?? "" }
    public var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    /// The bool, or false (org.json's optBoolean).
    public var boolValue: Bool { bool ?? false }
    public var double: Double? { if case .number(let n) = self { return n }; return nil }
    public var int: Int? {
        guard case .number(let n) = self, n.isFinite, abs(n) < 9e15 else { return nil }
        return Int(n)
    }

    // MARK: Writing

    /// Compact text with the keys in a fixed order, so the same value is always the same bytes.
    public var text: String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? enc.encode(self) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Parses JSON text. Nil when it isn't JSON.
    public static func parse(_ text: String) -> JSON? {
        parse(Data(text.utf8))
    }

    public static func parse(_ data: Data) -> JSON? {
        try? JSONDecoder().decode(JSON.self, from: data)
    }
}

extension JSON: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSON].self) { self = .array(a) }
        else if let o = try? c.decode([String: JSON].self) { self = .object(o) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Not JSON") }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

// No ExpressibleByNilLiteral on purpose: `cond ? json : nil` in a closure returning `JSON?` would then be a JSON
// (null) wrapped in an Optional, and so never nil.
extension JSON: ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
                ExpressibleByFloatLiteral, ExpressibleByStringLiteral, ExpressibleByArrayLiteral,
                ExpressibleByDictionaryLiteral {
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(stringLiteral value: String) { self = .string(value) }
    public init(arrayLiteral elements: JSON...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSON)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
}
