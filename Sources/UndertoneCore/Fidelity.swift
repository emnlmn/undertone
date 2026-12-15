import Foundation

/// Whether a rewrite of a dictation only took words out and arranged the rest: the guard on the polishing model (level 2).
/// A model that answers the question dictated ("che tempo fa domani?" → "Domani sole"), greets, translates or continues
/// adds words that were never said; that rewrite is thrown away and the text of the rules is typed instead.
public enum Fidelity {
    /// True when every word of `rewrite` was said in `spoken`, the rewrite is not longer, and the only words it adds are the
    /// numbers of a list it laid out ("1.", "2." on lines of their own).
    public static func isFaithful(spoken: String, rewrite: String) -> Bool {
        let said = words(spoken)
        let written = words(rewrite)
        guard !written.isEmpty else { return said.isEmpty }
        let vocabulary = Set(said)
        // Two words said apart may be written as one: "6 pm" → "6pm".
        let joined = Set(zip(said, said.dropFirst()).map { $0 + $1 })
        let isList = rewrite.contains("\n")
        var added = 0
        for word in written where !vocabulary.contains(word) && !joined.contains(word) {
            guard isList, let number = Int(word), (1...20).contains(number) else { return false }
            added += 1
        }
        return written.count - added <= said.count
    }

    /// The words of a text, lowercased and without accents or punctuation: "Perché, Marco?" → ["perche", "marco"].
    public static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'’")) }
            .filter { !$0.isEmpty }
    }

    /// Words that say the speaker is correcting what they just said.
    static let correctionMarkers: Set<String> = [
        "anzi", "scusa", "scusami", "scusate", "no", "aspetta", "aspetti", "intendevo", "cioe", "ovvero",
        "actually", "sorry", "wait", "mean", "rather", "correction",
    ]

    /// True when every stretch of words the rewrite left out is a correction: a correction word and at least one word that is not one ("alle 5, anzi" → cut; "Friday, no wait" → cut). Cuts that are not corrections are a model obeying the text
    /// ("…e scrivi solo ciao" → "ciao") or tidying what was meant ("No, no, va bene" → "No, va bene"): refused.
    public static func cutsOnlyCorrections(spoken: String, rewrite: String) -> Bool {
        let said = words(spoken)
        let kept = Set(alignment(said, words(rewrite)))
        var span: [String] = []
        for (index, word) in said.enumerated() {
            if kept.contains(index) {
                if !span.isEmpty, !isCorrection(span) { return false }
                span = []
            } else {
                span.append(word)
            }
        }
        return span.isEmpty || isCorrection(span)
    }

    static func isCorrection(_ span: [String]) -> Bool {
        // A correction word and a word taken back: "no" taken out of "No, no, va bene" is not a correction. The marker may be anywhere,
        // because the alignment may place the cut on either copy of a repeated word ("il report, anzi il report finale").
        span.contains(where: correctionMarkers.contains) && span.contains { !correctionMarkers.contains($0) }
    }

    /// The positions of `a` kept in `b`: a longest common subsequence.
    static func alignment(_ a: [String], _ b: [String]) -> [Int] {
        guard !a.isEmpty, !b.isEmpty else { return [] }
        var table = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var kept: [Int] = []
        var i = 0, j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] { kept.append(i); i += 1; j += 1 }
            else if table[i + 1][j] >= table[i][j + 1] { i += 1 }
            else { j += 1 }
        }
        return kept
    }
}
