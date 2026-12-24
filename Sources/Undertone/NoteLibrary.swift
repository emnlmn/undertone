import AppKit
import Observation
import OSLog
import UndertoneCore

/// The notes of one folder, newest first, each read once and again only when its file changes. The folder is watched, so a note
/// being taken, renamed or deleted shows by itself. There are two: the notes, and those deleted in the last 30 days.
@Observable @MainActor
final class NoteLibrary {
    struct Entry: Identifiable, Sendable {
        let url: URL
        let date: Date
        let changed: Date
        /// When it came into its folder: for a deleted note, when it was deleted.
        let added: Date
        let note: SavedNote
        /// The name the owner gave it, or the first thing said: a list of dates tells nothing apart.
        let heading: String
        let words: Int
        let shape: [MeetingTranscript.Slice]
        /// The people with a name in it.
        let people: [String]
        var id: URL { url }
    }

    /// The notes of one stretch of time.
    struct Group: Identifiable {
        let title: String
        var entries: [Entry]
        var id: String { title }
    }

    /// Which notes to show: each part narrows it further.
    struct Filter: Equatable {
        enum Kind: CaseIterable { case conversations, alone }
        var kind: Kind?
        var slides = false
        var person: String?
        var tag: String?

        var isEmpty: Bool { self == Filter() }

        func lets(_ entry: Entry) -> Bool {
            if let kind, entry.note.conversation != (kind == .conversations) { return false }
            if slides, entry.note.transcript.shots.isEmpty { return false }
            if let person, !entry.people.contains(person) { return false }
            if let tag, !entry.note.tags.contains(tag) { return false }
            return true
        }
    }

    let folder: URL
    private(set) var entries: [Entry] = []
    /// The folder has been read once: before, an empty list means nothing.
    private(set) var ready = false
    private var watch: DispatchSourceFileSystemObject?
    private var reading = false
    private var again = false
    private static let log = Logger(subsystem: "Undertone", category: "notes")

    init(folder: URL) { self.folder = folder }

    /// Reads what changed, and goes on watching.
    func refresh() {
        if watch == nil { startWatching() }
        guard !reading else { again = true; return }
        reading = true
        let known = Dictionary(entries.map { ($0.url, $0) }) { a, _ in a }
        Task { [folder] in
            let read = await Task.detached(priority: .userInitiated) { Self.read(folder, known) }.value
            entries = read
            ready = true
            reading = false
            if again { again = false; refresh() }
        }
    }

    func stop() {
        watch?.cancel()
        watch = nil
    }

    private func startWatching() {
        watch = Self.watch(folder) { [weak self] in self?.refresh() }
    }

    /// Says when a file comes into a folder, leaves it or is written anew.
    static func watch(_ folder: URL, _ changed: @escaping @MainActor () -> Void) -> DispatchSourceFileSystemObject? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { changed() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    nonisolated private static func read(_ folder: URL, _ known: [URL: Entry]) -> [Entry] {
        Notes.all(in: folder).compactMap { url, date in
            let (changed, added) = dates(url)
            if let entry = known[url], entry.changed == changed, entry.added == added { return entry }
            return entry(at: url, date: date)
        }
    }

    nonisolated private static func dates(_ url: URL) -> (changed: Date, added: Date) {
        // A fresh URL each time: a URL remembers what it was asked once.
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey, .addedToDirectoryDateKey])
        let changed = values?.contentModificationDate ?? .distantPast
        return (changed, values?.addedToDirectoryDate ?? changed)
    }

    /// When a note's file last changed; nil when it is not there.
    nonisolated static func modified(_ url: URL) -> Date? {
        let changed = dates(url).changed
        return changed == .distantPast ? nil : changed
    }

    /// One note, read from its file. `date`: when it was begun, as its name says.
    nonisolated static func entry(at url: URL, date: Date) -> Entry? {
        let (changed, added) = dates(url)
        guard let markdown = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let note = SavedNote(markdown: markdown)
        let said = note.transcript.lines.map(\.plain).joined(separator: " ")
        let speakers = note.transcript.speakers
        let heading = NoteModel.isDefault(note.title, for: note.started ?? date)
            ? said.prefix(120).split(whereSeparator: \.isWhitespace).joined(separator: " ") : note.title
        return Entry(url: url, date: note.started ?? date, changed: changed, added: added, note: note, heading: heading, words: note.transcript.words,
                     shape: note.transcript.slices(18, duration: max(1, note.duration)),
                     people: speakers.compactMap { if case .named(let name) = $0 { name } else { nil } })
    }

    // MARK: The list

    /// The notes that pass the filter: the pinned ones, then by day for the last two and by month before.
    /// `but`: the one being taken, which has a place of its own.
    func groups(_ filter: Filter = Filter(), but live: URL? = nil) -> [Group] {
        let found = entries.filter { entry in entry.url != live && filter.lets(entry) }
        let pinned = found.filter(\.note.pinned)
        var out = pinned.isEmpty ? [] : [Group(title: String(localized: "Pinned"), entries: pinned)]
        for entry in found where !entry.note.pinned {
            let title = Self.stretch(entry.date)
            if out.last?.title == title { out[out.count - 1].entries.append(entry) } else { out.append(Group(title: title, entries: [entry])) }
        }
        return out
    }

    /// Everyone with a name in a note, and every tag: what there is to filter by.
    var people: [String] { Set(entries.flatMap(\.people)).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    var tags: [String] { Set(entries.flatMap(\.note.tags)).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    func count(_ filter: Filter) -> Int { entries.reduce(0) { $0 + (filter.lets($1) ? 1 : 0) } }

    private static func stretch(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return String(localized: "Today") }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
        let sameYear = calendar.isDate(date, equalTo: Date(), toGranularity: .year)
        let text = date.formatted(sameYear ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
        return text.prefix(1).localizedUppercase + text.dropFirst()
    }

    // MARK: Between the two folders

    /// Moves a note and its pictures to another folder, both or neither. Returns where it is now.
    static func move(_ url: URL, to folder: URL) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let pictures = url.deletingPathExtension(), to = folder.appendingPathComponent(url.lastPathComponent)
        let withPictures = files.fileExists(atPath: pictures.path)
        if withPictures { try files.moveItem(at: pictures, to: to.deletingPathExtension()) }
        do { try files.moveItem(at: url, to: to) } catch {
            if withPictures { try? files.moveItem(at: to.deletingPathExtension(), to: pictures) }
            throw error
        }
        return to
    }

    /// Out of Undertone, into the Mac's Trash: even then nothing is destroyed here.
    static func discard(_ urls: [URL]) async throws {
        let files = urls.flatMap { [$0, $0.deletingPathExtension()] }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty else { return }
        _ = try await NSWorkspace.shared.recycle(files)
    }

    /// The deleted notes whose days are over.
    func expired(at now: Date = Date()) -> [URL] {
        entries.filter { now.timeIntervalSince($0.added) > Double(Notes.keptDays) * 86_400 }.map(\.url)
    }
}
