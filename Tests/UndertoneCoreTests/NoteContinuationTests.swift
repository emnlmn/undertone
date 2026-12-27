import Foundation
import Testing
@testable import UndertoneCore

@Suite struct NoteContinuationTests {
    private let note = """
    ---
    format: 1
    status: ended
    started: 2026-11-05T10:00:00Z
    ended: 2026-11-05T10:01:00Z
    duration: 60
    client: Rossi
    ---

    # Call

    My own words.

    **You** · 0:00
    Hello.

    """

    private func piece(_ voices: [(Int, String)]) -> MeetingTranscript {
        var t = MeetingTranscript()
        for (index, item) in voices.enumerated() {
            t.final(.them, segment: index, start: Double(index) * 5, text: item.1)
            t.place(segment: index, [.init(voice: item.0, start: Double(index) * 5, text: item.1)])
        }
        return t
    }

    @Test func goesAfterWhatIsThereAndTouchesNothingElse() {
        let out = SavedNote.continuing(note, with: piece([(0, "One."), (1, "Two.")]), lasting: 30)
        let body = note.components(separatedBy: "\n---\n")[1]
        #expect(out.contains(body))
        #expect(out.hasSuffix("\n**Voice 1** · 1:00\nOne.\n\n**Voice 2** · 1:05\nTwo.\n"))
        let read = SavedNote(markdown: out)
        #expect(read.duration == 90)
        #expect(read["client"] == "Rossi")
        #expect(read["format"] == "2")
        #expect(read.ended == ISO8601DateFormatter().date(from: "2026-11-05T10:01:30Z"))
    }

    @Test func aVoiceWithNoNameIsNotOneAlreadyThere() {
        let once = SavedNote.continuing(note, with: piece([(0, "One."), (1, "Two.")]), lasting: 30)
        let twice = SavedNote.continuing(once, with: piece([(0, "Three."), (1, "Four.")]), lasting: 10)
        #expect(SavedNote(markdown: twice).transcript.speakers.map(\.label) == ["You", "Voice 1", "Voice 2", "Voice 3", "Voice 4"])
        #expect(twice.contains("**Voice 3** · 1:30"))
    }

    @Test func aNameIsTheSamePerson() {
        var named = piece([(0, "One."), (1, "Two.")])
        named.names = [0: "Anna"]
        let out = SavedNote.continuing(note + "\n**Anna** · 0:30\nHi.\n", with: named, lasting: 30)
        #expect(SavedNote(markdown: out).people == ["Anna"])
    }

    @Test func oneUnknownVoiceCanBeNamed() {
        #expect(SavedNote.continuing(note, with: piece([(0, "One.")]), lasting: 5).contains("**Voice 1** · 1:00\nOne."))
    }

    @Test func nothingSaidChangesNothing() {
        #expect(SavedNote.continuing(note, with: MeetingTranscript(), lasting: 30) == note)
    }

    @Test func aNoteReadFromItsFileGoesOnWithNewNumbers() {
        var t = SavedNote(markdown: "# A\n\n**Voice 2** · 0:00\nHi.\n\n**Anna** · 0:05\nHello.\n").transcript
        t.final(.them, segment: 1_000_000, start: 60, text: "New.")
        t.place(segment: 1_000_000, [.init(voice: 0, start: 60, text: "New.")])
        #expect(t.speakers == [.voice(2), .named("Anna"), .voice(3)])
    }

    @Test func theTimeRecordedIsNotTheTimeGoneBy() {
        let start = Date(timeIntervalSince1970: 1_766_046_424)
        let header = MeetingTranscript.Header(started: start, ended: start.addingTimeInterval(86_400), duration: 95)
        #expect(header.yaml.contains("duration: 95\n"))
    }
}
