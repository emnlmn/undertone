import Foundation

/// More of a note, from a recording read apart: its turns go after what the file has, and nothing that is there is written again. Pure.
extension SavedNote {
    /// `piece` counts its times from its own start, and lasts `length` seconds. A name goes on being that person; a voice with only a number gets
    /// one the note does not have, for nobody knows that it is one of those already there.
    public static func continuing(_ markdown: String, with piece: MeetingTranscript, lasting length: Double) -> String {
        let note = SavedNote(markdown: markdown), offset = note.length
        let last = note.transcript.speakers.compactMap { if case .voice(let number) = $0 { number } else { nil } }.max() ?? 0
        var numbers: [MeetingTranscript.Speaker: Int] = [:]
        func label(_ turn: MeetingTranscript.Turn) -> String {
            switch turn.speaker {
            case .named, .me: return turn.speaker.label
            // Not told apart: as in any other note.
            case .them where turn.voice == nil: return turn.speaker.label
            case .them, .voice:
                let number = numbers[turn.speaker] ?? last + numbers.count + 1
                numbers[turn.speaker] = number
                return MeetingTranscript.Speaker.voice(number).label
            }
        }
        var said = piece
        said.keepFinal()
        var labels = note.transcript.speakers.map(\.label), added = ""
        for turn in said.turns {
            let label = label(turn)
            labels.append(label)
            added += "\n**\(label)** · \(MeetingTranscript.clock(offset + turn.start))\n" + turn.lines.map(\.text).joined(separator: " ") + "\n"
        }
        guard !added.isEmpty else { return markdown }
        let windows = markdown.contains("\r\n")
        let whole = windows ? markdown.replacingOccurrences(of: "\r\n", with: "\n") : markdown
        var text = whole + (whole.hasSuffix("\n") ? "" : "\n") + added
        if !note.fields.isEmpty {
            let total = offset + length
            if let started = note.started, let ended = note.ended, ended < started.addingTimeInterval(total) {
                let f = ISO8601DateFormatter()
                f.timeZone = .current
                text = setting("ended", to: f.string(from: started.addingTimeInterval(total)), in: text)
            }
            text = setting("duration", to: String(Int(total.rounded())), in: text)
            if note["format"] == "1", labels.contains(where: { $0 != "You" && $0 != "Them" }) { text = setting("format", to: "2", in: text) }
        }
        return windows ? text.replacingOccurrences(of: "\n", with: "\r\n") : text
    }

    /// Where more of it begins: after its recorded time, and after its last words in a file that says less.
    public var length: Double { max(duration, transcript.lines.last?.start ?? 0, transcript.shots.last?.start ?? 0) }
}
