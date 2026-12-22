import Testing
@testable import UndertoneCore

@Suite struct VoiceprintTests {
    /// A made-up print: the same seed, the same numbers.
    private func print(_ seed: UInt64) -> [Float] {
        var state = seed
        return (0..<192).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40) / Float(1 << 24) - 0.5
        }
    }

    @Test func aVoiceAlwaysMakesTheSameBodyAndAnotherVoiceAnother() {
        #expect(Voiceprint.numbers(of: [print(1)]) == Voiceprint.numbers(of: [print(1)]))
        #expect(Voiceprint.numbers(of: [print(1)]) != Voiceprint.numbers(of: [print(2)]))
    }

    @Test func howLoudAPrintIsDoesNotChangeTheBody() {
        let numbers = Voiceprint.numbers(of: [print(3)])
        let louder = Voiceprint.numbers(of: [print(3).map { $0 * 40 }])
        #expect(zip(numbers, louder).allSatisfy { abs($0 - $1) < 1e-4 })
        #expect(abs(numbers.reduce(0) { $0 + $1 * $1 } / 192 - 1) < 1e-4)
    }

    @Test func severalPrintsGiveTheirMeanAndABrokenOneIsLeftOut() {
        let (a, b) = (print(1), print(2))
        #expect(Voiceprint.numbers(of: [a, b]) == Voiceprint.numbers(of: [zip(a, b).map { $0 + $1 }]))
        #expect(Voiceprint.numbers(of: [a, [1, 2]]) == Voiceprint.numbers(of: [a]))
    }

    @Test func nothingToDrawIsNoNumbers() {
        #expect(Voiceprint.numbers(of: []).isEmpty)
        #expect(Voiceprint.numbers(of: [[Float](repeating: 0, count: 192)]).isEmpty)
        #expect(Voiceprint.numbers(of: [[Float](repeating: .nan, count: 192)]).isEmpty)
    }

    @Test func everyNumberHasAPlaceOfItsOwn() {
        let places = Voiceprint.places
        #expect(places.count == 192)
        for (i, a) in places.enumerated() {
            #expect(abs((a * a).sum() - 1) < 1e-4)
            for b in places[(i + 1)...] { #expect((a * b).sum() < 0.995) }
        }
    }
}
