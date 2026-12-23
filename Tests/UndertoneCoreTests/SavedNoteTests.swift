import Foundation
import Testing
@testable import UndertoneCore

@Suite struct SavedNoteTests {
    let started = Date(timeIntervalSince1970: 1_766_000_000)

    /// A note with all a note can have: voices, a name, pictures with text, a sentence on more lines.
    func full() -> String {
        var t = MeetingTranscript()
        t.final(.me, segment: 0, start: 2.4, text: "Can you see it?")
        t.add(.init(start: 2.1, path: "2026-12-18 11.45.18/0-02.png", text: ["a < b", "Second line"]))
        for (i, voice) in [7, 8, 7].enumerated() {
            t.final(.them, segment: i, start: Double(i) * 30 + 10, text: "Sentence \(i).\n- one\n- two")
            t.place(segment: i, [.init(voice: voice, start: Double(i) * 30 + 10, text: "Sentence \(i).\n- one\n- two")])
        }
        t.names[8] = "Anna"
        t.add(.init(start: 3700, path: "2026-12-18 11.45.18/61-40.avif", text: []))
        return t.markdown(title: "Review", header: .init(started: started, ended: started.addingTimeInterval(3720), voices: true))
    }

    @Test func aNoteWrittenAgainIsTheSameFile() {
        let text = full()
        let note = SavedNote(markdown: text)
        #expect(note.transcript.markdown(title: note.title, header: .init(started: note.started!, ended: note.ended, voices: note.transcript.hasVoices)) == text)
        #expect(note.duration == 3720)
        #expect(!note.open)
        #expect(note.preface.isEmpty)
        #expect(note.transcript.speakers == [.me, .voice(1), .named("Anna")])
        #expect(note.transcript.shots.first?.text == ["a < b", "Second line"])
    }

    @Test func theFirstVersionsHaveNoFrontMatter() {
        let note = SavedNote(markdown: "# Note · 14 December, 17:33\n\n**Them** · 0:53\nOk, let's try.\n\n**You** · 1:02:03\nYes.\n")
        #expect(note.fields.isEmpty)
        #expect(note.title == "Note · 14 December, 17:33")
        #expect(note.transcript.turns.map(\.start) == [53, 3723])
        #expect(note.duration == 3723 + 1 / 2.4)
    }

    @Test func theOwnersFieldsAndWordsAreKept() {
        let note = SavedNote(markdown: "---\nstatus: recording\nproject: \"Atlas: two\"\ntags:\n  - sales\n  - demo\n---\n\nTo call back.\n\n# Call\n\n**You** · 0:01\nHello.\n\nA line of mine.\n")
        #expect(note.open)
        #expect(note["project"] == "Atlas: two")
        #expect(note["tags"] == "sales, demo")
        #expect(note.title == "Call")
        #expect(note.preface == "To call back.")
        #expect(note.transcript.lines.first?.text == "Hello.\n\nA line of mine.")
    }

    @Test func aPictureFromOutsideTheNotesIsNotOne() {
        for path in ["../../secret.png", "/etc/a.png", "https://example.com/a.png"] {
            #expect(SavedNote(markdown: "# A\n\n![Shared screen · 0:02](\(path))\n").transcript.shots.isEmpty)
        }
    }

    @Test func theScreenTextOfTheFirstDaysIsNotSpeech() {
        let note = SavedNote(markdown: "# A\n\n**You** · 0:01\nHi.\n\n![Shared screen · 0:02](a/0-02.png)\n<!-- Text on the screen:\nOne\nTwo\n-->\n")
        #expect(note.transcript.shots.first?.text == ["One", "Two"])
        #expect(note.transcript.lines.map(\.text) == ["Hi."])
    }

    @Test func aTitleChangesOnlyItsLine() {
        let text = full()
        #expect(SavedNote.retitled(text, to: "Plan\nB ") == text.replacingOccurrences(of: "# Review", with: "# Plan B"))
        let bare = SavedNote.retitled("---\nformat: 1\n---\n**You** · 0:01\n# not a title\n", to: "New")
        #expect(SavedNote(markdown: bare).title == "New")
        #expect(bare.contains("# not a title"))
    }

