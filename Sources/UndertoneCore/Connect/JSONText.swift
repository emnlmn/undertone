import Foundation

/// What is written in an agent's settings: like JSON, with the members in the order they are given.
enum ConfigValue: Sendable {
    case text(String)
    case list([String])
    case object([(String, ConfigValue)])

    /// On one line, or over several with the given indent.
    func written(unit: String = "", indent: String = "", newline: String? = nil) -> String {
        switch self {
        case .text(let text): return Self.quoted(text)
        case .list(let items): return "[" + items.map(Self.quoted).joined(separator: ", ") + "]"
        case .object(let members):
            if members.isEmpty { return "{}" }
            guard let newline else {
                return "{" + members.map { Self.quoted($0.0) + ": " + $0.1.written() }.joined(separator: ", ") + "}"
            }
            let inner = indent + unit
            return "{" + newline
                + members.map { inner + Self.quoted($0.0) + ": " + $0.1.written(unit: unit, indent: inner, newline: newline) }.joined(separator: "," + newline)
                + newline + indent + "}"
        }
    }

    /// As `JSONSerialization` reads it.
    var plain: Any {
        switch self {
        case .text(let text): text
        case .list(let items): items
        case .object(let members): Dictionary(members.map { ($0.0, $0.1.plain) }, uniquingKeysWith: { $1 })
        }
    }

