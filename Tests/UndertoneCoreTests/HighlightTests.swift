import Foundation
import Testing
@testable import UndertoneCore

@Suite struct HighlightTests {
    private func place(_ words: String, in text: String) -> NSRange { (Highlight.read(text).plain as NSString).range(of: words) }

    @Test func marksAreReadAndTheRestIsLeft() {
        let (plain, marked) = Highlight.read("Il ==budget 👍== di ==marzo==, a == b == c")
        #expect(plain == "Il budget 👍 di marzo, a == b == c")
        #expect(marked.map { (plain as NSString).substring(with: $0) } == ["budget 👍", "marzo"])
        #expect(Highlight.read("a ==b").plain == "a ==b")
    }

    @Test func markingJoinsCutsAndComesBack() {
        let text = "Parliamo del budget di marzo."
        let one = Highlight.set(true, place("budget", in: text), in: text)
        #expect(one == "Parliamo del ==budget== di marzo.")
        let two = Highlight.set(true, place(" di marzo", in: one), in: one)
        #expect(two == "Parliamo del ==budget di marzo==.")
        #expect(Highlight.covers(place("get di", in: two), in: two) && !Highlight.covers(place("del budget", in: two), in: two))
        #expect(Highlight.set(false, place("di", in: "x"), in: two) == two)
        let cut = Highlight.set(false, place("get di", in: two), in: two)
        #expect(cut == "Parliamo del ==bud==get di ==marzo==.")
        #expect(Highlight.set(false, NSRange(location: 0, length: 99), in: cut) == text)
        #expect(Highlight.set(true, NSRange(location: 0, length: 9), in: "uno \n due") == "==uno== \n ==due==")
    }

    @Test func onlyTheSentenceChangesInTheFile() {
        let file = "---\nstatus: ended\n---\n\n# Titolo\n\n**You** · 0:03\nSì. Sì. Certo.\n\n**Sara** · 0:09\n\n**Sara** · 0:10\nSì.\n\n![Shared screen · 0:20](a/0-20.png)\n\n**You** · 0:30\nSì.\n"
        let note = SavedNote(markdown: file)
        #expect(note.transcript.turns.count == 3)
        #expect(SavedNote.rewording(turn: 0, [("Sì.", "Sì."), ("Sì.", "==Sì.=="), ("Certo.", "Certo.")], in: file) == file.replacingOccurrences(of: "Sì. Sì. Certo.", with: "Sì. ==Sì.== Certo."))
        #expect(SavedNote.rewording(turn: 1, [("Sì.", "==Sì.==")], in: file) == file.replacingOccurrences(of: "0:10\nSì.", with: "0:10\n==Sì.=="))
        #expect(SavedNote.rewording(turn: 2, [("Sì.", "==Sì.==")], in: file) == file.replacingOccurrences(of: "0:30\nSì.", with: "0:30\n==Sì.=="))
        #expect(SavedNote.rewording(turn: 1, [("Altro", "x")], in: file) == nil && SavedNote.rewording(turn: 3, [("Sì.", "x")], in: file) == nil)
        let windows = file.replacingOccurrences(of: "\n", with: "\r\n")
        #expect(SavedNote.rewording(turn: 1, [("Sì.", "==Sì.==")], in: windows)?.contains("0:10\r\n==Sì.==\r\n") == true)
    }
}
