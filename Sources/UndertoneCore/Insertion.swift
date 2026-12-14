import Foundation

/// What is typed into the field from what the model wrote.
public enum Insertion {
    /// The transcript with runs of whitespace collapsed to one space and trimmed; nil when nothing is left.
    public static func text(from transcript: String) -> String? {
        let words = transcript.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        return words.joined(separator: " ")
    }

    /// The recording from just before its first word, decided by a voice detector's probability for each `window` of samples:
    /// nil when no window sounds like a voice (a chime, a breath, a room), so the model is never asked to read sound with no
    /// words in it, where it would write a word anyway. `preroll` seconds are kept before the first word, so its start is whole.
    public static func fromFirstWord(
        _ samples: [Float], voice: [Float], window: Int, sampleRate: Double,
        threshold: Float = 0.5, preroll: TimeInterval = 0.3
    ) -> [Float]? {
        guard let first = voice.firstIndex(where: { $0 >= threshold }) else { return nil }
        let start = max(0, first * window - Int(preroll * sampleRate))
        return start < samples.count ? Array(samples[start...]) : nil
    }

    /// Whether a recording is long enough to read: a tap of fn, or a press that is let go at once, is not a dictation.
    public static func isLongEnough(sampleCount: Int, sampleRate: Double, shortest: TimeInterval = 0.25) -> Bool {
        Double(sampleCount) / sampleRate >= shortest
    }
}
