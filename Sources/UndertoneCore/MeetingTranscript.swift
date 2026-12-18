import Foundation

/// What a note heard, line by line: the owner on the microphone ("You") and the Mac's sound ("Them"). A line is replaced by its
/// partials while its sentence is open and fixed by its final; an echo is taken out. Pure.
public struct MeetingTranscript: Sendable, Equatable {
    public enum Channel: String, Sendable, Equatable, Codable {
        case me
        case them

        public var label: String { self == .me ? "You" : "Them" }
    }

    public struct Line: Sendable, Equatable, Identifiable {
        public var channel: Channel
        public var segment: Int
        /// Seconds from the note's start.
        public var start: Double
        public var text: String
        public var final: Bool

        public var id: String { "\(channel.rawValue)-\(segment)" }
    }

    /// Consecutive lines of one speaker, read as one turn.
    public struct Turn: Sendable, Equatable, Identifiable {
        public var channel: Channel
        public var start: Double
        public var lines: [Line]
        public var id: String { lines[0].id }
    }

    /// A picture of the shared screen, kept beside the note.
    public struct Shot: Sendable, Equatable {
        /// Seconds from the note's start.
        public var start: Double
        /// The picture's path from the note's folder, as a Markdown link takes it.
        public var path: String
        /// The text read in it, for search and for an AI reading the note; hidden when the note is shown.
        public var text: [String]

        public init(start: Double, path: String, text: [String]) {
            self.start = start
            self.path = path
            self.text = text
        }
    }

    public private(set) var lines: [Line] = []
    public private(set) var shots: [Shot] = []

    public init() {}

    public var isEmpty: Bool { !lines.contains { $0.final } }

    /// A partial: the open sentence's text so far. Ignored once the line is final.
    public mutating func partial(_ channel: Channel, segment: Int, start: Double, text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = index(channel, segment) {
            guard !lines[index].final else { return }
            if text.isEmpty { lines.remove(at: index) } else { lines[index].text = text }
            return
        }
        guard !text.isEmpty else { return }
        insert(Line(channel: channel, segment: segment, start: start, text: text, final: false))
    }

    /// The sentence's last reading. Empty text takes the line out.
    public mutating func final(_ channel: Channel, segment: Int, start: Double, text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = index(channel, segment) { lines.remove(at: index) }
        guard !text.isEmpty else { return }
        insert(Line(channel: channel, segment: segment, start: start, text: text, final: true))
    }

    /// A picture of the shared screen, in its place by time.
    public mutating func add(_ shot: Shot) {
        let at = shots.firstIndex { $0.start > shot.start } ?? shots.count
        shots.insert(shot, at: at)
    }

    /// The text read in a picture, once it is read well: it replaces what was there.
    public mutating func setText(_ text: [String], forShot path: String) {
        guard let index = shots.firstIndex(where: { $0.path == path }) else { return }
        shots[index].text = text
    }

    /// What the note shows, in order: each turn, and each picture where it was taken, before the turn that follows it.
    public enum Entry: Sendable, Equatable, Identifiable {
        case turn(Turn)
        case shot(Shot)

        public var id: String {
            switch self {
            case .turn(let turn): "turn-" + turn.id
            case .shot(let shot): "shot-" + shot.path
            }
        }

        /// Seconds from the note's start.
        public var start: Double {
            switch self {
            case .turn(let turn): turn.start
            case .shot(let shot): shot.start
            }
        }
    }

    public var entries: [Entry] {
        var out: [Entry] = []
        var pending = shots[...]
        for turn in turns {
            while let shot = pending.first, shot.start < turn.start {
                out.append(.shot(shot))
                pending = pending.dropFirst()
            }
            out.append(.turn(turn))
        }
        out += pending.map(Entry.shot)
        return out
    }

    /// A stretch of one turn, as the note shows it: the pictures shown just before it, then its sentences until the next
    /// picture. A turn is cut where a picture came, so a picture sits at the sentence it was shown at even in an hour-long
    /// turn, and pictures shown between the same two sentences stay together. Pictures after the last sentence make a last
    /// stretch with no sentence.
    public struct Beat: Sendable, Equatable, Identifiable {
        public var channel: Channel
        /// The turn's start: shown over the turn's first stretch only.
        public var turnStart: Double
        /// Whether it opens its turn.
        public var opens: Bool
        public var shots: [Shot]
        public var lines: [Line]

        public var id: String { lines.first.map { "line-" + $0.id } ?? "shots-" + (shots.first?.path ?? "") }
        /// Seconds from the note's start: its first sentence, or its first picture.
        public var start: Double { lines.first?.start ?? shots.first?.start ?? turnStart }
    }

