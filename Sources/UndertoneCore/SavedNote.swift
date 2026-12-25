import Foundation

/// A note read again from its Markdown file: the front matter field by field, the title, and the transcript as it was written. The
/// owner may have changed the file by hand: what is not understood is kept as text, never dropped. Pure.
public struct SavedNote: Sendable, Equatable {
    public struct Field: Sendable, Equatable, Identifiable {
        public var key: String
        public var value: String
        public var id: String { key }
    }

    /// The front matter, in the file's order; none in the notes of the first versions.
    public private(set) var fields: [Field] = []
    public private(set) var title = ""
    /// What stands before the first turn and is not a picture: only in a file changed by hand.
    public private(set) var preface = ""
    public private(set) var transcript = MeetingTranscript()

    public subscript(key: String) -> String? { fields.first { $0.key == key }?.value }

    public var started: Date? { self["started"].flatMap(Self.date) }
    public var ended: Date? { self["ended"].flatMap(Self.date) }
    /// The note was never closed: it is being taken now, or the app stopped before its end.
    public var open: Bool { self["status"] == "recording" }

    public var pinned: Bool { self["pinned"] == "true" }

    /// What the owner filed it under: `tags` in the front matter, as Obsidian and others write them.
    public var tags: [String] {
        let list = self["tags"] ?? self["tag"] ?? ""
        return list.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).split(separator: ",").map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'#"))
        }.filter { !$0.isEmpty }
    }

    /// Somebody else is in it: a call, or a conversation in the room.
    public var conversation: Bool { transcript.speakers.count > 1 || transcript.speakers.contains(.them) }

    /// Whole seconds: as the file says, or up to the last words in a file that does not.
    public var duration: Double { self["duration"].flatMap(Double.init) ?? transcript.lastMoment }

    /// The people with a name in it.
    public var people: [String] { transcript.speakers.compactMap { if case .named(let name) = $0 { name } else { nil } } }

    /// The title is the one every note begins with: a kind and a moment, not a name the owner gave.
    public static func isDefault(_ title: String, for date: Date) -> Bool {
        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
        return title.isEmpty || title.contains(" · ") && title.hasSuffix(String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0))
    }

    /// Whether the owner named it; `begun`: the moment in its file's name, for a file that does not say when it started.
    public func isNamed(begun date: Date) -> Bool { !Self.isDefault(title, for: started ?? date) }

    /// The name the owner gave it, or the first thing said: a list of dates tells nothing apart.
    public func heading(begun date: Date) -> String {
        isNamed(begun: date) ? title
            : transcript.lines.map(\.plain).joined(separator: " ").prefix(120).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The keys Undertone writes itself: any other is the owner's.
    public static let ownKeys: Set<String> = ["format", "status", "started", "ended", "duration", "pinned"]

    public init(markdown: String) {
        var lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")[...]
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
            fields = Self.fields(lines[lines.index(after: lines.startIndex)..<end])
            lines = lines[(end + 1)...]
        }
        var turns: [MeetingTranscript.SavedTurn] = []
        var shots: [MeetingTranscript.Shot] = []
        var before: [String] = []
        /// The last moment read: things of the same second stay in the file's order.
        var last = -1.0
        func moment(_ clock: Double) -> Double {
            last = last >= clock && last < clock + 1 ? last + 0.0001 : clock
            return last
        }
        while let line = lines.popFirst() {
            if title.isEmpty, turns.isEmpty, line.hasPrefix("# ") {
                title = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else if let (label, clock) = Self.turn(line) {
                turns.append(.init(label: label, start: moment(clock), text: ""))
            } else if let (path, clock) = Self.picture(line) {
                shots.append(.init(start: moment(clock), path: path, text: Self.screenText(&lines)))
            } else if turns.isEmpty {
                before.append(line)
            } else {
                turns[turns.count - 1].text += line + "\n"
            }
        }
        preface = before.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        transcript = MeetingTranscript(turns: turns, shots: shots)
    }

    // MARK: Changes to the file, and to nothing else in it

    /// The file with another title.
    public static func retitled(_ markdown: String, to title: String) -> String {
        let title = title.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        var lines = markdown.components(separatedBy: "\n")
        var from = 0
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { from = end + 1 }
        let firstTurn = lines[from...].firstIndex { turn($0) != nil } ?? lines.endIndex
        if let index = lines[from..<firstTurn].firstIndex(where: { $0.hasPrefix("# ") }) {
            lines[index] = "# \(title)"
        } else {
            lines.insert(contentsOf: ["# \(title)", ""], at: from)
        }
        return lines.joined(separator: "\n")
    }

    /// The file with a field of its front matter set, or taken out with nil. Without front matter it gets one.
    public static func setting(_ key: String, to value: String?, in markdown: String) -> String {
        var lines = markdown.components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else {
            return value.map { "---\n\(key): \($0)\n---\n\n" + markdown } ?? markdown
        }
        if let index = lines[1..<end].firstIndex(where: { $0.hasPrefix(key + ":") }) {
            if let value { lines[index] = "\(key): \(value)" } else { lines.remove(at: index) }
        } else if let value {
            lines.insert("\(key): \(value)", at: end)
        }
        // Nothing left in it: it goes, as it came.
        if lines.count > 1, lines[1] == "---" { lines.removeFirst(lines.count > 2 && lines[2].isEmpty ? 3 : 2) }
        return lines.joined(separator: "\n")
    }

    /// The file with the turns of one speaker under another label.
    public static func relabelled(_ markdown: String, from: String, to: String) -> String {
        markdown.components(separatedBy: "\n")
            .map { line in turn(line)?.label == from ? "**\(to)**" + line.dropFirst(from.count + 4) : line }
            .joined(separator: "\n")
    }

    /// The file without a picture and the text read in it.
    public static func removing(shot path: String, from markdown: String) -> String {
        let windows = markdown.contains("\r\n")
        var lines = (windows ? markdown.replacingOccurrences(of: "\r\n", with: "\n") : markdown).components(separatedBy: "\n")[...]
        var out: [String] = [], found = false
        while let line = lines.popFirst() {
            guard picture(line)?.path == path else { out.append(line); continue }
            found = true
            _ = screenText(&lines)
            // The empty line that kept it apart goes with it.
            if out.last?.isEmpty != false, lines.first?.isEmpty == true { lines.removeFirst() }
        }
        return found ? out.joined(separator: windows ? "\r\n" : "\n") : markdown
    }

    /// The file with some sentences of a turn written anew. `texts` are all the sentences of the turn, in order, as they are in the file; nil when they
    /// are not there any more: it was changed elsewhere.
    public static func rewording(turn number: Int, _ texts: [(old: String, new: String)], in markdown: String) -> String? {
        let windows = markdown.contains("\r\n")
        let whole = windows ? markdown.replacingOccurrences(of: "\r\n", with: "\n") : markdown
        var from = whole.startIndex, count = -1, body: Range<String.Index>?
        // The turns with something said, as the transcript counts them.
        while from < whole.endIndex {
            let end = whole[from...].firstIndex(of: "\n") ?? whole.endIndex
            let next = end < whole.endIndex ? whole.index(after: end) : end
            if turn(String(whole[from..<end])) != nil {
                if count == number, let open = body { body = open.lowerBound..<from; break }
                var ahead = next
                while ahead < whole.endIndex, whole[ahead].isWhitespace { ahead = whole.index(after: ahead) }
                let line = whole[ahead...].prefix { $0 != "\n" }
                if !line.isEmpty, turn(String(line)) == nil { count += 1 }
                if count == number, body == nil { body = next..<whole.endIndex }
            }
            from = next
        }
        guard let body else { return nil }
        var out = String(whole[..<body.lowerBound]), at = body.lowerBound
        for text in texts {
            guard let place = whole.range(of: text.old, range: at..<body.upperBound) else { return nil }
            out += whole[at..<place.lowerBound] + text.new
            at = place.upperBound
        }
        out += whole[at...]
        return windows ? out.replacingOccurrences(of: "\n", with: "\r\n") : out
    }

    // MARK: The pieces of a file

    /// `key: value`, one a line; the lines of a longer value are joined to it.
    static func fields(_ lines: ArraySlice<String>) -> [Field] {
        var out: [Field] = []
        for line in lines {
            if let colon = line.firstIndex(of: ":"), let first = line.first, !first.isWhitespace, first != "-", first != "#" {
                let key = String(line[..<colon])
                guard !out.contains(where: { $0.key == key }) else { continue }
                var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if value.count >= 2, let quote = value.first, quote == "\"" || quote == "'", value.last == quote { value = String(value.dropFirst().dropLast()) }
                out.append(Field(key: key, value: value))
            } else if !out.isEmpty, !line.hasPrefix("#") {
                var more = line.trimmingCharacters(in: .whitespaces)
                if more.hasPrefix("- ") { more = String(more.dropFirst(2)) }
                guard !more.isEmpty else { continue }
                out[out.count - 1].value += (out[out.count - 1].value.isEmpty ? "" : ", ") + more
            }
        }
        return out
    }

    /// `**Anna** · 3:12`
    static func turn(_ line: String) -> (label: String, start: Double)? {
        guard line.hasPrefix("**"), let end = line.range(of: "** · ", options: .backwards), end.lowerBound > line.index(line.startIndex, offsetBy: 2),
              let start = seconds(line[end.upperBound...]) else { return nil }
        return (String(line[line.index(line.startIndex, offsetBy: 2)..<end.lowerBound]), start)
    }

    /// `![Shared screen · 3:12](folder/3-12.avif)`
    static func picture(_ line: String) -> (path: String, start: Double)? {
        guard line.hasPrefix("!["), line.hasSuffix(")"), let middle = line.range(of: "]("),
              let dot = line.range(of: " · ", options: .backwards, range: line.startIndex..<middle.lowerBound),
              let start = seconds(line[dot.upperBound..<middle.lowerBound]) else { return nil }
        let link = String(line[middle.upperBound...].dropLast())
        let path = link.removingPercentEncoding ?? link
        // Only a picture of the note's own folder.
        guard !path.hasPrefix("/"), !path.contains("://"), !path.split(separator: "/").contains("..") else { return nil }
        return (path, start)
    }

    /// The folded text after a picture, when there is one; in a comment in the notes of the first days.
    private static func screenText(_ lines: inout ArraySlice<String>) -> [String] {
        guard let open = lines.firstIndex(where: { !$0.isEmpty }) else { return [] }
        let folded = lines[open].hasPrefix("<details>")
        guard folded || lines[open].hasPrefix("<!--"), let close = lines[open...].firstIndex(of: folded ? "</details>" : "-->") else { return [] }
        let text = lines[(open + 1)..<close]
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "&lt;", with: "<") }
            .filter { !$0.isEmpty }
        lines = lines[(close + 1)...]
        return text
    }

    /// `m:ss` or `h:mm:ss`.
    private static func seconds(_ clock: Substring) -> Double? {
        let parts = clock.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 2 || parts.count == 3, !parts.contains(where: { $0 == nil || $0! < 0 }) else { return nil }
        return Double(parts.reduce(0) { $0 * 60 + $1! })
    }

    private static func date(_ text: String) -> Date? { ISO8601DateFormatter().date(from: text) }
}

