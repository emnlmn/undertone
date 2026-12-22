import Foundation

/// Who said what in one recording: the words of the speech model, each with its time, matched to the stretches of the voices
/// model. Pure logic; the app gives it both.
public enum Turns {
    public struct Word: Equatable, Sendable {
        public var text: String
        public var start: Double
        public var end: Double

        public init(_ text: String, start: Double, end: Double) {
            self.text = text
            self.start = start
            self.end = end
        }
    }

    /// A stretch of one voice, in seconds. `voice` is the model's own number for it. Two voices can overlap.
    public struct Span: Equatable, Sendable {
        public var voice: Int
        public var start: Double
        public var end: Double

        public init(voice: Int, start: Double, end: Double) {
            self.voice = voice
            self.start = start
            self.end = end
        }
    }

    /// What one voice said before another took over. Voices are numbered from 1, in the order they are heard.
    public struct Turn: Equatable, Sendable {
        public var voice: Int
        public var text: String

        public init(voice: Int, text: String) {
            self.voice = voice
            self.text = text
        }
    }

    /// The least a voice must speak in the whole recording to count as a person, in seconds: a cough or a wrong guess of the
    /// model must not put labels on the dictation of someone alone.
    public static let shortestVoice = 1.0

    /// The turns of a recording, and the model's own number of each voice in them: that of voice 1 first.
    public struct Split: Equatable, Sendable {
        public var turns: [Turn] = []
        public var voices: [Int] = []
    }

    /// One voice, or none, means the text is written with no labels.
    public static func split(_ words: [Word], _ spans: [Span]) -> Split {
        var spoken: [Int: Double] = [:]
        for span in spans { spoken[span.voice, default: 0] += span.end - span.start }
        let spans = spans.filter { spoken[$0.voice]! >= shortestVoice }
        guard !words.isEmpty, !spans.isEmpty else { return Split() }

        let voices = voices(of: words, in: spans)
        var numbers: [Int: Int] = [:]
        var turns: [Turn] = []
        for (index, word) in words.enumerated() {
            let voice = voices[index]
            if index > 0, voices[index - 1] == voice {
                turns[turns.count - 1].text += " " + word.text
            } else {
                let number = numbers[voice] ?? numbers.count + 1
                numbers[voice] = number
                turns.append(Turn(voice: number, text: word.text))
            }
        }
        return Split(turns: turns, voices: numbers.sorted { $0.value < $1.value }.map(\.key))
    }

    /// The voice of each word, by the model's number; none without stretches.
    static func voices(of words: [Word], in spans: [Span]) -> [Int] {
        guard !spans.isEmpty else { return [] }
        var voices: [Int] = []
        for word in words { voices.append(voice(of: word, in: spans, before: voices.last)) }
        settle(&voices, words)
        return voices
    }

    /// Where a voice speaks alone, in seconds: its stretches without what another voice speaks over, and without crumbs.
    public static func alone(_ voice: Int, in spans: [Span], shortest: Double = 0.5) -> [Range<Double>] {
        var pieces = spans.filter { $0.voice == voice && $0.end > $0.start }.map { $0.start..<$0.end }
        for other in spans where other.voice != voice && other.end > other.start {
            pieces = pieces.flatMap { piece -> [Range<Double>] in
                guard piece.overlaps(other.start..<other.end) else { return [piece] }
                var left: [Range<Double>] = []
                if piece.lowerBound < other.start { left.append(piece.lowerBound..<other.start) }
                if other.end < piece.upperBound { left.append(other.end..<piece.upperBound) }
                return left
            }
        }
        return pieces.filter { $0.upperBound - $0.lowerBound >= shortest }.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// The voice heard most during the word; on a tie, or in a gap between stretches, the one already speaking if it is as
    /// near as any other.
    private static func voice(of word: Word, in spans: [Span], before: Int?) -> Int {
        var heard: [Int: Double] = [:]
        for span in spans {
            let shared = min(word.end, span.end) - max(word.start, span.start)
            // Negative is the distance to the stretch: the nearest one wins when none is heard.
            if shared > 0 { heard[span.voice] = max(0, heard[span.voice] ?? 0) + shared }
            else { heard[span.voice] = max(heard[span.voice] ?? -.infinity, shared) }
        }
        let most = heard.values.max()!
        if let before, let same = heard[before], same >= most - 0.001 { return before }
        return heard.filter { $0.value >= most - 0.001 }.keys.min()!
    }

    /// The two models' clocks differ by a fraction of a second, so a change of voice can fall one word off. When the sentence
    /// ends one word away from the change, the change moves there. A lone word of another voice in the middle of a sentence is
    /// the two talking over each other, not a turn: it stays in the sentence.
    private static func settle(_ voices: inout [Int], _ words: [Word]) {
        guard words.count > 2 else { return }
        for i in 1..<(words.count - 1) where voices[i] != voices[i - 1] && voices[i + 1] == voices[i - 1] {
            if !endsSentence(words[i - 1]), !endsSentence(words[i]) { voices[i] = voices[i - 1] }
        }
        for i in 1..<words.count where voices[i] != voices[i - 1] && !endsSentence(words[i - 1]) {
            if endsSentence(words[i]), i + 1 < words.count, voices[i + 1] == voices[i] {
                voices[i] = voices[i - 1]
            } else if i >= 2, endsSentence(words[i - 2]), voices[i - 2] == voices[i - 1] {
                voices[i - 1] = voices[i]
            }
        }
        // Whoever takes less than half a second of another's sentence is not taking a turn: on recorded meetings this undid two
        // cuts in three made inside a sentence, and no fewer words went to the right person.
        var first = 0
        for i in words.indices where endsSentence(words[i]) || i == words.count - 1 {
            var spoken: [Int: Double] = [:]
            for k in first...i { spoken[voices[k], default: 0] += max(0.05, words[k].end - words[k].start) }
            if spoken.count > 1, let main = spoken.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }),
               spoken.values.reduce(0, +) - main.value <= 0.5 {
                for k in first...i { voices[k] = main.key }
            }
            first = i + 1
        }
    }

    private static func endsSentence(_ word: Word) -> Bool {
        word.text.last.map { ".?!…".contains($0) } ?? false
    }
}
