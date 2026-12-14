import Foundation

/// One finished dictation.
public struct Dictation: Codable, Equatable, Sendable {
    public var date: Date
    public var text: String
    /// How long the owner spoke, in seconds.
    public var seconds: Double
    /// The app that was in front when the dictation began.
    public var app: String?
    /// A note of the Notetaker: kept, not typed into a field.
    public var isNote: Bool?

    public init(date: Date, text: String, seconds: Double, app: String?, isNote: Bool? = nil) {
        self.date = date
        self.text = text
        self.seconds = seconds
        self.app = app
        self.isNote = isNote
    }
}

/// Every dictation kept on this Mac, newest first, at most `limit`. Stored as one JSON file.
public struct History: Sendable, Equatable {
    public static let defaultLimit = 1000

    public private(set) var entries: [Dictation]
    public let limit: Int

    public init(entries: [Dictation] = [], limit: Int = History.defaultLimit) {
        self.limit = limit
        self.entries = Array(entries.prefix(limit))
    }

    public mutating func add(_ dictation: Dictation) {
        entries.insert(dictation, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
    }

    /// The history at `url`; empty when the file is missing or cannot be read.
    public static func load(from url: URL, limit: Int = History.defaultLimit) -> History {
        guard let data = try? Data(contentsOf: url),
              let entries = try? decoder.decode([Dictation].self, from: data)
        else { return History(limit: limit) }
        return History(entries: entries, limit: limit)
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(entries).write(to: url, options: .atomic)
    }

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return e
    }
}
