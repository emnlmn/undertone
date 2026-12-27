import Foundation

/// What a note heard, line by line: the owner on the microphone ("You") and the Mac's sound ("Them"). A line is replaced by its
/// partials while its sentence is open and fixed by its final; an echo is taken out. When the voices are told apart,
/// each line has a voice, and a voice may have a name. Pure.
public struct MeetingTranscript: Sendable, Equatable {
    public enum Channel: String, Sendable, Equatable, Codable {
        case me
        case them
    }

    public struct Line: Sendable, Equatable, Identifiable {
        public var channel: Channel
        public var segment: Int
        /// Seconds from the note's start.
        public var start: Double
        public var text: String
        public var final: Bool
        /// Whose it is on its side, by the number the note gives each voice; nil when not known.
        public var voice: Int?
        /// The voices model has not come this far yet.
        public var waits = false
        /// A sentence two voices share is cut in parts, from 0.
        var part = 0

        /// The words, without the marks of what is highlighted.
        public var plain: String { Highlight.read(text).plain }

        public var id: String { "\(channel.rawValue)-\(segment)" + (part > 0 ? ".\(part)" : "") }
    }

    /// Who a turn is by, as the note writes it.
    public enum Speaker: Sendable, Hashable {
        /// The microphone, with one voice on it or not told apart.
        case me
        /// The others, not told apart; or the only one of them.
        case them
        /// One of several on a side, numbered from 1 through the whole note.
        case voice(Int)
        case named(String)

        /// As the file has it, in English whatever the interface's language.
        public var label: String {
            switch self {
            case .me: "You"
            case .them: "Them"
            case .voice(let number): "Voice \(number)"
            case .named(let name): name
            }
        }
    }

    /// Consecutive lines of one speaker, read as one turn.
    public struct Turn: Sendable, Equatable, Identifiable {
        public var channel: Channel
        public var speaker: Speaker
        /// Who speaks, to give it a name; nil for the owner alone at the microphone.
        public var voice: Int?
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
    /// The names of the voices, by the voices model's number.
    public var names: [Int: String] = [:]
    /// The voices of each side, in the order they were heard.
    private var heard: [Channel: [Int]] = [:]
    /// The number each voice is written with: it keeps it, whatever is found out later. A side has them from its second voice.
    private var numbers: [Int: Int] = [:]
    /// The voices a file has by name: they need no number, and leave none out.
    private var named: Set<Int> = []

    public init() {}

    /// A transcript as a file has it (`SavedNote`): a turn is one line, and a label says who spoke, not on which side.
    init(turns: [SavedTurn], shots: [Shot]) {
        self.shots = shots.sorted { $0.start < $1.start }
        var known: [String: Int] = [:]
        for (segment, turn) in turns.enumerated() {
            let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let mine = turn.label == Speaker.me.label
            var line = Line(channel: mine ? .me : .them, segment: segment, start: turn.start, text: text, final: true)
            if !mine, turn.label != Speaker.them.label {
                let voice = known[turn.label] ?? 1_000 + known.count
                if known[turn.label] == nil {
                    known[turn.label] = voice
                    heard[.them, default: []].append(voice)
                    if turn.label.hasPrefix("Voice "), let number = Int(turn.label.dropFirst(6)) { numbers[voice] = number } else {
                        names[voice] = turn.label
                        named.insert(voice)
                    }
                }
                line.voice = voice
            }
            insert(line)
        }
    }

    mutating func keepFinal() { lines.removeAll { !$0.final } }

    public var isEmpty: Bool { !lines.contains { $0.final } }

    /// A partial: the open sentence's text so far. Ignored once the line is final.
    /// `waits`: the voices model will say whose it is.
    public mutating func partial(_ channel: Channel, segment: Int, start: Double, text: String, waits: Bool = false) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = index(channel, segment) {
            guard !lines[index].final else { return }
            if text.isEmpty { lines.remove(at: index) } else { lines[index].text = text }
            return
        }
        guard !text.isEmpty else { return }
        insert(Line(channel: channel, segment: segment, start: start, text: text, final: false, waits: waits))
    }

