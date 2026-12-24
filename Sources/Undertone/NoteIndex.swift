import AppKit
@preconcurrency import CoreSpotlight
import OSLog
import UndertoneCore

/// The notes in Spotlight. macOS keeps the index, on this Mac, and searches it with Undertone closed too; here it is kept equal to the
/// folder: what changed since the last time goes in, what was deleted comes out.
@MainActor
final class NoteIndex: NSObject {
    static let shared = NoteIndex()

    /// What is in the index: the files, each as it was when it went in.
    private struct Kept: Codable {
        var kind: String
        /// When it was last filled from nothing.
        var filled: Date
        var notes: [String: Date] = [:]
    }

    /// Up by one when what is said of a note changes. The two kinds have different identifiers in the index.
    private static var kind: String { if #available(macOS 15.0, *) { "1-entities" } else { "1-items" } }
    /// macOS lets what is in the index expire, by default after a month: it is filled again well before.
    private static let fresh: TimeInterval = 14 * 86_400
    private static let key = "showsNotesInSpotlight"
    private static let file = Paths.folder.appendingPathComponent("spotlight.json")
    private static let log = Logger(subsystem: "Undertone", category: "spotlight")

    var isOn: Bool {
        get { UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.key)
            update(after: 0)
        }
    }

    private let index = CSSearchableIndex(name: "notes")
    private var watch: DispatchSourceFileSystemObject?
    private var next: Task<Void, Never>?
    private var working = false
    private var again = false
    private var live: () -> URL? = { nil }

    /// `live`: the note being taken, which goes in when it ends and not at every sentence.
    func start(live: @escaping () -> URL?) {
        // Another folder is there to try things: its notes are not the owner's.
        guard ProcessInfo.processInfo.environment["UNDERTONE_NOTES"] == nil, CSSearchableIndex.isIndexingAvailable() else { return }
        self.live = live
        index.indexDelegate = self
        watch = NoteLibrary.watch(Notes.folder) { [weak self] in self?.update(after: 3) }
        update(after: 3)
    }

    private func update(after seconds: Double) {
        guard watch != nil else { return }
        next?.cancel()
        next = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            await self?.run()
        }
    }

    private func run() async {
        guard !working else { again = true; return }
        working = true
        do { try await bringUp() } catch {
            Self.log.error("Spotlight not updated: \(error.localizedDescription, privacy: .public)")
        }
        working = false
        if again { again = false; update(after: 0) }
    }

    private func bringUp() async throws {
        let kept = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) }
        guard isOn else {
            guard FileManager.default.fileExists(atPath: Self.file.path) else { return }
            try await index.deleteAllSearchableItems()
            try FileManager.default.removeItem(at: Self.file)
            Self.log.info("The notes are out of Spotlight")
            return
        }
        var now = Kept(kind: Self.kind, filled: .now)
        if let kept, kept.kind == Self.kind, abs(kept.filled.timeIntervalSinceNow) < Self.fresh { now = kept } else {
            try await index.deleteAllSearchableItems()
        }

        let before = now.notes, taking = live()?.lastPathComponent
        let (files, changed) = await Task.detached(priority: .utility) { () -> ([String: Date], [NoteEntity]) in
            var files: [String: Date] = [:], changed: [NoteEntity] = []
            for (url, date) in Notes.all(in: Notes.folder) {
                let id = url.deletingPathExtension().lastPathComponent
                if url.lastPathComponent == taking { files[id] = before[id]; continue }
                guard let modified = NoteLibrary.modified(url) else { continue }
                files[id] = modified
                if before[id] != modified, let entry = NoteLibrary.entry(at: url, date: date) { changed.append(NoteEntity(entry)) }
            }
            return (files, changed)
        }.value
        let gone = before.keys.filter { files[$0] == nil }
        if !gone.isEmpty {
            if #available(macOS 15.0, *) {
                try await index.deleteAppEntities(identifiedBy: gone, ofType: NoteEntity.self)
            } else {
                try await index.deleteSearchableItems(withIdentifiers: gone)
            }
        }
        if !changed.isEmpty {
            if #available(macOS 15.0, *) {
                try await index.indexAppEntities(changed)
            } else {
                try await index.indexSearchableItems(changed.map(\.item))
            }
        }
        now.notes = files
        if now.notes != before || kept == nil || kept?.filled != now.filled { try JSONEncoder().encode(now).write(to: Self.file, options: .atomic) }
        if !changed.isEmpty || !gone.isEmpty { Self.log.info("Spotlight: \(changed.count) notes in, \(gone.count) out") }
        // It may end without another word, and its file has not changed since.
        if taking != nil { update(after: 30) }
    }

    /// The index was lost or is not trusted any more: it is filled from nothing.
    private func refill() async {
        try? FileManager.default.removeItem(at: Self.file)
        await run()
    }

    // MARK: What macOS asks

    nonisolated static func entities(_ ids: [String]) -> [NoteEntity] {
        let wanted = Set(ids)
        return Notes.all(in: Notes.folder).filter { wanted.contains($0.url.deletingPathExtension().lastPathComponent) }
            .compactMap { NoteLibrary.entry(at: $0.url, date: $0.date).map(NoteEntity.init) }
    }

    nonisolated static func recent() -> [NoteEntity] {
        Notes.all(in: Notes.folder).prefix(20).compactMap { NoteLibrary.entry(at: $0.url, date: $0.date).map(NoteEntity.init) }
    }
}

extension NoteIndex: CSSearchableIndexDelegate {
    nonisolated func searchableIndex(_ searchableIndex: CSSearchableIndex, reindexAllSearchableItemsWithAcknowledgementHandler acknowledgementHandler: @escaping () -> Void) {
        nonisolated(unsafe) let done = acknowledgementHandler
        Task { @MainActor in await refill(); done() }
    }

    nonisolated func searchableIndex(_ searchableIndex: CSSearchableIndex, reindexSearchableItemsWithIdentifiers identifiers: [String], acknowledgementHandler: @escaping () -> Void) {
        nonisolated(unsafe) let done = acknowledgementHandler
        Task { @MainActor in await refill(); done() }
    }
}

extension NoteEntity {
    init(_ entry: NoteLibrary.Entry) {
        let transcript = entry.note.transcript
        let said = transcript.lines.map(\.plain), read = transcript.shots.flatMap(\.text)
        let day = entry.date.formatted(date: .abbreviated, time: .shortened)
        self.init(id: entry.url.deletingPathExtension().lastPathComponent,
                  title: entry.heading.isEmpty ? String(localized: "Nothing was heard") : entry.heading,
                  line: ([day] + entry.people).joined(separator: " · "),
                  text: ([entry.note.preface] + said + read).filter { !$0.isEmpty }.joined(separator: "\n"),
                  words: entry.people + entry.note.tags, date: entry.date, changed: entry.changed)
    }
}
