import Foundation

/// The part of JSON Schema the tools are described with, and checked against here: types, ranges, lengths, enums, required and
/// unknown fields. A problem is a sentence a model can act on.
public enum Schema {
    public static func object(_ properties: [String: JSON], required: [String] = []) -> JSON {
        var out: [String: JSON] = ["type": "object", "properties": .object(properties), "additionalProperties": false]
        if !required.isEmpty { out["required"] = .array(required.map(JSON.string)) }
        return .object(out)
    }

    public static func string(_ description: String? = nil, min: Int? = nil, max: Int? = nil, of values: [String]? = nil) -> JSON {
        var out: [String: JSON] = ["type": "string"]
        if let description { out["description"] = .string(description) }
        if let min { out["minLength"] = .int(min) }
        if let max { out["maxLength"] = .int(max) }
        if let values { out["enum"] = .array(values.map(JSON.string)) }
        return .object(out)
    }

    public static func integer(_ description: String? = nil, min: Int? = nil, max: Int? = nil) -> JSON {
        number("integer", description, min.map(JSON.int), max.map(JSON.int))
    }

    public static func number(_ description: String? = nil, min: Double? = nil, max: Double? = nil) -> JSON {
        number("number", description, min.map(JSON.double), max.map(JSON.double))
    }

    private static func number(_ type: String, _ description: String?, _ min: JSON?, _ max: JSON?) -> JSON {
        var out: [String: JSON] = ["type": .string(type)]
        if let description { out["description"] = .string(description) }
        if let min { out["minimum"] = min }
        if let max { out["maximum"] = max }
        return .object(out)
    }

    public static func boolean(_ description: String? = nil) -> JSON {
        description.map { ["type": "boolean", "description": .string($0)] } ?? ["type": "boolean"]
    }

    public static func array(_ items: JSON, description: String? = nil, min: Int? = nil, max: Int? = nil) -> JSON {
        var out: [String: JSON] = ["type": "array", "items": items]
        if let description { out["description"] = .string(description) }
        if let min { out["minItems"] = .int(min) }
        if let max { out["maxItems"] = .int(max) }
        return .object(out)
    }

    /// What is wrong with `value`, or nil.
    public static func problem(_ value: JSON, _ schema: JSON, at path: String = "arguments") -> String? {
        switch schema["type"]?.string {
        case "object":
            guard let fields = value.fields else { return "\(path) must be an object." }
            let properties = schema["properties"]?.fields ?? [:]
            for name in schema["required"]?.list?.compactMap(\.string) ?? [] where fields[name] == nil { return "\(path): \(name) is required." }
            for (name, item) in fields.sorted(by: { $0.key < $1.key }) {
                if let property = properties[name] {
                    if let problem = problem(item, property, at: name) { return problem }
                } else if schema["additionalProperties"]?.bool == false {
                    let known = properties.keys.sorted().joined(separator: ", ")
                    return "\(path): there is no \(Cleaned.line(name, limit: 40)) here. " + (known.isEmpty ? "It takes nothing." : "It takes \(known).")
                }
            }
        case "string":
            guard let text = value.string else { return "\(path) must be a string." }
            // JSON Schema counts code points.
            let length = text.unicodeScalars.count
            if let min = schema["minLength"]?.int, length < min { return "\(path) must have at least \(min) characters." }
            if let max = schema["maxLength"]?.int, length > max { return "\(path) must have at most \(max) characters." }
            if let values = schema["enum"]?.list, !values.contains(value) { return "\(path) must be one of \(values.compactMap(\.string).joined(separator: ", "))." }
        case "integer", "number":
            let whole = schema["type"]?.string == "integer"
            guard let number = value.number, !whole || value.int != nil else { return "\(path) must be \(whole ? "a whole number" : "a number")." }
            if let min = schema["minimum"]?.number, number < min { return "\(path) must be at least \(min.formatted(.number.grouping(.never).locale(Locale(identifier: "en_US_POSIX"))))." }
            if let max = schema["maximum"]?.number, number > max { return "\(path) must be at most \(max.formatted(.number.grouping(.never).locale(Locale(identifier: "en_US_POSIX"))))." }
        case "boolean":
            guard value.bool != nil else { return "\(path) must be true or false." }
        case "array":
            guard let items = value.list else { return "\(path) must be a list." }
            if let min = schema["minItems"]?.int, items.count < min { return "\(path) must have at least \(min) items." }
            if let max = schema["maxItems"]?.int, items.count > max { return "\(path) must have at most \(max) items." }
            if let each = schema["items"] {
                for (index, item) in items.enumerated() {
                    if let problem = problem(item, each, at: "\(path)[\(index)]") { return problem }
                }
            }
        default: break
        }
        return nil
    }
}