    @Test func aFieldIsSetAndTakenOutAndNothingElseMoves() {
        let text = full()
        let pinned = SavedNote.setting("pinned", to: "true", in: text)
        #expect(SavedNote(markdown: pinned).pinned)
        #expect(pinned.contains("duration: 3720\npinned: true\n---\n"))
        #expect(SavedNote.setting("pinned", to: nil, in: pinned) == text)
        let old = "# A\n\n**You** · 0:01\nHi.\n"
        #expect(SavedNote.setting("pinned", to: nil, in: old) == old)
        let kept = SavedNote.setting("pinned", to: "true", in: old)
        #expect(SavedNote(markdown: kept).title == "A")
        #expect(SavedNote.setting("pinned", to: nil, in: kept) == old)
        #expect(MeetingTranscript.Header(started: started, ended: nil, pinned: true).yaml.hasSuffix("pinned: true\n---\n"))
    }

    @Test func tagsAreReadHoweverTheyAreWritten() {
        for list in ["tags: [sales, \"demo\"]", "tags: sales, demo", "tags:\n  - sales\n  - '#demo'"] {
            #expect(SavedNote(markdown: "---\n\(list)\n---\n# A\n").tags == ["sales", "demo"])
        }
    }

    @Test func aNameChangesOnlyTheLabels() {
        let text = "# A\n\n**Voice 1** · 0:01\nI said **Voice 1** · once\n\n**Voice 10** · 0:09\nNo.\n"
        #expect(SavedNote.relabelled(text, from: "Voice 1", to: "Anna") == "# A\n\n**Anna** · 0:01\nI said **Voice 1** · once\n\n**Voice 10** · 0:09\nNo.\n")
    }

    @Test func theShapeSaysWhoSpokeWhen() {
        var t = MeetingTranscript()
        t.final(.me, segment: 0, start: 0, text: "one two three four")
        t.final(.them, segment: 0, start: 50, text: "one two three four five six seven eight")
        let slices = t.slices(10, duration: 100)
        #expect(slices.map(\.speaker) == [0, nil, nil, nil, nil, 1, nil, nil, nil, nil])
        #expect(slices[5].amount == 1)
        #expect(slices[0].amount == 0.5)
        #expect(t.slices(0, duration: 10).isEmpty)
        // Both in one slice: it is of who said more, and has the part of each.
        let one = t.slices(1, duration: 100)[0]
        #expect(one.speaker == 1 && one.amount == 1)
        #expect(abs(one.parts[0]! - 1.0 / 3) < 0.001 && abs(one.parts[1]! - 2.0 / 3) < 0.001)
        #expect(MeetingTranscript().slices(3, duration: 10) == [.init(), .init(), .init()])
    }

    @Test func damagedFilesDoNotCrash() {
        for text in ["", "---", "---\n---", "---\n:\n---\n", "****  · 0:01", "**a** · x", "![](", "![Shared screen · 0:02](a.png)\n<details>\nx", "**You** · 0:01"] {
            _ = SavedNote(markdown: text)
        }
    }

    @Test func aPictureGoesWithItsTextAndNothingElse() {
        let text = full(), path = "2026-12-18 11.45.18/0-02.png"
        let after = SavedNote.removing(shot: path, from: text), note = SavedNote(markdown: after)
        #expect(!after.contains("0-02.png") && !after.contains("Second line") && !after.contains("a &lt; b"))
        #expect(note.transcript.shots.map(\.path) == ["2026-12-18 11.45.18/61-40.avif"])
        #expect(note.transcript.lines.map(\.text) == SavedNote(markdown: text).transcript.lines.map(\.text))
        var t = SavedNote(markdown: text).transcript
        t.removeShot(path)
        #expect(t.markdown(title: note.title, header: .init(started: note.started!, ended: note.ended, voices: t.hasVoices)) == after)
        #expect(SavedNote.removing(shot: "other.png", from: text) == text)
        let windows = text.replacingOccurrences(of: "\n", with: "\r\n")
        #expect(SavedNote.removing(shot: path, from: windows) == after.replacingOccurrences(of: "\n", with: "\r\n"))
    }
}
