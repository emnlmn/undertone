import AppKit
import Observation
import UndertoneCore

/// Everything Undertone keeps, searched at once: what was said in every note, what was on the screens, the dictations, the deleted notes
/// and the settings. It is all read into memory, on this Mac, and looked through away from the main thread at every key.
@Observable @MainActor
final class Seeker {
    enum Kind: Int, CaseIterable, Sendable {
        case recent, notes, said, screens, dictations, settings, deleted

        var title: String {
            switch self {
            case .recent: String(localized: "Recent Notes")
            case .notes: String(localized: "Notes")
            case .said: String(localized: "In the Words")
            case .screens: String(localized: "On the Slides")
            case .dictations: String(localized: "Dictations")
            case .settings: String(localized: "Settings")
            case .deleted: String(localized: "Recently Deleted")
            }
        }
    }

    /// Where a result leads.
    enum Place: Sendable {
        /// A note, and the moment in it; with the picture when it is on one.
        case note(NoteLibrary.Entry, time: Double?, picture: String?)
        case dictation(String)
        case settings(SettingsPage)
    }

    struct Result: Identifiable, Sendable {
        let id: String
        let kind: Kind
        let text: String
        /// Where it is, in small under it.
        let line: String
        let place: Place
        var forms: [String] = []
    }

    struct Section: Identifiable, Sendable {
        let kind: Kind
        var results: [Result]
        /// How many there are, more than are shown.
        let count: Int
        var id: Int { kind.rawValue }
    }

    private struct Item: Sendable {
        let passage: Seek.Passage
        let result: Result
    }

    var query = "" { didSet { if query != oldValue { all = nil; look() } } }
    private(set) var sections: [Section] = []
    /// The results are those of what is typed: before, an empty list means nothing.
    private(set) var ready = false
    var chosen: String?
    /// The dictation just copied.
    private(set) var copied: String?

    /// The one kind shown whole.
    private var all: Kind?
    private var notes: [NoteLibrary.Entry] = []
    private var deleted: [NoteLibrary.Entry] = []
    private var dictations: [Dictation] = []
    @ObservationIgnored private var items: [URL: (changed: Date, items: [Item])] = [:]
    @ObservationIgnored private var work: Task<Void, Never>?

    var results: [Result] { sections.flatMap(\.results) }

    func feed(notes: [NoteLibrary.Entry], deleted: [NoteLibrary.Entry], dictations: [Dictation]) {
        self.notes = notes
        self.deleted = deleted
        self.dictations = dictations.filter { $0.isNote != true }
        look()
    }

    func reset() {
        work?.cancel()
        query = ""
        sections = []
        items = [:]
        (notes, deleted, dictations) = ([], [], [])
        chosen = nil
        copied = nil
        ready = false
    }

    func showAll(_ kind: Kind) { all = kind; look() }

    func step(_ by: Int) {
        let ids = results.map(\.id)
        guard !ids.isEmpty else { return }
        chosen = ids[chosen.flatMap(ids.firstIndex).map { min(max(0, $0 + by), ids.count - 1) } ?? 0]
    }

    func copy(_ text: String, of id: String) {
        Inserter.copy(text)
        copied = id
        Task { try? await Task.sleep(for: .seconds(1.5)); if copied == id { copied = nil } }
    }

    private func look() {
        work?.cancel()
        let seek = Seek(query)
        guard !seek.isEmpty else {
            let recent = notes.prefix(6).map { Self.whole($0, .recent) }
            take(recent.isEmpty ? [] : [Section(kind: .recent, results: recent, count: recent.count)])
            return
        }
        let (notes, deleted, dictations, all, known, settings) = (notes, deleted, dictations, all, items, Self.settings)
        work = Task {
            let done = await Task.detached(priority: .userInitiated) { () -> ([Section], [URL: (changed: Date, items: [Item])]) in
                var items: [URL: (changed: Date, items: [Item])] = [:]
                for (entries, gone) in [(notes, false), (deleted, true)] {
                    for entry in entries {
                        if let old = known[entry.url], old.changed == entry.changed { items[entry.url] = old } else { items[entry.url] = (entry.changed, Self.items(of: entry, gone)) }
                    }
                }
                let talk = dictations.enumerated().map { index, dictation in
                    Item(passage: .init(dictation.text, about: dictation.app ?? "", date: dictation.date), result: Result(
                        id: "dictation-\(index)-\(dictation.date.timeIntervalSince1970)", kind: .dictations, text: dictation.text,
                        line: [Self.day(dictation.date), dictation.app].compactMap(\.self).joined(separator: " · "), place: .dictation(dictation.text)))
                }
                return (Self.sections(seek, Array(items.values.map(\.items).joined()) + talk + settings, all), items)
            }.value
            guard !Task.isCancelled else { return }
            items = done.1
            take(done.0)
        }
    }

    private func take(_ sections: [Section]) {
        self.sections = sections
        ready = true
        // What was chosen stays, unless it is gone or something else was typed.
        if all == nil || !results.contains(where: { $0.id == chosen }) { chosen = results.first?.id }
    }

    // MARK: Away from the main thread

