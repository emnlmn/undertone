import Foundation

/// The owner's vocabulary: names and words the model should favour while it writes (decode-time biasing on Parakeet v3).
public enum Vocabulary {
    /// The shortest term the engine uses: FluidAudio ignores terms with fewer letters.
    public static let shortestTerm = 3

    /// The terms of a vocabulary file: one a line, trimmed; `#` begins a comment; blank lines, duplicates (case ignored) and
    /// terms with fewer than `shortestTerm` letters are left out. Order is kept.
    public static func parse(_ text: String) -> [String] {
        var seen = Set<String>()
        var terms: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let term = line.trimmingCharacters(in: .whitespaces)
            guard term.filter(\.isLetter).count >= shortestTerm else { continue }
            guard seen.insert(term.lowercased()).inserted else { continue }
            terms.append(term)
        }
        return terms
    }

    /// What a new vocabulary file holds.
    public static let template = """
        # Undertone vocabulary: one name or word a line, the way it should be written.
        # Undertone favours these while it writes. Lines starting with # are ignored.
        # Changes apply to the next dictation or note.

        """
}
