import Foundation

/// What an agent may write in a note: a summary, its title, tags. Never its transcript: a change that would read back with another
/// one is refused.
public enum NoteEdits {
    public enum Edit: Sendable, Equatable {
        case summary(String)
        case title(String)
        case tags([String])
    }

    public struct Refused: Error, Sendable, Equatable {
        public var why: String
        init(_ why: String) { self.why = why }
    }

    /// What closes the section, so that what the owner writes after it is not taken for it. A summary cannot hold a comment.
    public static let summaryEnd = "<!-- end of summary -->"

    /// Writes the change in the note's file, and returns the file as it is after.
    @discardableResult
    public static func write(_ edit: Edit, to url: URL) throws -> String {
        guard NoteFiles.plain(url), let before = try? String(contentsOf: url, encoding: .utf8) else { throw Refused("The note's file cannot be read.") }
        let after = try apply(edit, to: before)
        if after != before { try after.write(to: url, atomically: true, encoding: .utf8) }
        return after
    }

    public static func apply(_ edit: Edit, to markdown: String) throws -> String {
        let windows = markdown.contains("\r\n")
        let text = windows ? markdown.replacingOccurrences(of: "\r\n", with: "\n") : markdown
        let before = SavedNote(markdown: text)
        var out: String
        switch edit {
        case .summary(let summary):
            out = try summarizing(text, summary)
        case .title(let title):
            let title = try self.title(title)
            out = SavedNote.retitled(text, to: title)
            guard SavedNote(markdown: out).title == title else { throw Refused("This note's file is written in a way Undertone cannot rename.") }
        case .tags(let tags):
            out = try tagging(text, tags)
        }
        let after = SavedNote(markdown: out)
        let other: (SavedNote) -> [SavedNote.Field] = { note in
            if case .tags = edit { note.fields.filter { $0.key != "tags" && $0.key != "tag" } } else { note.fields }
        }
        guard after.transcript == before.transcript, other(after) == other(before) else {
            throw Refused("Not written: it would have changed the transcript or the note's own fields.")
        }
        if windows { out = out.replacingOccurrences(of: "\n", with: "\r\n") }
        return out
    }

    /// A title as it can stand in a note: on one line, and with nothing that another app would fetch from the network.
    public static func title(_ title: String) throws -> String {
        let title = Cleaned.line(title)
        guard !title.isEmpty else { throw Refused("The title is empty.") }
        try inert(title, "The title")
        return title
    }

    /// An image or a tag would send something out when the note is opened elsewhere: its address can carry what the note says.
    private static func inert(_ text: String, _ what: String) throws {
        if text.contains("![") { throw Refused("\(what) cannot hold images: a note opened elsewhere would fetch them from the network.") }
        if text.range(of: "<[A-Za-z/!?]", options: .regularExpression) != nil { throw Refused("\(what) cannot hold HTML tags or comments, only Markdown.") }
    }

    // MARK: The summary

    private static func summarizing(_ markdown: String, _ summary: String) throws -> String {
        let block = ["## Summary", ""] + (try section(summary)) + ["", summaryEnd]
        var lines = markdown.components(separatedBy: "\n")
        var from = 0
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { from = end + 1 }
        let first = lines[from...].firstIndex { SavedNote.turn($0) != nil || SavedNote.picture($0) != nil } ?? lines.endIndex
        let trimmed = { (line: String) in line.trimmingCharacters(in: .whitespaces) }
        if let heading = lines[from..<first].firstIndex(where: { trimmed($0) == "## Summary" }) {
            var end = lines[heading..<first].firstIndex { trimmed($0) == summaryEnd }.map { $0 + 1 }
            if end == nil {
                end = lines[(heading + 1)..<first].firstIndex { $0.hasPrefix("# ") || $0.hasPrefix("## ") || trimmed($0) == "---" } ?? first
            }
            var new = block
            if end! < lines.count, !lines[end!].isEmpty { new.append("") }
            lines.replaceSubrange(heading..<end!, with: new)
        } else {
            var new = block
            if first > 0, !lines[first - 1].isEmpty { new.insert("", at: 0) }
            new.append("")
            lines.insert(contentsOf: new, at: first)
        }
        return lines.joined(separator: "\n")
    }