    public var beats: [Beat] {
        var out: [Beat] = []
        var pending = shots[...]
        for turn in turns {
            var beat = Beat(channel: turn.channel, turnStart: turn.start, opens: true, shots: [], lines: [])
            for line in turn.lines {
                var before: [Shot] = []
                while let shot = pending.first, shot.start < line.start {
                    before.append(shot)
                    pending = pending.dropFirst()
                }
                if !before.isEmpty, !beat.lines.isEmpty {
                    out.append(beat)
                    beat = Beat(channel: turn.channel, turnStart: turn.start, opens: false, shots: [], lines: [])
                }
                beat.shots += before
                beat.lines.append(line)
            }
            out.append(beat)
        }
        if !pending.isEmpty {
            let last = out.last
            out.append(Beat(channel: last?.channel ?? .them, turnStart: last?.turnStart ?? 0, opens: false,
                            shots: Array(pending), lines: []))
        }
        return out
    }

    /// Takes a line out: it was an echo.
    public mutating func remove(_ channel: Channel, segment: Int) {
        if let index = index(channel, segment) { lines.remove(at: index) }
    }

    /// What the others said within `seconds` of `time`, for the echo's second net. A line starts up to 15 s (the longest
    /// sentence) before it ends, so lines that started that much earlier count too.
    public func theirs(around time: Double, within seconds: Double = 4) -> [String] {
        lines.filter { $0.channel == .them && $0.start >= time - seconds - 15 && $0.start <= time + seconds }.map(\.text)
    }

    public var turns: [Turn] {
        var turns: [Turn] = []
        for line in lines {
            if let last = turns.last, last.channel == line.channel {
                turns[turns.count - 1].lines.append(line)
            } else {
                turns.append(Turn(channel: line.channel, start: line.start, lines: [line]))
            }
        }
        return turns
    }

    /// What a program reading the note needs without guessing: when it began and ended, in the zone it was taken in, and
    /// whether it is still being written. Written as YAML front matter, before the title.
    public struct Header: Sendable, Equatable {
        public var started: Date
        /// Nil while the note is being taken, and in a note whose app stopped before it ended.
        public var ended: Date?
        public var timeZone: TimeZone

        public init(started: Date, ended: Date?, timeZone: TimeZone = .current) {
            self.started = started
            self.ended = ended
            self.timeZone = timeZone
        }

        /// The version of the note's layout, for a program that imports notes: raised when what it reads changes.
        public static let format = 1

        /// `format`, `status: recording` or `status: ended`, the times in ISO 8601 with their offset, the duration in whole seconds.
        public var yaml: String {
            let f = ISO8601DateFormatter()
            f.timeZone = timeZone
            f.formatOptions = [.withInternetDateTime]
            var out = "---\nformat: \(Self.format)\n"
            out += "status: \(ended == nil ? "recording" : "ended")\n"
            out += "started: \(f.string(from: started))\n"
            if let ended {
                out += "ended: \(f.string(from: ended))\n"
                out += "duration: \(max(0, Int(ended.timeIntervalSince(started).rounded())))\n"
            }
            return out + "---\n"
        }
    }

    /// The note as Markdown: the header when given, a title, then each turn with its speaker and time, and the pictures of
    /// the shared screen where they were taken. Only final lines.
    public func markdown(title: String, header: Header? = nil) -> String {
        var out = (header.map { $0.yaml + "\n" } ?? "") + "# \(title)\n"
        var final = self
        final.lines = lines.filter(\.final)
        var pending = shots[...]
        func pictures(before time: Double) {
            while let shot = pending.first, shot.start < time {
                out += "\n" + Self.markdown(shot) + "\n"
                pending = pending.dropFirst()
            }
        }
        for turn in final.turns {
            pictures(before: turn.start)
            out += "\n**\(turn.channel.label)** · \(Self.clock(turn.start))\n"
            out += turn.lines.map(\.text).joined(separator: " ") + "\n"
        }
        pictures(before: .infinity)
        return out
    }

    /// `![Shared screen · 3:12](folder/3-12.avif)`, then the text read in it, folded: Obsidian, GitHub and most previews show
    /// "Text on the screen" to open, and search and an AI read it all.
    static func markdown(_ shot: Shot) -> String {
        let link = shot.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? shot.path
        var out = "![Shared screen · \(clock(shot.start))](\(link))"
        let text = shot.text
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "<", with: "&lt;") }
            .filter { !$0.isEmpty }
        if !text.isEmpty {
            out += "\n\n<details><summary>Text on the screen</summary>\n\n" + text.joined(separator: "  \n") + "\n\n</details>"
        }
        return out
    }

    /// m:ss, or h:mm:ss from an hour.
    public static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    private func index(_ channel: Channel, _ segment: Int) -> Int? {
        lines.firstIndex { $0.channel == channel && $0.segment == segment }
    }

    private mutating func insert(_ line: Line) {
        let at = lines.firstIndex { $0.start > line.start } ?? lines.count
        lines.insert(line, at: at)
    }
}
