import Foundation

/// Undertone's table in Codex's `config.toml`. Added at the end and taken away by its own lines: `codex mcp add` writes every server
/// again and drops the comments beside them.
enum CodexText {
    struct Entry: Equatable { var command: String?; var args: String = ""; var off = false }

    private static let table = ["mcp_servers", "undertone"]

    static func entry(in text: String) throws -> Entry? {
        let mine = try statements(text).filter(\.mine)
        guard !mine.isEmpty else { return nil }
        var entry = Entry()
        for statement in mine where !statement.header && statement.path.count == 3 {
            switch statement.path[2] {
            case "command": entry.command = string(statement.value)
            case "args": entry.args = statement.value
            case "enabled": entry.off = statement.value == "false"
            default: break
            }
        }
        return entry
    }

    static func setting(_ program: String, in text: String) throws -> String {
        var out = try removing(from: text)
        if !out.isEmpty { out += out.hasSuffix("\n") ? "\n" : "\n\n" }
        return out + "[mcp_servers.undertone]\ncommand = \(ConfigValue.quoted(program))\nargs = [\"--mcp\"]\n"
    }

    static func removing(from text: String) throws -> String {
        var bytes = Array(text.utf8)
        for statement in try statements(text).reversed() where statement.mine {
            var range = statement.range
            // The empty line that was put before it goes with it.
            if statement.header, range.lowerBound > 1, bytes[range.lowerBound - 1] == 10, bytes[range.lowerBound - 2] == 10 {
                range = (range.lowerBound - 1)..<range.upperBound
            }
            bytes.removeSubrange(range)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// A table's header or a key with its value, with the lines it takes.
    private struct Statement {
        let header: Bool
        let path: [String]
        let value: String
        let range: Range<Int>
        var mine: Bool { path.starts(with: CodexText.table) }
    }

    private static func statements(_ text: String) throws -> [Statement] {
        let bytes = Array(text.utf8)
        var out: [Statement] = [], table: [String] = [], i = 0
        while i < bytes.count {
            let start = i
            let first = bytes[i...].first { $0 != 32 && $0 != 9 }
            let (end, content) = try line(bytes, from: i)
            i = end
            guard let first, first != 10, first != 13, first != UInt8(ascii: "#") else { continue }
            var rest = Substring(content.trimmingCharacters(in: .whitespacesAndNewlines))
            let header = first == UInt8(ascii: "[")
            if header { rest = rest.drop { $0 == "[" } }
            guard let keys = keys(&rest), rest.first == (header ? "]" : "=") else { throw JSONText.Unreadable() }
            if header { table = keys }
            let path = header ? keys : table + keys
            // Written in another way, inside a value or by dotted keys, it cannot be changed by its lines.
            if !header, !table.starts(with: Self.table), path == ["mcp_servers"] || path.starts(with: Self.table) { throw JSONText.Unreadable() }
            out.append(Statement(header: header, path: path, value: header ? "" : rest.dropFirst().trimmingCharacters(in: .whitespaces), range: start..<end))
        }
        return out
    }

    /// To the end of the line, or of the last line of a value that takes several; and what it says, without its comments.
    private static func line(_ bytes: [UInt8], from: Int) throws -> (end: Int, content: String) {
        var i = from, depth = 0, content: [UInt8] = []
        while i < bytes.count {
            let byte = bytes[i]
            switch byte {
            case 10 where depth == 0: return (i + 1, String(decoding: content, as: UTF8.self))
            case UInt8(ascii: "#"):
                while i < bytes.count, bytes[i] != 10 { i += 1 }
                continue
            case 34, 39:
                let long = bytes[i...].starts(with: [byte, byte, byte]), mark = long ? 3 : 1, start = i
                i += mark
                while true {
                    guard i < bytes.count, long || bytes[i] != 10 else { throw JSONText.Unreadable() }
                    if byte == 34, bytes[i] == 92 { i += 2; continue }
                    if bytes[i] == byte, !long || bytes[i...].starts(with: [byte, byte, byte]) { break }
                    i += 1
                }
                i += mark
                // Up to two more quotes may close a long string.
                if long { while i < bytes.count, bytes[i] == byte { i += 1 } }
                content += bytes[start..<i]
                continue
            case UInt8(ascii: "["), UInt8(ascii: "{"): depth += 1
            case UInt8(ascii: "]"), UInt8(ascii: "}"): depth -= 1
            default: break
            }
            content.append(byte)
            i += 1
        }
        guard depth == 0 else { throw JSONText.Unreadable() }
        return (i, String(decoding: content, as: UTF8.self))
    }

    private static func keys(_ rest: inout Substring) -> [String]? {
        var out: [String] = []
        while true {
            rest = rest.drop { $0 == " " || $0 == "\t" }
            guard let first = rest.first else { return nil }
            if first == "\"" || first == "'" {
                guard let end = rest.dropFirst().firstIndex(of: first), let key = string(String(rest[...end])) else { return nil }
                out.append(key)
                rest = rest[rest.index(after: end)...]
            } else {
                let key = rest.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
                if key.isEmpty { return nil }
                out.append(String(key))
                rest = rest.dropFirst(key.count)
            }
            rest = rest.drop { $0 == " " || $0 == "\t" }
            guard rest.first == "." else { return out }
            rest = rest.dropFirst()
        }
    }

    private static func string(_ value: String) -> String? {
        if value.hasPrefix("'"), value.hasSuffix("'"), value.count > 1 { return String(value.dropFirst().dropLast()) }
        return try? JSONSerialization.jsonObject(with: Data(value.utf8), options: .fragmentsAllowed) as? String
    }
}
