import Foundation

/// The stretches of a note a search looks in: its name, the people and tags it is filed under, the owner's words before the
/// transcript, each stretch of speech and each picture of a shared screen. The search in the window and an agent's share them.
public enum NotePassages {
    public enum Place: Sendable, Equatable {
        case title
        /// A person in it, or a tag.
        case about
        case preface
        case said(speaker: MeetingTranscript.Speaker, start: Double, beat: String)
        case slide(path: String, start: Double)
    }

    /// `title`: what the note goes by in the list. `named`: the owner gave it; a note without a name goes by its first words, which
    /// are found where they were said. `gone`: a deleted note, found by its first words too. `shown`: a speaker as the reader calls them.
    public static func of(_ note: SavedNote, title: String, named: Bool, gone: Bool = false, date: Date,
                          shown: (MeetingTranscript.Speaker) -> String) -> [(place: Place, passage: Seek.Passage)] {
        let about = note.people + note.tags
        var out: [(Place, Seek.Passage)] = []
        if named || gone { out.append((.title, .init(title, about: about.joined(separator: " "), date: date))) }
        for word in about { out.append((.about, .init(word, about: title, date: date))) }
        if !note.preface.isEmpty { out.append((.preface, .init(note.preface, date: date))) }
        for beat in note.transcript.beats where !beat.lines.isEmpty {
            out.append((.said(speaker: beat.speaker, start: beat.start, beat: beat.id),
                        .init(beat.lines.map(\.plain).joined(separator: " "), about: title + " " + shown(beat.speaker), date: date)))
        }
        for shot in note.transcript.shots where !shot.text.isEmpty {
            out.append((.slide(path: shot.path, start: shot.start), .init(shot.text.joined(separator: " "), about: title, date: date)))
        }
        return out
    }
}
