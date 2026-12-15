import Foundation

/// What is taken out of a dictation before it is typed: the sounds a speaker makes while thinking ("ehm", "um") and a word
/// said twice by mistake ("il il"). Rules only, no model: it runs in well under a millisecond and never adds a word.
public enum Cleanup {
    /// Sounds that are never a word, in Italian and English. Words that are fillers only sometimes ("cioè", "tipo", "like",
    /// "eh", "ah") are not here: taking them out would change what was meant as often as it helped.
    static let fillers: Set<String> = [
        "um", "umm", "uh", "uhh", "uhm", "uhmm", "er", "erm", "hmm", "hmmm", "mm", "mmm",
        "ehm", "ehmm", "emh", "mh", "mhm",
    ]

    /// Words said twice on purpose ("no no", "piano piano", "così così") or correctly ("had had", "that that"): never collapsed.
    static let meantTwice: Set<String> = [
        "no", "sì", "si", "yes", "ok", "okay", "bye", "ciao", "very", "molto", "tanto", "poco", "piano", "pian", "via",
        "bene", "così", "quasi", "ha", "ah", "eh", "oh", "là", "qua", "su", "giù", "so", "mai", "più", "fast", "far",
        "had", "that",
    ]

    /// The text with fillers and accidental repetitions taken out, and the capital letters and punctuation mended around them.
    public static func clean(_ text: String) -> String {
        var tokens = text.split(whereSeparator: \.isWhitespace).map { Token(String($0)) }
        var changed = false
        changed = dropFillers(&tokens) || changed
        changed = collapseRepeats(&tokens) || changed
        guard changed else { return text }
        return tokens.map(\.text).joined(separator: " ")
    }

    /// A word with the punctuation around it.
    struct Token {
        var lead: String
        var core: String
        var trail: String

        init(_ raw: String) {
            let chars = Array(raw)
            let first = chars.firstIndex(where: { $0.isLetter || $0.isNumber }) ?? chars.endIndex
            let last = chars.lastIndex(where: { $0.isLetter || $0.isNumber }).map { $0 + 1 } ?? first
            lead = String(chars[..<first])
            core = first < last ? String(chars[first..<last]) : ""
            trail = String(chars[max(first, last)...])
        }

        var text: String { lead + core + trail }
        var key: String { core.lowercased() }
        var endsSentence: Bool { trail.contains { ".?!…".contains($0) } }
        var isWord: Bool { !core.isEmpty && core.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" } }
    }

    static func dropFillers(_ tokens: inout [Token]) -> Bool {
        var kept: [Token] = []
        var changed = false
        var capitalizeNext = false
        for var token in tokens {
            guard token.isWord, fillers.contains(token.key) else {
                if capitalizeNext, let first = token.core.first {
                    token.core = first.uppercased() + token.core.dropFirst()
                }
                capitalizeNext = false
                kept.append(token)
                continue
            }
            changed = true
            // A filler that began a sentence hands its capital to the word after it: "Uhm, ci vediamo" → "Ci vediamo".
            let startsSentence = kept.last.map(\.endsSentence) ?? true
            if startsSentence, token.core.first?.isUppercase == true { capitalizeNext = true }
            guard var previous = kept.popLast() else { continue }
            if token.endsSentence {
                // "Vorrei un caffè, ehm." → "Vorrei un caffè."
                previous.trail = previous.trail.trimmingCharacters(in: CharacterSet(charactersIn: ",;:")) + token.trail
            } else if token.trail.hasPrefix(","), previous.trail == "," {
                // "Vorrei, ehm, un caffè" → "Vorrei un caffè": the commas were the filler's.
                previous.trail = ""
            }
            kept.append(previous)
        }
        tokens = kept
        return changed
    }

    /// "il il" → "il", "the the the" → "the". Only bare words: "No, no" and numbers ("333 333") stay as they are.
    static func collapseRepeats(_ tokens: inout [Token]) -> Bool {
        var kept: [Token] = []
        var changed = false
        for token in tokens {
            if let previous = kept.last,
               previous.isWord, token.isWord, previous.trail.isEmpty, token.lead.isEmpty,
               previous.key == token.key, !meantTwice.contains(token.key)
            {
                // The second keeps its punctuation: "the the." → "the."
                kept[kept.count - 1].trail = token.trail
                changed = true
                continue
            }
            kept.append(token)
        }
        tokens = kept
        return changed
    }
}
