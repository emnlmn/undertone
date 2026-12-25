import Foundation

/// A JSON value: what MCP and the app's socket are spoken in. Read with `JSONSerialization`, which is told apart here what it keeps as
/// one thing: true from 1, and 1 from 1.0.
public enum JSON: Sendable, Hashable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    public struct Malformed: Error {}

    /// Deeper than any message of ours: a deeper one is not read at all.
    static let depth = 64

    public init(parsing data: Data) throws {
        // `JSONSerialization` would take UTF-16 and UTF-32 too.
        guard String(data: data, encoding: .utf8) != nil else { throw Malformed() }
        self = try Self.read(JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed), deep: 0)
    }

    private static func read(_ value: Any, deep: Int) throws -> JSON {
        guard deep < depth else { throw Malformed() }
        switch value {
        case is NSNull: return .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            if CFNumberIsFloatType(number) || number is NSDecimalNumber { return .double(number.doubleValue) }
            // Past what an Int holds it is no longer the number that was written.
            return Int(number.stringValue).map(JSON.int) ?? .double(number.doubleValue)
        case let text as String: return .string(text)
        case let list as [Any]: return .array(try list.map { try read($0, deep: deep + 1) })
        case let fields as [String: Any]: return .object(try fields.mapValues { try read($0, deep: deep + 1) })
        default: throw Malformed()
        }
    }

    private var foundation: Any {
        switch self {
        case .null: NSNull()
        case .bool(let value): value
        case .int(let value): value
        case .double(let value): value.isFinite ? value : 0
        case .string(let value): value
        case .array(let list): list.map(\.foundation)
        case .object(let fields): fields.mapValues(\.foundation)
        }
    }

    /// On one line: a line break in a string is written `\n`.
    public var data: Data {
        (try? JSONSerialization.data(withJSONObject: foundation, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])) ?? Data("null".utf8)
    }

    public var text: String { String(decoding: data, as: UTF8.self) }

    public subscript(key: String) -> JSON? { if case .object(let fields) = self { fields[key] } else { nil } }
    public var string: String? { if case .string(let value) = self { value } else { nil } }
    public var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    public var list: [JSON]? { if case .array(let value) = self { value } else { nil } }
    public var fields: [String: JSON]? { if case .object(let value) = self { value } else { nil } }

    /// A whole number, also when written `5.0`, as JSON Schema counts it.
    public var int: Int? {
        switch self {
        case .int(let value): value
        case .double(let value) where value == value.rounded() && abs(value) < 9e15: Int(value)
        default: nil
        }
    }

    public var number: Double? {
        switch self {
        case .int(let value): Double(value)
        case .double(let value): value
        default: nil
        }
    }
}

extension JSON: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByStringLiteral, ExpressibleByStringInterpolation, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(nilLiteral: ()) { self = .null }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(stringLiteral value: String) { self = .string(value) }
    public init(arrayLiteral elements: JSON...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSON)...) { self = .object(Dictionary(elements) { _, last in last }) }
}
