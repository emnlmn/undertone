import Foundation

/// An audio file to make a note of, and when it was recorded, if that is known.
public struct Recording: Sendable, Equatable, Identifiable {
    public let url: URL
    public let date: Date?
    public var id: URL { url }

    public init(url: URL, date: Date?) {
        self.url = url
        self.date = date
    }

    /// As they were recorded, each file once. The same second, as of files copied together, goes by name, the way Finder counts ("2" before
    /// "10"); one with no date goes last.
    public static func inOrder(_ recordings: [Recording]) -> [Recording] {
        var seen = Set<URL>()
        func second(_ recording: Recording) -> Double { recording.date?.timeIntervalSince1970.rounded(.down) ?? .infinity }
        return recordings.filter { seen.insert($0.url).inserted }.sorted {
            let (a, b) = (second($0), second($1))
            return a != b ? a < b : $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
    }
}
