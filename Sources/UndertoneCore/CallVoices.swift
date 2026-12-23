import Foundation

/// Who said each sentence of one side of a call, while it goes on. The sentences come from the speech model a moment after they are said;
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
    /// How much of each voice was heard while the Mac played sound.
    private var over: [Int: Double] = [:]
    private var sentences: [Int: Sentence] = [:]

    public init() {}

    /// A voice on the microphone that speaks mostly while the Mac plays sound is one of the others, coming back from the
    /// speakers: nobody in the room.
    static let echoShare = 0.6

    /// Whether a voice has spoken for long enough to be somebody, and is not an echo.
    public func isPerson(_ voice: Int) -> Bool {
        let time = spoken[voice, default: 0]
        return time >= Turns.shortestVoice && over[voice, default: 0] < time * Self.echoShare
    }

    /// Seconds a voice has spoken.
    public func time(_ voice: Int) -> Double { spoken[voice, default: 0] }

    /// More of the voices. Returns the sentences to place now. `macShare` says how much of a stretch the Mac was playing sound
    /// over, from 0 to 1: for the microphone, which hears the speakers too.
    public mutating func hear(_ new: [Turns.Span], until: Double, macShare: (Turns.Span) -> Double = { _ in 0 }) -> [Int] {
        self.until = max(self.until, until)
        var people: Set<Int> = []
        for span in new where span.end > span.start {
            let before = isPerson(span.voice)
            spoken[span.voice, default: 0] += span.end - span.start
            over[span.voice, default: 0] += (span.end - span.start) * macShare(span)
            // Found to be somebody, or an echo: what was placed with it, or without it, is placed again.
            if before != isPerson(span.voice) { people.insert(span.voice) }
            // The stream is cut every few seconds: a voice that goes on over the cut is one stretch.
            if let index = latest[span.voice], span.start - spans[index].end < 0.05 {
                spans[index].end = max(spans[index].end, span.end)
            } else {
                latest[span.voice] = spans.count
                spans.append(span)
            }
        }
        let changed = spans.filter { people.contains($0.voice) }
        let due = sentences.filter { _, sentence in
            guard sentence.end <= self.until else { return false }
            guard sentence.placed, let first = sentence.words.first else { return !sentence.placed }
            return changed.contains { $0.start < sentence.end && $0.end > first.start }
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
        let near = spans.filter { isPerson($0.voice) && $0.end > first.start - 1 && $0.start < end + 1 }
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
