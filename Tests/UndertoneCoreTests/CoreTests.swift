import Foundation
import Testing
@testable import UndertoneCore

@Suite struct VocabularyTests {
    @Test func parsesTermsAndSkipsCommentsBlanksShortAndDuplicates() {
        let text = """
            # a comment
            Kubernetes
              Giulia Ferrari  # who approves releases

            kubernetes
            AI
            Otai
            """
        #expect(Vocabulary.parse(text) == ["Kubernetes", "Giulia Ferrari", "Otai"])
    }

    @Test func theTemplateHoldsNoTerm() {
        #expect(Vocabulary.parse(Vocabulary.template).isEmpty)
    }
}

@Suite struct HistoryTests {
    @Test func newestFirstAndCappedAtTheLimit() {
        var h = History(limit: 2)
        for i in 0..<3 { h.add(Dictation(date: Date(timeIntervalSince1970: Double(i)), text: "\(i)", seconds: 1, app: nil)) }
        #expect(h.entries.map(\.text) == ["2", "1"])
    }

    @Test func savesAndLoads() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("undertone-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var h = History()
        h.add(Dictation(date: Date(timeIntervalSince1970: 1_700_000_000), text: "Ciao, come stai?", seconds: 2.5, app: "Slack"))
        try h.save(to: url)
        #expect(History.load(from: url) == h)
    }

    @Test func aMissingFileIsAnEmptyHistory() {
        #expect(History.load(from: URL(fileURLWithPath: "/nonexistent/undertone.json")).entries.isEmpty)
    }
}

@Suite struct LevelTests {
    @Test func silenceIsZeroAndFullScaleIsOne() {
        #expect(Level.meter([Float](repeating: 0, count: 160)) == 0)
        #expect(Level.meter([Float](repeating: 1, count: 160)) == 1)
    }

    @Test func midLevelIsBetween() {
        // -30 dBFS RMS: (−30 + 55) / 45 ≈ 0.56
        let m = Level.meter([Float](repeating: 0.0316, count: 160))
        #expect(abs(m - 0.556) < 0.01)
    }

    @Test func toldSilentByItsPeak() {
        #expect(Level.isSilent([0.001, -0.002]))
        #expect(!Level.isSilent([0.001, 0.2]))
    }
}

@Suite struct InsertionTests {
    @Test func collapsesWhitespace() {
        #expect(Insertion.text(from: "  Ciao,\n come   stai? ") == "Ciao, come stai?")
        #expect(Insertion.text(from: " \n ") == nil)
    }

    @Test func tooShortIsNotADictation() {
        #expect(!Insertion.isLongEnough(sampleCount: 3000, sampleRate: 16000))
        #expect(Insertion.isLongEnough(sampleCount: 8000, sampleRate: 16000))
    }
}
