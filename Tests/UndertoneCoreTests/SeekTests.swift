import Foundation
import Testing
@testable import UndertoneCore

@Suite("The search over everything")
struct SeekTests {
    private func score(_ query: String, _ text: String, about: String = "") -> Int? {
        Seek(query).match(.init(text, about: about, date: .now))?.score
    }

    @Test("Nothing typed finds nothing")
    func empty() { #expect(Seek("  ").isEmpty); #expect(score(" ", "ciao") == nil) }

    @Test("Case and accents do not matter")
    func folded() { #expect(score("PERCHE", "Ecco perché") != nil); #expect(score("città", "la citta vecchia") != nil) }

    @Test("Every word has to be there")
    func every() { #expect(score("budget marzo", "Il budget è pronto") == nil); #expect(score("budget marzo", "A marzo chiudiamo il budget") != nil) }

    @Test("A word can be in the note's name or in who speaks, but one has to be in the text")
    func about() {
        #expect(score("sara budget", "Il budget è pronto", about: "Sara") != nil)
        #expect(score("sara", "Il budget è pronto", about: "Sara") == nil)
    }

    @Test("A whole word comes before the start of one, before the inside, and a phrase before its words apart")
    func order() throws {
        let whole = try #require(score("nota", "una nota")), start = try #require(score("nota", "un notaio")), inside = try #require(score("nota", "annotare"))
        #expect(whole > start && start > inside)
        #expect(try #require(score("nuovo logo", "il nuovo logo")) > #require(score("nuovo logo", "il logo è nuovo")))
    }

    @Test("The other ending of a word is found, and said as the text has it; a longer word that begins alike is not")
    func endings() {
        #expect(Seek("riunione").match(.init("Tutte le riunioni di oggi", date: .now))?.forms == ["riunioni"])
        #expect(Seek("contratto").match(.init("Un contrattempo", date: .now)) == nil)
        #expect(Seek("casa").match(.init("case", date: .now)) == nil)
    }

    @Test("Punctuation is not in the way")
    func punctuation() {
        #expect(Seek("appello").match(.init("L’appello, domani", date: .now))?.score == 6)
        #expect(score("v2.1", "la versione v2.1 esce") != nil)
        #expect(score("...", "ciao...") == nil)
    }
}
