import Testing
@testable import UndertoneCore

@Suite struct TurnsTests {
    /// Words of half a second each, one after the other from 0.
    private func words(_ text: String) -> [Turns.Word] {
        text.split(separator: " ").enumerated().map { Turns.Word(String($1), start: Double($0) / 2, end: Double($0 + 1) / 2) }
    }

    @Test func oneVoiceIsOneTurn() {
        let turns = Turns.split(words("Ci vediamo giovedì."), [.init(voice: 3, start: 0, end: 1.5)]).turns
        #expect(turns == [.init(voice: 1, text: "Ci vediamo giovedì.")])
    }

    @Test func voicesAreNumberedInTheOrderTheyAreHeard() {
        let turns = Turns.split(words("Ci vediamo giovedì? Meglio venerdì mattina. Va bene."), [
            .init(voice: 5, start: 0, end: 1.5), .init(voice: 2, start: 1.5, end: 3), .init(voice: 5, start: 3, end: 4),
        ]).turns
        #expect(turns == [
            .init(voice: 1, text: "Ci vediamo giovedì?"), .init(voice: 2, text: "Meglio venerdì mattina."),
            .init(voice: 1, text: "Va bene."),
        ])
    }

    @Test func aVoiceHeardForLessThanASecondIsNotAPerson() {
        let turns = Turns.split(words("uno due tre quattro cinque"), [
            .init(voice: 0, start: 0, end: 1), .init(voice: 1, start: 1, end: 1.6), .init(voice: 0, start: 1.6, end: 2.5),
        ]).turns
        #expect(turns == [.init(voice: 1, text: "uno due tre quattro cinque")])
    }

    @Test func aChangeOneWordOffMovesToTheEndOfTheSentence() {
        let expected: [Turns.Turn] = [.init(voice: 1, text: "Ci vediamo giovedì?"), .init(voice: 2, text: "Meglio venerdì mattina.")]
        for change in [1.0, 2.0] {
            let turns = Turns.split(words("Ci vediamo giovedì? Meglio venerdì mattina."), [
                .init(voice: 0, start: 0, end: change), .init(voice: 1, start: change, end: 3),
            ]).turns
            #expect(turns == expected)
        }
    }

    @Test func aOneWordAnswerStaysWithItsVoice() {
        let turns = Turns.split(words("È salito parecchio. Quanto? Quasi il doppio."), [
            .init(voice: 0, start: 0, end: 1.5), .init(voice: 1, start: 1.5, end: 2), .init(voice: 0, start: 2, end: 3.5),
            .init(voice: 1, start: 4, end: 5),
        ]).turns
        #expect(turns.map(\.text) == ["È salito parecchio.", "Quanto?", "Quasi il doppio."])
    }

    @Test func aWordInAGapGoesToTheNearestStretch() {
        let turns = Turns.split(words("uno due tre quattro cinque sei"), [
            .init(voice: 0, start: 0, end: 1), .init(voice: 1, start: 2, end: 3),
        ]).turns
        #expect(turns == [.init(voice: 1, text: "uno due tre"), .init(voice: 2, text: "quattro cinque sei")])
    }

    @Test func aLoneWordInTheMiddleOfASentenceIsNotATurn() {
        let turns = Turns.split(words("Hanno preso un impegno a aiutarti sempre. Sì certo va bene."), [
            .init(voice: 0, start: 0, end: 2), .init(voice: 1, start: 2, end: 2.5), .init(voice: 0, start: 2.5, end: 3.5),
            .init(voice: 1, start: 3.5, end: 5.5),
        ]).turns
        #expect(turns.map(\.text) == ["Hanno preso un impegno a aiutarti sempre.", "Sì certo va bene."])
    }

    @Test func noVoicesOrNoWordsIsNoTurn() {
        #expect(Turns.split(words("uno due"), []).turns.isEmpty)
        #expect(Turns.split([], [.init(voice: 0, start: 0, end: 2)]).turns.isEmpty)
    }

    @Test func theModelsNumbersFollowTheTurns() {
        let split = Turns.split(words("uno due tre. quattro cinque sei."), [
            .init(voice: 5, start: 0, end: 1.5), .init(voice: 2, start: 1.5, end: 3),
        ])
        #expect(split.voices == [5, 2])
    }

    @Test func aVoiceAloneIsWhereNobodySpeaksOverIt() {
        let spans: [Turns.Span] = [
            .init(voice: 0, start: 0, end: 4), .init(voice: 1, start: 1, end: 2), .init(voice: 1, start: 3.8, end: 5),
            .init(voice: 0, start: 6, end: 6.3),
        ]
        #expect(Turns.alone(0, in: spans) == [0..<1, 2..<3.8])
        #expect(Turns.alone(1, in: spans) == [4..<5])
    }
}
