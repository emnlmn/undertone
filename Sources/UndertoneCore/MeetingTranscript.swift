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

    public private(set) var lines: [Line] = []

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

    /// The note as Markdown: a title, then each turn with its speaker and time. Only final lines.
    public func markdown(title: String) -> String {
        var out = "# \(title)\n"
        var final = self
        final.lines = lines.filter(\.final)
        for turn in final.turns {
            out += "\n**\(turn.channel.label)** · \(Self.clock(turn.start))\n"
            out += turn.lines.map(\.text).joined(separator: " ") + "\n"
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
