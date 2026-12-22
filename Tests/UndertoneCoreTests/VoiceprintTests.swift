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

    @Test func aRingNeverTouchesTheOneInside() {
        let rings = Voiceprint.rings(of: [print(1), print(2)])
        #expect(rings.count == 12 && rings.allSatisfy { $0.count == 16 })
        for (inner, outer) in zip(rings, rings.dropFirst()) {
            #expect(zip(inner, outer).allSatisfy { $0 < $1 })
        }
        #expect(rings.last?.max() == 1)
    }

    @Test func aVoiceAlwaysDrawsTheSameFigureAndAnotherVoiceAnother() {
        #expect(Voiceprint.rings(of: [print(1)]) == Voiceprint.rings(of: [print(1)]))
        #expect(Voiceprint.rings(of: [print(1)]) != Voiceprint.rings(of: [print(2)]))
    }

    @Test func nothingToDrawIsNoRings() {
        #expect(Voiceprint.rings(of: []).isEmpty)
        #expect(Voiceprint.rings(of: [[Float](repeating: 0, count: 192)]).isEmpty)
    }
}