    /// The sentence's last reading. Empty text takes the line out.
    public mutating func final(_ channel: Channel, segment: Int, start: Double, text: String, waits: Bool = false) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        remove(channel, segment: segment)
        guard !text.isEmpty else { return }
        insert(Line(channel: channel, segment: segment, start: start, text: text, final: true, waits: waits))
    }

    /// Whose a sentence is. One voice leaves its text as it was read; several take its place, each with its own part. None is a
    /// sentence nobody was recognised in.
    public mutating func place(_ channel: Channel = .them, segment: Int, _ pieces: [CallVoices.Piece]) {
        guard let index = index(channel, segment), lines[index].final else { return }
        for piece in pieces where !heard[channel, default: []].contains(piece.voice) { heard[channel, default: []].append(piece.voice) }
        let side = heard[channel, default: []]
        if side.count > 1 { for voice in side where numbers[voice] == nil && !named.contains(voice) { numbers[voice] = (numbers.values.max() ?? 0) + 1 } }
        let whole = lines.filter { $0.channel == channel && $0.segment == segment }
        if pieces.count <= 1, whole.count == 1 {
            lines[index].voice = pieces.first?.voice
            lines[index].waits = false
            return
        }
        guard !pieces.isEmpty else { return }
        remove(channel, segment: segment)
        for (part, piece) in pieces.enumerated() {
            insert(Line(channel: channel, segment: segment, start: piece.start, text: piece.text, final: true, voice: piece.voice, part: part))
        }
    }

    /// Whether voices were told apart, or one of the others recognised: the note's labels are then more than You and Them.
    public var hasVoices: Bool { turns.contains { $0.speaker != .me && $0.speaker != .them } }

    /// The voices heard, as they are written, in the order of their numbers. The owner alone at the microphone is not one of
    /// them: there is nobody to tell them from, and "You" says it.
    public var voices: [(voice: Int, speaker: Speaker)] {
        let sides: [Channel] = heard[.me, default: []].count > 1 ? [.me, .them] : [.them]
        return sides.flatMap { side in heard[side, default: []].map { ($0, speaker(of: $0, on: side)) } }
            .sorted { numbers[$0.0, default: .max] < numbers[$1.0, default: .max] }
    }

    private func speaker(of voice: Int, on channel: Channel) -> Speaker {
        if channel == .me, heard[.me, default: []].count < 2 { return .me }
        if let name = names[voice] { return .named(name) }
        return numbers[voice].map { .voice($0) } ?? (channel == .me ? .me : .them)
    }

    /// A picture of the shared screen, in its place by time.
    public mutating func add(_ shot: Shot) {
        let at = shots.firstIndex { $0.start > shot.start } ?? shots.count
        shots.insert(shot, at: at)
    }

    /// The text read in a picture, once it is read well: it replaces what was there.
    /// The same sentence with other marks in it.
    public mutating func reword(_ line: Line.ID, to text: String) {
        if let index = lines.firstIndex(where: { $0.id == line }) { lines[index].text = text }
    }

    /// The picture is not in the note any more, nor what was read in it; a text that comes later finds nothing to join.
    public mutating func removeShot(_ path: String) { shots.removeAll { $0.path == path } }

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
        public var speaker: Speaker
        public var voice: Int?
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
            var beat = Beat(channel: turn.channel, speaker: turn.speaker, voice: turn.voice, turnStart: turn.start, opens: true, shots: [], lines: [])
            for line in turn.lines {
                var before: [Shot] = []
                while let shot = pending.first, shot.start < line.start {
                    before.append(shot)
                    pending = pending.dropFirst()
                }
                if !before.isEmpty, !beat.lines.isEmpty {
                    out.append(beat)
                    beat = Beat(channel: turn.channel, speaker: turn.speaker, voice: turn.voice, turnStart: turn.start, opens: false, shots: [], lines: [])
                }
                beat.shots += before
                beat.lines.append(line)
            }
            out.append(beat)
        }
        if !pending.isEmpty {
            let last = out.last
            out.append(Beat(channel: last?.channel ?? .them, speaker: last?.speaker ?? .them, voice: last?.voice,
                            turnStart: last?.turnStart ?? 0, opens: false, shots: Array(pending), lines: []))
        }
        return out
    }

    /// Takes a line out: it was an echo.
    public mutating func remove(_ channel: Channel, segment: Int) {
        lines.removeAll { $0.channel == channel && $0.segment == segment }
    }

    /// What the others said within `seconds` of `time`, for the echo's second net. A line starts up to 15 s (the longest
    /// sentence) before it ends, so lines that started that much earlier count too.
    public func theirs(around time: Double, within seconds: Double = 4) -> [String] {
        lines.filter { $0.channel == .them && $0.start >= time - seconds - 15 && $0.start <= time + seconds }.map(\.text)
    }

    public var turns: [Turn] {
        var turns: [Turn] = []
        for line in lines {
            let last = turns.last
            // Until its voice is known, a sentence goes on with the one speaking on its side: most of the time it is them.
            let follows = line.waits && last?.channel == line.channel
            let speaker: Speaker = follows ? last!.speaker
                : line.voice.map { self.speaker(of: $0, on: line.channel) } ?? (line.channel == .me ? .me : .them)
            let voice = speaker == .me ? nil : line.voice
            if let last, last.channel == line.channel, last.speaker == speaker {
                turns[turns.count - 1].lines.append(line)
                if last.voice == nil { turns[turns.count - 1].voice = voice }
            } else {
                turns.append(Turn(channel: line.channel, speaker: speaker, voice: voice, start: line.start, lines: [line]))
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
        /// The labels are more than You and Them: a voice's number, or a name.
        public var voices: Bool
        /// Kept above the others in the list. Written only when it is.
        public var pinned: Bool
        /// Seconds recorded, when they are not all of those from its start to its end: a note taken up again another time.
        public var duration: Double?

        public init(started: Date, ended: Date?, timeZone: TimeZone = .current, voices: Bool = false, pinned: Bool = false,
                    duration: Double? = nil) {
            self.duration = duration
            self.voices = voices
            self.pinned = pinned
            self.started = started
            self.ended = ended
            self.timeZone = timeZone
        }

        /// The version of the note's layout, for a program that imports notes: raised when what it reads changes. 1 has only
        /// You and Them as labels; 2 also "Voice 2" and names.
        public var format: Int { voices ? 2 : 1 }

        /// `format`, `status: recording` or `status: ended`, the times in ISO 8601 with their offset, the duration in whole seconds.
        public var yaml: String {
            let f = ISO8601DateFormatter()
            f.timeZone = timeZone
            f.formatOptions = [.withInternetDateTime]
            var out = "---\nformat: \(format)\n"
            out += "status: \(ended == nil ? "recording" : "ended")\n"
            out += "started: \(f.string(from: started))\n"
            if let ended {
                out += "ended: \(f.string(from: ended))\n"
                out += "duration: \(max(0, Int((duration ?? ended.timeIntervalSince(started)).rounded())))\n"
            }
            if pinned { out += "pinned: true\n" }
            return out + "---\n"
        }
    }

    /// The note as Markdown: the header when given, a title, then each turn with its speaker and time, and the pictures of
    /// the shared screen where they were taken. Only final lines.
    /// `extras`: what the owner or an agent put in the file, written back as it was.
    public func markdown(title: String, header: Header? = nil, extras: NoteExtras = .init()) -> String {
        var out = (header.map { extras.adding(to: $0.yaml) + "\n" } ?? "") + "# \(title)\n"
        if !extras.preface.isEmpty { out += "\n\(extras.preface)\n" }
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
            out += "\n**\(turn.speaker.label)** · \(Self.clock(turn.start))\n"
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
