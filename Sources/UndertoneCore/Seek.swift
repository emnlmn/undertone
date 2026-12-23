import Foundation

/// The search over everything at once: which stretches of text have what was typed, and which come first. Every word has to be there, in the
/// text itself or in what is said about it (the note's name, who speaks), and at least one in the text.
public struct Seek: Sendable {
    /// A stretch of text to look in, folded once: it is read again at every key.
    public struct Passage: Sendable {
        public let text: String
        public let date: Date
        let folded: [UInt8]
        let about: [UInt8]

        public init(_ text: String, about: String = "", date: Date) {
            self.text = text
            self.date = date
            folded = Seek.plain(text)
            self.about = Seek.plain(about)
        }
    }

    public struct Match: Sendable, Equatable {
        /// Higher comes first.
        public let score: Int
        /// The words as the text has them, to mark them there.
        public let forms: [String]
    }

    private struct Term {
        let word: [UInt8]
        /// A long word without its last vowels: "riunione" finds "riunioni" too.
        let stem: [UInt8]?
    }

    private let terms: [Term]
    private let phrase: [UInt8]

    public var isEmpty: Bool { terms.isEmpty }

    public init(_ query: String) {
        let words = String(decoding: Self.plain(query), as: UTF8.self).split(separator: " ").map(String.init)
        phrase = Array(words.joined(separator: " ").utf8)
        terms = words.map { word in
            guard word.count >= 5, let last = word.last, "aeiou".contains(last) else { return Term(word: Array(word.utf8), stem: nil) }
            var stem = word
            while stem.count > 4, let last = stem.last, "aeiou".contains(last) { stem.removeLast() }
            return Term(word: Array(word.utf8), stem: Array(stem.utf8))
        }
    }

    public func match(_ passage: Passage) -> Match? {
        guard !terms.isEmpty else { return nil }
        var score = 0, forms: [String] = []
        for term in terms {
            if let (points, form) = Self.find(term, in: passage.folded) {
                score += points
                if !forms.contains(form) { forms.append(form) }
            } else if Self.place(of: term.word, in: passage.about) != nil {
                score += 1
            } else { return nil }
        }
        guard !forms.isEmpty else { return nil }
        // As it was typed, in one piece.
        if terms.count > 1, Self.place(of: phrase, in: passage.folded) != nil { score += 10 }
        return Match(score: score, forms: forms)
    }

    /// The best place for a word: whole, then the start of one, then inside one, then another ending.
    private static func find(_ term: Term, in text: [UInt8]) -> (Int, String)? {
        var inside = false, starts = false, from = 0
        while let at = place(of: term.word, in: text, from: from) {
            let end = at + term.word.count
            if at == 0 || text[at - 1] == space {
                if end == text.count || text[end] == space { return (6, String(decoding: term.word, as: UTF8.self)) }
                starts = true
            }
            inside = true
            from = end
        }
        if inside { return (starts ? 4 : 2, String(decoding: term.word, as: UTF8.self)) }
        guard let stem = term.stem else { return nil }
        from = 0
        while let at = place(of: stem, in: text, from: from) {
            let end = at + stem.count
            if at == 0 || text[at - 1] == space {
                let last = text[end...].firstIndex(of: space) ?? text.count
                // An ending, not another word that begins alike: "contratto" is not in "contrattempo".
                if last - end <= 3 { return (3, String(decoding: text[at..<last], as: UTF8.self)) }
            }
            from = end
        }
        return nil
    }

    private static let space = UInt8(ascii: " ")

    /// In bytes: a long archive is gone through at every key.
    private static func place(of word: [UInt8], in text: [UInt8], from: Int = 0) -> Int? {
        text.withUnsafeBytes { text in
            guard !word.isEmpty, text.count - from >= word.count, let base = text.baseAddress,
                  let found = memmem(base + from, text.count - from, word, word.count) else { return nil }
            return UnsafeRawPointer(found) - base
        }
    }

    /// Words with one space between them, in bytes: no case, accents or punctuation.
    private static func plain(_ text: String) -> [UInt8] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var out: [UInt8] = [], gap = false
        out.reserveCapacity(folded.utf8.count)
        for scalar in folded.unicodeScalars {
            let value = scalar.value, letter: Bool
            // Nearly all of it, and Unicode's tables are slow to ask.
            if value < 0x80 { letter = (0x61...0x7A).contains(value) || (0x30...0x39).contains(value) || (0x41...0x5A).contains(value) } else {
                let kind = scalar.properties
                letter = kind.isAlphabetic || kind.numericType != nil || kind.canonicalCombiningClass != .notReordered
            }
            guard letter else { gap = true; continue }
            if gap, !out.isEmpty { out.append(space) }
            gap = false
            if value < 0x80 { out.append(UInt8(value)) } else { out.append(contentsOf: UTF8.encode(scalar)!) }
        }
        return out
    }
}