extension MeetingTranscript {
    /// A turn as a file has it.
    struct SavedTurn: Sendable, Equatable {
        var label: String
        var start: Double
        var text: String
    }

    /// When the last thing was said or shown: a sentence is known by its start, so its words are counted at the pace of speech.
    public var lastMoment: Double {
        max(lines.map { $0.start + Double(Self.count($0.text)) / Self.pace }.max() ?? 0, shots.last?.start ?? 0)
    }

    /// Words a second.
    static let pace = 2.4

    /// The words said, in the sentences that are final.
    public var words: Int { lines.reduce(0) { $0 + ($1.final ? Self.count($1.text) : 0) } }

    static func count(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }

    /// Everyone who speaks, in the order they first do.
    public var speakers: [Speaker] {
        turns.reduce(into: []) { if !$0.contains($1.speaker) { $0.append($1.speaker) } }
    }

    /// A slice of a note's time: how much was said in it, and by whom.
    public struct Slice: Sendable, Equatable {
        /// Against the slice where most was said, 0...1.
        public var amount = 0.0
        /// Who said most of it, by their place in `speakers`; nil in silence.
        public var speaker: Int?
        /// How much each one said, on the measure of `amount`: together they make it.
        public var parts: [Int: Double] = [:]
    }

    /// The shape of a note: its time in `count` equal slices. A sentence is known by its start, so its words are spread from there at
    /// the pace of speech, up to the next one.
    public func slices(_ count: Int, duration: Double) -> [Slice] {
        guard count > 0, duration > 0 else { return [] }
        let turns = turns
        var order: [Speaker] = []
        var said: [(start: Double, words: Double, speaker: Int)] = []
        for turn in turns {
            let place = order.firstIndex(of: turn.speaker) ?? order.count
            if place == order.count { order.append(turn.speaker) }
            for line in turn.lines { said.append((line.start, Double(Self.count(line.text)), place)) }
        }
        said.sort { $0.start < $1.start }
        var amounts = [[Int: Double]](repeating: [:], count: count)
        let wide = duration / Double(count)
        for (index, item) in said.enumerated() where item.words > 0 && item.start < duration {
            let next = index + 1 < said.count ? said[index + 1].start : duration
            let end = min(duration, max(item.start + 0.5, min(next, item.start + item.words / Self.pace)))
            let first = min(count - 1, Int(item.start / wide)), last = min(count - 1, Int(end / wide))
            for slice in first...max(first, last) {
                let shared = min(end, Double(slice + 1) * wide) - max(item.start, Double(slice) * wide)
                if shared > 0 { amounts[slice][item.speaker, default: 0] += item.words * shared / (end - item.start) }
            }
        }
        let most = amounts.map { $0.values.reduce(0, +) }.max() ?? 0
        guard most > 0 else { return [Slice](repeating: Slice(), count: count) }
        return amounts.map { slice in
            Slice(amount: slice.values.reduce(0, +) / most, speaker: slice.max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key,
                  parts: slice.mapValues { $0 / most })
        }
    }
}
