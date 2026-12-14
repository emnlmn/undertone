import Foundation

/// What is typed into the field from what the model wrote.
public enum Insertion {
    /// The transcript with runs of whitespace collapsed to one space and trimmed; nil when nothing is left.
    public static func text(from transcript: String) -> String? {
        let words = transcript.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        return words.joined(separator: " ")
    }

    /// Whether a recording is long enough to read: a tap of fn, or a press that is let go at once, is not a dictation.
    public static func isLongEnough(sampleCount: Int, sampleRate: Double, shortest: TimeInterval = 0.25) -> Bool {
        Double(sampleCount) / sampleRate >= shortest
    }
}