    nonisolated private static func sections(_ seek: Seek, _ items: [Item], _ all: Kind?) -> [Section] {
        var found: [Kind: [(score: Int, date: Date, result: Result)]] = [:]
        for item in items {
            guard let match = seek.match(item.passage) else { continue }
            var result = item.result
            result.forms = match.forms
            found[result.kind, default: []].append((match.score, item.passage.date, result))
        }
        return Kind.allCases.compactMap { kind in
            guard let hits = found[kind] else { return nil }
            let sorted = hits.sorted { ($0.score, $0.date) > ($1.score, $1.date) }.map(\.result)
            if kind == all { return Section(kind: kind, results: Array(sorted.prefix(200)), count: min(200, sorted.count)) }
            // One long call does not take all the places: two from each note, then the others.
            var each: [URL: Int] = [:], first: [Result] = []
            for result in sorted where first.count < 5 {
                if case .note(let entry, _, _) = result.place {
                    if each[entry.url, default: 0] >= 2 { continue }
                    each[entry.url, default: 0] += 1
                }
                first.append(result)
            }
            return Section(kind: kind, results: first, count: sorted.count)
        }
    }

    nonisolated private static func items(of entry: NoteLibrary.Entry, _ gone: Bool) -> [Item] {
        let transcript = entry.note.transcript
        let whole = whole(entry, gone ? .deleted : .notes)
        var out = [Item(passage: .init(whole.text, about: (entry.people + entry.note.tags).joined(separator: " "), date: entry.date), result: whole)]
        // A note without a name goes by its first words, which are found where they were said.
        let named = !NoteModel.isDefault(entry.note.title, for: entry.note.started ?? entry.date)
        if !named, !gone { out = [] }
        for word in entry.people + entry.note.tags {
            out.append(Item(passage: .init(word, about: whole.text, date: entry.date), result: Result(
                id: whole.id + "-about-" + word, kind: whole.kind, text: word, line: whole.text + " · " + whole.line, place: whole.place)))
        }
        if !entry.note.preface.isEmpty {
            out.append(Item(passage: .init(entry.note.preface, date: entry.date), result: Result(
                id: whole.id + "-preface", kind: whole.kind, text: entry.note.preface, line: whole.text + " · " + whole.line, place: whole.place)))
        }
        for beat in transcript.beats where !beat.lines.isEmpty {
            let text = beat.lines.map(\.plain).joined(separator: " "), who = beat.speaker.shown
            out.append(Item(passage: .init(text, about: whole.text + " " + who, date: entry.date), result: Result(
                id: entry.url.path + beat.id, kind: gone ? .deleted : .said, text: text,
                line: [who + " " + MeetingTranscript.clock(beat.start), named ? whole.text : nil, day(entry.date)].compactMap(\.self).joined(separator: " · "),
                place: .note(entry, time: beat.start, picture: nil))))
        }
        for shot in transcript.shots where !shot.text.isEmpty {
            out.append(Item(passage: .init(shot.text.joined(separator: " "), about: whole.text, date: entry.date), result: Result(
                id: entry.url.path + shot.path, kind: gone ? .deleted : .screens, text: shot.text.joined(separator: " "),
                line: [MeetingTranscript.clock(shot.start), whole.text, day(entry.date)].joined(separator: " · "),
                place: .note(entry, time: shot.start, picture: shot.path))))
        }
        return out
    }

    nonisolated private static func whole(_ entry: NoteLibrary.Entry, _ kind: Kind) -> Result {
        Result(id: "\(kind)-" + entry.url.path, kind: kind, text: entry.heading.isEmpty ? String(localized: "Nothing was heard") : entry.heading,
               line: day(entry.date), place: .note(entry, time: nil, picture: nil))
    }

    nonisolated private static func day(_ date: Date) -> String {
        date.formatted(Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
            ? .dateTime.day().month(.abbreviated).hour().minute() : .dateTime.day().month(.abbreviated).year())
    }

    /// Each page, and what is on it, by the names they have there.
    private static var settings: [Item] {
        let on: [SettingsPage: [String]] = [
            .general: [String(localized: "Appearance"), String(localized: "Spoken Language"), String(localized: "Vocabulary"), String(localized: "Play Sounds"),
                       String(localized: "Show Pill When Idle"), String(localized: "Launch at Login"), String(localized: "Update Automatically"),
                       String(localized: "Welcome")],
            .microphones: [String(localized: "Priority")],
            .shortcuts: [String(localized: "Keys")],
            .dictation: [String(localized: "Text Preview"), String(localized: "Smart Cleanup"), String(localized: "Offer Notes for Calls"),
                         String(localized: "Capture Shared Screens"), String(localized: "Show Notes in Spotlight"), String(localized: "Start Notes Automatically")],
            .voices: [String(localized: "Tell Voices Apart"), String(localized: "Known Voices")],
        ]
        return SettingsPage.allCases.flatMap { page in
            ([page.title] + (on[page] ?? [])).map { name in
                Item(passage: .init(name, about: page.title, date: .distantPast), result: Result(
                    id: "settings-\(page)-" + name, kind: .settings, text: name, line: name == page.title ? String(localized: "Settings") : page.title, place: .settings(page)))
            }
        }
    }
}
