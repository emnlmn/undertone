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

    @Test func savedWithItsVersion() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("undertone-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try History().save(to: url)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect(json?["version"] as? Int == 1)
        #expect((json?["entries"] as? [Any])?.isEmpty == true)
    }

    @Test func readsTheBareArrayOfBeforeVersionOne() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("undertone-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let old = #"[{"date":"2023-11-14T22:13:20Z","text":"Ciao","seconds":2.5,"app":"Slack"}]"#
        try Data(old.utf8).write(to: url)
        let h = History.load(from: url)
        #expect(h.entries == [Dictation(date: Date(timeIntervalSince1970: 1_700_000_000), text: "Ciao", seconds: 2.5, app: "Slack")])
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
        #expect(Insertion.text(from: "  Ciao,   come   stai? ") == "Ciao, come stai?")
        // A list from Smart Cleanup keeps its lines.
        #expect(Insertion.text(from: "Oggi:\n- Spesa  \n\n- Meccanico") == "Oggi:\n- Spesa\n- Meccanico")
        #expect(Insertion.text(from: " \n ") == nil)
    }

    @Test func readsFromTheFirstWord() {
        let samples = (0..<16_000).map(Float.init)  // one second, 4 windows of 4000
        // No window sounds like a voice: nothing to read.
        #expect(Insertion.fromFirstWord(samples, voice: [0.1, 0.2, 0.3, 0.1], window: 4000, sampleRate: 16_000) == nil)
        // The voice begins in the third window: from 0.3 s before it.
        let read = Insertion.fromFirstWord(samples, voice: [0.1, 0.2, 0.9, 0.8], window: 4000, sampleRate: 16_000)
        #expect(read?.first == Float(8000 - 4800))
        #expect(read?.count == 16_000 - 3200)
        // A voice from the start is read whole.
        #expect(Insertion.fromFirstWord(samples, voice: [0.7, 0.2], window: 4000, sampleRate: 16_000)?.count == 16_000)
    }

    @Test func tooShortIsNotADictation() {
        #expect(!Insertion.isLongEnough(sampleCount: 3000, sampleRate: 16000))
        #expect(Insertion.isLongEnough(sampleCount: 8000, sampleRate: 16000))
    }
}

@Suite struct EchoLineTests {
    let theirs = ["Quindi faremo, vi ho proposto praticamente di integrare quella parte di plan e di farla scattare in base a determinazione."]

    @Test func theirSentenceComingBackIsNotMine() {
        #expect(Echo.isEchoLine("Quindi faremo, gli ho proposto praticamente di integrare quella parte di plan", theirs: theirs, macShare: 0))
    }

    @Test func aScrapWhileTheyTalkIsNotMine() {
        #expect(Echo.isEchoLine("Estuvimos el", theirs: [], macShare: 0.8))
        #expect(Echo.isEchoLine("Quindi.", theirs: theirs, macShare: 0))
    }

    @Test func myOwnWordsStay() {
        #expect(!Echo.isEchoLine("Sì, sono d'accordo.", theirs: theirs, macShare: 0.1))
        #expect(!Echo.isEchoLine("Perfetto.", theirs: theirs, macShare: 0.2))
        #expect(!Echo.isEchoLine("Io però partirei dal backend e poi vediamo.", theirs: theirs, macShare: 0.9))
    }
}
