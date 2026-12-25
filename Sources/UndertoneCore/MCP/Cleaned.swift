import Foundation

/// What leaves Undertone for an agent, or comes from one to be shown: without the characters that hide text or turn it around.
public enum Cleaned {
    private static func keeps(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09, 0x0A: true
        // Control characters; bidirectional overrides and isolates; the tag block, which writes what nobody sees.
        case 0x00...0x1F, 0x7F...0x9F, 0x202A...0x202E, 0x2066...0x2069, 0xE0000...0xE007F: false
        default: true
        }
    }

    public static func text(_ text: String) -> String {
        guard !text.unicodeScalars.allSatisfy(keeps) else { return text }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: text.unicodeScalars.filter(keeps))
        return String(out)
    }

    /// Every string of a value, names of fields too.
    public static func json(_ value: JSON) -> JSON {
        switch value {
        case .string(let value): .string(text(value))
        case .array(let list): .array(list.map(json))
        case .object(let fields): .object(Dictionary(fields.map { (text($0.key), json($0.value)) }) { a, _ in a })
        default: value
        }
    }

    /// On one line, its spaces single, at most `limit` characters.
    public static func line(_ value: String, limit: Int = .max) -> String {
        String(text(value).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit)).trimmingCharacters(in: .whitespaces)
    }
}
