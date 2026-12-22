import Foundation

/// Who said each sentence of a call, while it goes on. The sentences come from the speech model a moment after they are said;
/// the stretches of the voices come from the voices model about 3 s behind. A sentence is placed once the voices have been
/// heard past its end, and placed again if a voice in it turns out, later, to be a person. Pure.
public struct CallVoices: Sendable {
    /// What one voice said of a sentence. `voice` is the model's own number for it.
    public struct Piece: Equatable, Sendable {
        public var voice: Int
        public var start: Double
        public var text: String

        public init(voice: Int, start: Double, text: String) {
            self.voice = voice
            self.start = start
            self.text = text
        }
    }

    private struct Sentence: Sendable {
        var words: [Turns.Word]
        var end: Double
        var placed = false
    }

    /// The voices have been heard up to here, in seconds from the note's start.
    public private(set) var until = 0.0
    private var spans: [Turns.Span] = []
    private var latest: [Int: Int] = [:]
    private var spoken: [Int: Double] = [:]
    private var sentences: [Int: Sentence] = [:]

    public init() {}

    /// More of the voices. Returns the sentences to place now.
    public mutating func hear(_ new: [Turns.Span], until: Double) -> [Int] {
        self.until = max(self.until, until)
        var people: Set<Int> = []
        for span in new where span.end > span.start {
            let before = spoken[span.voice, default: 0]
            spoken[span.voice] = before + span.end - span.start
            if before < Turns.shortestVoice, spoken[span.voice]! >= Turns.shortestVoice { people.insert(span.voice) }
            // The stream is cut every few seconds: a voice that goes on over the cut is one stretch.
            if let index = latest[span.voice], span.start - spans[index].end < 0.05 {
                spans[index].end = max(spans[index].end, span.end)
            } else {
                latest[span.voice] = spans.count
                spans.append(span)
            }
        }
        let theirs = spans.filter { people.contains($0.voice) }
        let due = sentences.filter { _, sentence in
            guard sentence.end <= self.until else { return false }
            guard sentence.placed, let first = sentence.words.first else { return !sentence.placed }
            return theirs.contains { $0.start < sentence.end && $0.end > first.start }
        }
        return due.keys.sorted()
    }

    /// A sentence just read. Returns whether it can be placed already.
    public mutating func add(_ sentence: Int, words: [Turns.Word], end: Double) -> Bool {
        sentences[sentence] = Sentence(words: words, end: end)
        return end <= until
    }

    /// The sentences still waiting for the voices, when no more will come.
    public func waiting() -> [Int] {
        sentences.filter { !$0.value.placed }.keys.sorted()
    }

    /// The sentence cut where the voice changes; empty when nobody known was heard in it.
    public mutating func place(_ sentence: Int) -> [Piece] {
        guard let words = sentences[sentence]?.words, let end = sentences[sentence]?.end else { return [] }
        sentences[sentence]?.placed = true
        guard let first = words.first else { return [] }
        let near = spans.filter { spoken[$0.voice]! >= Turns.shortestVoice && $0.end > first.start - 1 && $0.start < end + 1 }
        var pieces: [Piece] = []
        for (word, voice) in zip(words, Turns.voices(of: words, in: near)) {
            if pieces.last?.voice == voice {
                pieces[pieces.count - 1].text += " " + word.text
            } else {
                pieces.append(Piece(voice: voice, start: word.start, text: word.text))
            }
        }
        return pieces
    }
}
