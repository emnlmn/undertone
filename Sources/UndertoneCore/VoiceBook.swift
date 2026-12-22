import Foundation

/// The voices the owner gave a name to, each known by its voiceprints: lists of numbers a model draws from how a voice sounds,
/// compared by their angle. No sound is kept. Stored as one JSON file: `{"version": 1, "people": [...]}`.
public struct VoiceBook: Codable, Equatable, Sendable {
    public struct Person: Codable, Equatable, Sendable {
        public var name: String
        /// Newest first, at most `mostPrints`: the same voice from another microphone or room is another print.
        public var prints: [[Float]]
    }

    /// How alike a voice must be to a person to be written with that name. On recorded meetings 0.7 almost never gave a stranger
    /// a name; at 0.6 one in twenty got one. A voice left as "Voice 2" is better than a wrong name.
    public static let alike: Float = 0.7
    /// From here it may be the person, from another microphone or through a loudspeaker: enough to ask, not to write.
    static let perhaps: Float = 0.35
    public static let mostPrints = 5

    public private(set) var version = 1
    public private(set) var people: [Person] = []

    public init() {}

    /// Teaches a voice: a new person, or one more print of a person of that name, whatever its capitals.
    public mutating func add(_ print: [Float], as name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !print.isEmpty else { return }
        if let known = index(of: name) {
            people[known].prints = Array(([print] + people[known].prints).prefix(Self.mostPrints))
        } else {
            people.append(Person(name: name, prints: [print]))
            sort()
        }
    }

    /// A new name for a person; the name of another person makes the two one.
    public mutating func rename(_ old: String, to new: String) {
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, let from = index(of: old) else { return }
        if let into = index(of: new), into != from {
            people[into].prints = Array((people[into].prints + people[from].prints).prefix(Self.mostPrints))
            people.remove(at: from)
        } else {
            people[from].name = new
        }
        sort()
    }

    public mutating func forget(_ name: String) {
        people.removeAll { $0.name == name }
    }

    /// Whose voices these are, by the caller's number for each. The surest match goes first, and a person is only one voice of
    /// a recording; a voice that is nobody's is left out. With `guessing`, also who a voice may be, to ask.
    public func names(for voices: [Int: [Float]], guessing: Bool = false) -> [Int: String] {
        var matches: [(voice: Int, name: String, score: Float)] = []
        for (voice, heard) in voices {
            for (person, score) in zip(people, scores(for: heard)) where score >= (guessing ? Self.perhaps : Self.alike) {
                matches.append((voice, person.name, score))
            }
        }
        var named: [Int: String] = [:]
        for match in matches.sorted(by: { $0.score > $1.score })
        where named[match.voice] == nil && !named.values.contains(match.name) {
            named[match.voice] = match.name
        }
        return named
    }

    /// How alike a voice is to each person, in the order of `people`.
    public func scores(for heard: [Float]) -> [Float] {
        people.map { person in person.prints.map { Self.likeness($0, heard) }.max() ?? 0 }
    }

    /// The cosine of two prints of length 1: 1 is the same, 0 is unrelated.
    public static func likeness(_ a: [Float], _ b: [Float]) -> Float {
        a.count == b.count ? zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } : 0
    }

    private func index(of name: String) -> Int? {
        people.firstIndex { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
    }

    private mutating func sort() {
        people.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The book at `url`; empty when there is none. A file that is there and cannot be read throws, so it is not written over.
    public static func load(from url: URL) throws -> VoiceBook {
        guard FileManager.default.fileExists(atPath: url.path) else { return VoiceBook() }
        return try JSONDecoder().decode(VoiceBook.self, from: Data(contentsOf: url))
    }

    /// Writes the book, readable by this user of the Mac only.
    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
