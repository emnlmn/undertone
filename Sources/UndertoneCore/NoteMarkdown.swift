import Foundation

/// The Markdown of a note's text outside its transcript, cut into what the note page draws: headings, list items, code and the
/// rest. The marks inside a line are left in it. Comments are not shown.
public enum NoteMarkdown {
    public enum Block: Sendable, Equatable {
        case heading(Int, String)
        /// `mark`: what stands before it, "•" or "2.". `depth`: how far in.
        case item(mark: String, depth: Int, String)
        case code(String)
        case words(String)
    }

    public static func blocks(_ text: String) -> [Block] {
        var out: [Block] = [], words: [String] = [], code: [String]?, comment = false
        func flush() {
            if !words.isEmpty { out.append(.words(words.joined(separator: "\n"))) }
            words = []
        }
        for line in text.components(separatedBy: "\n") {
            let bare = line.trimmingCharacters(in: .whitespaces)
            if let lines = code {
                if bare.hasPrefix("```") || bare.hasPrefix("~~~") {
                    out.append(.code(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    code = lines + [line]
                }
            } else if comment || bare.hasPrefix("<!--") {
                comment = !bare.hasSuffix("-->")
            } else if bare.hasPrefix("```") || bare.hasPrefix("~~~") {
                flush()
                code = []
            } else if bare.isEmpty {
                flush()
            } else if let heading = bare.range(of: "^#{1,6}\\s+", options: .regularExpression) {
                flush()
                out.append(.heading(bare[heading].filter { $0 == "#" }.count, String(bare[heading.upperBound...])))
            } else if let mark = bare.range(of: "^([-*+]|[0-9]{1,9}[.)])\\s+", options: .regularExpression) {
                flush()
                let sign = bare[mark].trimmingCharacters(in: .whitespaces)
                out.append(.item(mark: sign.first?.isNumber == true ? sign : "•", depth: min(4, line.prefix { $0 == " " || $0 == "\t" }.count / 2),
                                 String(bare[mark.upperBound...])))
            } else {
                words.append(bare)
            }
        }
        flush()
        if let code { out.append(.code(code.joined(separator: "\n"))) }
        return out
    }
}