    /// Quoted for JSON, and for TOML, whose basic strings take the same escapes.
    static func quoted(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case _ where scalar.value < 0x20 || scalar.value == 0x7F: out += String(format: "\\u%04X", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}

/// Changes one member of a JSON file and leaves every other byte as it is: the order, the spaces, and the comments and trailing commas
/// that many agents allow. The file is somebody else's: what is not understood is refused, never guessed.
enum JSONText {
    struct Unreadable: Error {}

    /// The file as values, comments and trailing commas allowed; an empty file is an empty object.
    static func read(_ text: String) throws -> [String: Any] {
        if text.allSatisfy(\.isWhitespace) { return [:] }
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .json5Allowed) as? [String: Any] else { throw Unreadable() }
        return object
    }

    static func setting(_ path: [String], to value: ConfigValue, in text: String) throws -> String {
        let before = try read(text)
        let start = text.allSatisfy(\.isWhitespace) ? "{}\n" : text
        let after = try Editor(start).setting(path[...], to: value)
        // Read again as an agent would: the change, and nothing else.
        guard same(try read(after), changed(before, path[...], to: value.plain)) else { throw Unreadable() }
        return after
    }

    static func removing(_ path: [String], from text: String) throws -> String {
        let before = try read(text)
        guard let after = try Editor(text).removing(path) else { return text }
        guard same(try read(after), changed(before, path[...], to: nil)) else { throw Unreadable() }
        return after
    }

    static func value(_ path: [String], in object: [String: Any]) -> Any? {
        path.dropFirst().reduce(object[path[0]]) { ($0 as? [String: Any])?[$1] }
    }

    private static func same(_ a: [String: Any], _ b: [String: Any]) -> Bool { (a as NSDictionary).isEqual(to: b) }

    private static func changed(_ object: [String: Any], _ path: ArraySlice<String>, to value: Any?) -> [String: Any] {
        var object = object
        guard let key = path.first else { return object }
        if path.count == 1 {
            object[key] = value
        } else {
            object[key] = changed(object[key] as? [String: Any] ?? [:], path.dropFirst(), to: value)
        }
        return object
    }

    private struct Editor {
        struct Member { let key: String; let start: Int; let value: Range<Int>; let comma: Int? }
        struct Object { let open: Int; let close: Int; let members: [Member] }

        let bytes: [UInt8]
        let newline: String

        init(_ text: String) {
            bytes = Array(text.utf8)
            newline = text.utf8.contains(13) ? "\r\n" : "\n"
        }

        func setting(_ path: ArraySlice<String>, to value: ConfigValue) throws -> String {
            var object = try root(), path = path
            let unit = object.members.first.flatMap { ownLine($0.start) }.flatMap { $0.isEmpty ? nil : $0 } ?? "  "
            while let key = path.first {
                path = path.dropFirst()
                guard let member = object.members.last(where: { $0.key == key }) else {
                    // What is missing on the way is made too, from the innermost out.
                    return inserting(key, path.reversed().reduce(value) { .object([($1, $0)]) }, in: object, unit: unit)
                }
                if path.isEmpty {
                    let lines = bytes[object.open...object.close].contains(10)
                    let text = value.written(unit: unit, indent: indent(at: member.start), newline: lines ? newline : nil)
                    return replacing(member.value, with: text)
                }
                object = try self.object(at: member.value.lowerBound)
            }
            throw Unreadable()
        }

        /// Nil when it is not there.
        func removing(_ path: [String]) throws -> String? {
            var object = try root()
            for key in path.dropLast() {
                guard let member = object.members.last(where: { $0.key == key }) else { return nil }
                object = try self.object(at: member.value.lowerBound)
            }
            guard let index = object.members.lastIndex(where: { $0.key == path.last }) else { return nil }
            let member = object.members[index]
            var cut = member.start..<(member.comma.map { $0 + 1 } ?? member.value.upperBound)
            if let margin = ownLine(member.start), let end = lineEnd(cut.upperBound) {
                // Its lines go whole.
                cut = (member.start - margin.utf8.count)..<end
            } else if member.comma != nil {
                while cut.upperBound < object.close, bytes[cut.upperBound] == 32 { cut = cut.lowerBound..<(cut.upperBound + 1) }
            }
            var out = bytes
            out.removeSubrange(cut)
            // The last one takes the comma before it, unless the file ends its lists with one.
            if index > 0, index == object.members.count - 1, member.comma == nil, let comma = object.members[index - 1].comma {
                // With the spaces up to it, on one line; what is written in between stays.
                let gap = comma..<(cut.lowerBound == member.start && bytes[(comma + 1)..<member.start].allSatisfy(Self.blank) ? member.start : comma + 1)
                out.removeSubrange(gap)
            }
            if object.members.count == 1 {
                let close = object.close - cut.count
                if out[(object.open + 1)..<close].allSatisfy(Self.blank) { out.removeSubrange((object.open + 1)..<close) }
            }
            return String(decoding: out, as: UTF8.self)
        }

        private func inserting(_ key: String, _ value: ConfigValue, in object: Object, unit: String) -> String {
            func member(_ indent: String?) -> String {
                ConfigValue.quoted(key) + ": " + value.written(unit: unit, indent: indent ?? "", newline: indent == nil ? nil : newline)
            }
            guard let last = object.members.last else {
                let outer = indent(at: object.open), inner = outer + unit, inside = (object.open + 1)..<object.close
                let empty = bytes[inside].allSatisfy(Self.blank)
                return replacing(empty ? inside : inside.lowerBound..<inside.lowerBound, with: newline + inner + member(inner) + (empty ? newline + outer : ""))
            }
            guard let margin = ownLine(last.start) else { return replacing(last.value.upperBound..<last.value.upperBound, with: ", " + member(nil)) }
            // After what is said beside the last one, which stays beside it.
            let end = last.comma.map { $0 + 1 } ?? last.value.upperBound
            let place = lineEnd(end).map { $0 - (bytes[$0 - 1] == 10 ? ($0 > 1 && bytes[$0 - 2] == 13 ? 2 : 1) : 0) } ?? end
            var out = bytes
            // Where the last one ends with a comma, so does this.
            out.insert(contentsOf: Array((newline + margin + member(margin) + (last.comma == nil ? "" : ",")).utf8), at: place)
            if last.comma == nil { out.insert(44, at: last.value.upperBound) }
            return String(decoding: out, as: UTF8.self)
        }

        private func replacing(_ range: Range<Int>, with text: String) -> String {
            var out = bytes
            out.replaceSubrange(range, with: Array(text.utf8))
            return String(decoding: out, as: UTF8.self)
        }

        // MARK: Reading

        private static func blank(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 }

        private func root() throws -> Object {
            try object(at: skip(bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0))
        }

        private func object(at open: Int) throws -> Object {
            guard open < bytes.count, bytes[open] == UInt8(ascii: "{") else { throw Unreadable() }
            var members: [Member] = [], i = try skip(open + 1)
            while i < bytes.count, bytes[i] != UInt8(ascii: "}") {
                let start = i, end = try string(i)
                guard let key = try? JSONSerialization.jsonObject(with: Data(bytes[start..<end]), options: .fragmentsAllowed) as? String else { throw Unreadable() }
                i = try skip(end)
                guard i < bytes.count, bytes[i] == UInt8(ascii: ":") else { throw Unreadable() }
                let from = try skip(i + 1), to = try value(from)
                i = try skip(to)
                guard i < bytes.count else { throw Unreadable() }
                let comma = bytes[i] == 44 ? i : nil
                members.append(Member(key: key, start: start, value: from..<to, comma: comma))
                if comma != nil { i = try skip(i + 1) } else if bytes[i] != UInt8(ascii: "}") { throw Unreadable() }
            }
            guard i < bytes.count else { throw Unreadable() }
            return Object(open: open, close: i, members: members)
        }

        /// Past the spaces and the comments.
        private func skip(_ from: Int) throws -> Int {
            var i = from
            while i < bytes.count {
                if Self.blank(bytes[i]) { i += 1; continue }
                guard let end = try comment(i) else { break }
                i = end
            }
            return i
        }

        private func comment(_ i: Int) throws -> Int? {
            guard i + 1 < bytes.count, bytes[i] == UInt8(ascii: "/") else { return nil }
            if bytes[i + 1] == UInt8(ascii: "/") { return bytes[i...].firstIndex(of: 10) ?? bytes.count }
            guard bytes[i + 1] == UInt8(ascii: "*") else { return nil }
            var j = i + 2
            while j + 1 < bytes.count {
                if bytes[j] == UInt8(ascii: "*"), bytes[j + 1] == UInt8(ascii: "/") { return j + 2 }
                j += 1
            }
            throw Unreadable()
        }

        private func string(_ from: Int) throws -> Int {
            guard from < bytes.count, bytes[from] == 34 else { throw Unreadable() }
            var i = from + 1
            while i < bytes.count {
                if bytes[i] == 92 { i += 2; continue }
                if bytes[i] == 34 { return i + 1 }
                i += 1
            }
            throw Unreadable()
        }

        private func value(_ from: Int) throws -> Int {
            guard from < bytes.count else { throw Unreadable() }
            var i = from, depth = 0
            while i < bytes.count {
                switch bytes[i] {
                case 34:
                    i = try string(i)
                    if depth == 0 { return i }
                    continue
                case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    if depth == 0 { return try i > from ? i : { throw Unreadable() }() }
                    depth -= 1
                    if depth == 0 { return i + 1 }
                case 44 where depth == 0: return try i > from ? i : { throw Unreadable() }()
                case let byte where depth == 0 && Self.blank(byte): return i
                default:
                    if let end = try comment(i) {
                        if depth == 0 { return i }
                        i = end
                        continue
                    }
                }
                i += 1
            }
            throw Unreadable()
        }

        // MARK: Lines

        private func lineStart(_ i: Int) -> Int { (bytes[..<i].lastIndex(of: 10) ?? -1) + 1 }

        /// The spaces a line opens with.
        private func indent(at i: Int) -> String {
            String(decoding: bytes[lineStart(i)...].prefix { $0 == 32 || $0 == 9 }, as: UTF8.self)
        }

        /// The spaces before it, when it is the first thing on its line.
        private func ownLine(_ i: Int) -> String? {
            let start = lineStart(i), before = bytes[start..<i]
            return start > 0 && before.allSatisfy { $0 == 32 || $0 == 9 } ? String(decoding: before, as: UTF8.self) : nil
        }

        /// Where the next line begins, when only spaces and comments are left on this one.
        private func lineEnd(_ from: Int) -> Int? {
            var i = from
            while i < bytes.count {
                if bytes[i] == 10 { return i + 1 }
                if Self.blank(bytes[i]) { i += 1; continue }
                guard let end = try? comment(i), !bytes[i..<end].contains(10) else { return nil }
                i = end
            }
            return nil
        }
    }
}