    /// The text before a note's transcript, as its summary and the rest.
    public static func parts(of preface: String) -> (summary: String, rest: String) {
        let lines = preface.components(separatedBy: "\n")
        let trimmed = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        guard let heading = trimmed.firstIndex(of: "## Summary") else { return ("", preface) }
        let marker = trimmed[heading...].firstIndex(of: summaryEnd)
        let end = marker ?? lines[(heading + 1)...].firstIndex { $0.hasPrefix("# ") || $0.hasPrefix("## ") || $0 == "---" } ?? lines.endIndex
        let rest = lines[..<heading] + lines[(marker.map { $0 + 1 } ?? end)...]
        return (lines[(heading + 1)..<end].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
                rest.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The summary's lines as they can stand in a note.
    private static func section(_ summary: String) throws -> [String] {
        let text = Cleaned.text(summary.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Refused("The summary is empty.") }
        try inert(text, "The summary")
        var out: [String] = [], fence: String?
        for var line in text.components(separatedBy: "\n") {
            // A block of code without its language, in a list or a quotation too: some are run by the app that shows the note, as Obsidian's
            // plugins do.
            line = line.replacingOccurrences(of: "^([\\s>*+\\-0-9.)]*(?:`{3,}(?=[^`]*$)|~{3,})).*$", with: "$1", options: .regularExpression)
            let bare = line.trimmingCharacters(in: .whitespaces)
            if bare == "---" { throw Refused("The summary cannot hold a line ---: it would break the note apart.") }
            if SavedNote.turn(line) != nil || SavedNote.turn(bare) != nil {
                throw Refused("A line of the summary reads as a turn of the transcript (**Name** · 1:23). Write it another way.")
            }
            if let open = fence {
                if bare.hasPrefix(open) { fence = nil }
            } else if bare.hasPrefix("```") || bare.hasPrefix("~~~") {
                // Opened and closed on one line, it is words and not a block.
                if !bare.hasPrefix("```") || !bare.drop(while: { $0 == "`" }).contains("`") { fence = String(bare.prefix(3)) }
            } else if let heading = bare.range(of: "^#{1,6}(\\s|$)", options: .regularExpression) {
                // Under the section's own heading.
                if bare[heading].filter({ $0 == "#" }).count < 3 { line = "### " + bare[heading.upperBound...].trimmingCharacters(in: .whitespaces) }
            } else if !bare.isEmpty, bare.allSatisfy({ $0 == "=" }), let last = out.last, !last.isEmpty {
                out[out.count - 1] = "### " + last.trimmingCharacters(in: .whitespaces)
                continue
            }
            out.append(line)
        }
        if fence != nil { throw Refused("A code block of the summary is not closed.") }
        return out
    }

    // MARK: Tags

    public static func isTag(_ tag: String) -> Bool {
        (1...50).contains(tag.count) && tag.allSatisfy { $0.isLetter || $0.isNumber || "-_/".contains($0) }
    }

    private static func tagging(_ markdown: String, _ tags: [String]) throws -> String {
        guard tags.allSatisfy(isTag) else { throw Refused("A tag is letters, digits, -, _ and /, at most 50, with no spaces or #.") }
        let note = SavedNote(markdown: markdown)
        var known = Set(note.tags.map { $0.lowercased() })
        let new = tags.filter { known.insert($0.lowercased()).inserted }
        guard !new.isEmpty else { return markdown }
        let cannot = Refused("The tags of this note are written in a way Undertone cannot add to.")
        var lines = markdown.components(separatedBy: "\n")
        var out: String
        let end = lines.first == "---" ? lines.dropFirst().firstIndex(of: "---") : nil
        let key = note["tags"] != nil ? "tags" : note["tag"] != nil ? "tag" : "tags"
        if let end, let at = lines[1..<end].firstIndex(where: { $0.hasPrefix(key + ":") }) {
            let value = lines[at].dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
            /// The lines of a list under the key, and of nothing else.
            var last = at + 1
            while last < end, SavedNote.fields([lines[last]][...]).isEmpty { last += 1 }
            let items = (at + 1..<last).filter { lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("-") }
            if value.hasPrefix("[") {
                guard let close = lines[at].lastIndex(of: "]"), let open = lines[at].firstIndex(of: "["), open < close else { throw cannot }
                var inner = lines[at][lines[at].index(after: open)..<close].trimmingCharacters(in: .whitespaces)
                if inner.hasSuffix(",") { inner = String(inner.dropLast()) }
                let all = (inner.isEmpty ? [] : [inner]) + new.map(written)
                lines[at] = String(lines[at][...open]) + all.joined(separator: ", ") + String(lines[at][close...])
            } else if let item = items.last {
                guard value.isEmpty || value.hasPrefix("#") else { throw cannot }
                let dash = lines[item].prefix { $0 != "-" }
                lines.insert(contentsOf: new.map { "\(dash)- \(written($0))" }, at: item + 1)
            } else {
                guard !value.hasPrefix("|"), !value.hasPrefix(">"), !value.hasPrefix("&"), !value.hasPrefix("*") else { throw cannot }
                lines[at] = "\(key): [\((note.tags + new).map(written).joined(separator: ", "))]"
            }
            out = lines.joined(separator: "\n")
        } else {
            out = SavedNote.setting(key, to: "[\(new.map(written).joined(separator: ", "))]", in: markdown)
        }
        let after = SavedNote(markdown: out).tags.map { $0.lowercased() }
        guard Set(after) == known else { throw cannot }
        return out
    }

    /// As YAML reads it back as words: quoted when it would read as a number, a yes or nothing.
    private static func written(_ tag: String) -> String {
        let other = tag.hasPrefix("-") || Double(tag) != nil || ["true", "false", "null", "yes", "no", "on", "off"].contains(tag.lowercased())
            || tag.first?.isNumber == true
        let plain = tag.allSatisfy { $0.isLetter || $0.isNumber || "-_/".contains($0) }
        return other || !plain ? "\"" + tag.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" : tag
    }
}
