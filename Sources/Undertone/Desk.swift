import AppKit
import SwiftUI
import UndertoneCore

/// Light, dark, or as the Mac is.
enum Look: String, CaseIterable {
    case automatic, light, dark

    static var chosen: Look {
        get { UserDefaults.standard.string(forKey: "appearance").flatMap(Look.init) ?? .automatic }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "appearance") }
    }

    var name: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }

    var appearance: NSAppearance? {
        switch self {
        case .automatic: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// What is on the window, and everything that can be done from it: the list, the page and the menu bar all ask here, so a thing is
/// done one way wherever it is asked.
@Observable @MainActor
final class Desk {
    struct Actions {
        var start: () -> Void
        var stop: () -> Void
        var resume: (NoteModel) -> Void
        var slides: (Bool) -> Void
        /// Who a voice of the Notetaker's own note is.
        var name: (Int, String, NoteModel) -> Void
        /// The note as it is, written to its file.
        var save: (NoteModel) -> Void
        var dictations: () -> [Dictation]
        /// Each group of recordings into a note of its own.
        var importAudio: ([[Recording]], _ into: NoteModel?) -> Void
        var cancelImport: () -> Void
    }

    /// A recording being read from a file, and how much of it has been.
    struct Import: Equatable {
        var name: String
        /// Which note this is, of how many.
        var place = 1
        var count = 1
        var part = 0.0
        /// The note it is added to; nil for one of its own.
        var into: URL?
    }

    enum Shelf { case notes, deleted, settings }

    /// Said at the foot of the list: what has just happened.
    enum Notice: Equatable {
        /// Deleted, and where it is now, to put it back.
        case deleted(URL)
        case problem(String)
    }

    private(set) var shelf = Shelf.notes
    /// The note on the page; nil is the way to begin one.
    var note: NoteModel?
    /// The one open among the deleted.
    var gone: NoteModel?
    /// The Notetaker's note: the one being taken, or the last one, which can go on.
    var own: NoteModel?
    var importing: Import?
    /// The card that asks for a recording is open.
    private(set) var askingAudio = false
    /// The recordings it holds, when there are several: the owner says whether they are one note or many.
    var recordings: [Recording] = []
    /// The note they are to be added to, when the card was opened from it.
    private(set) var addingTo: NoteModel?
    /// A file is held over the window.
    var dropping = false
    var filter = NoteLibrary.Filter()
    /// Narrow, there is room for the list or for the page.
    var narrow = false
    var listing = false
    /// Wide, the list can be put away.
    var folded = false
    /// How wide the list is, as the owner left it.
    var width = UserDefaults.standard.object(forKey: "listWidth") as? Double ?? Desk.usual {
        didSet { if keeps { UserDefaults.standard.set(width, forKey: "listWidth") } }
    }
    /// A preview's choices are not the owner's.
    @ObservationIgnored var keeps = true
    /// The window's own width, which the list leaves enough of to the page.
    var room = 1040.0
    static let usual = 288.0
    static let slimmest = 248.0
    var listWidth: Double { min(max(width, Self.slimmest), max(Self.slimmest, min(420, room - 440))) }

    /// The edge of the list dragged to `x`: pushed well past its slimmest it is put away, and pulled out again it comes back.
    func drag(to x: Double) {
        if x < Self.slimmest / 2 {
            if !folded { toggleList() }
        } else {
            let to = min(max(x, Self.slimmest), max(Self.slimmest, min(420, room - 440)))
            if to != width { width = to }  // before it comes back, so it comes back as wide as it is held
            if folded { toggleList() }
        }
    }

    /// The picture open over the note.
    var slide: String?
    /// The note as its pictures, all at once, instead of its words.
    var sheet = false
    var details = false
    var notice: Notice?
    /// The notes whose days are over are on their way out. It stays so when that fails: once is enough to say it.
    @ObservationIgnored var letting = false
    private(set) var copied = false
    /// Goes up to ask for the keyboard in the title.
    private(set) var renames = 0
    /// The last one answered: a page that comes on for it finds it still to answer.
    @ObservationIgnored var renamed = 0
    var look = Look.chosen { didSet { if keeps { Look.chosen = look }; onLook() } }
    @ObservationIgnored var onLook: () -> Void = {}

    /// The search over everything, when it is up.
    private(set) var seeking = false
    let seeker = Seeker()
    /// The place in a note a result led to, with its words marked there.
    struct Spot: Equatable {
        let file: URL
        let time: Double?
        let picture: String?
        let forms: [String]
        let count: Int
    }
    private(set) var spot: Spot?

    let settings = SettingsState()
    let library = NoteLibrary(folder: Notes.folder)
    let deleted = NoteLibrary(folder: Notes.deleted)
    /// The calm sphere of the empty page, which hears the microphone while a note has no words yet.
    let figure = Figure()
    /// Who is speaking in the note being taken, once their voice is told from the others, and everybody heard in it.
    var speaking: HeardVoice?
    var cast: [HeardVoice] = []
    let actions: Actions
    /// What was done to the notes, for ⌘Z and ⇧⌘Z. The window's own, so what is typed in a field goes in it too.
    @ObservationIgnored let history = UndoManager()

    init(actions: Actions) {
        self.actions = actions
        figure.turning = false
    }

    /// The note on the page now, on whichever shelf.
    var shown: NoteModel? { shelf == .notes ? note : shelf == .deleted ? gone : nil }
    var live: NoteModel? { own?.recording == true ? own : nil }
    var list: Bool { narrow ? listing : !folded }

    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var slideMotion: Animation { still ? Style.fade : Style.slide }
    private var shapeMotion: Animation { still ? Style.fade : Style.shape }

    // MARK: Where one is

    func go(_ to: Shelf) {
        guard to != shelf else { return }
        withAnimation(shapeMotion) { move(to) }
    }

    private func move(_ to: Shelf) {
        guard to != shelf else { return }
        slide = nil
        sheet = false
        notice = nil
        if shelf == .settings, settings.page == .microphones { MicrophoneOrder.shared.seen() }
        if to == .deleted { gone = nil }
        shelf = to
        // Narrow, one arrives at the list of what is there.
        if narrow { listing = to != .notes || note == nil }
    }

    func open(settings page: SettingsPage?) {
        if let page { settings.page = page }
        settings.changes += 1
        go(.settings)
        if narrow { listing = page == nil }
    }

    func open(_ entry: NoteLibrary.Entry) {
        withAnimation(slideMotion) { put(entry) }
    }

    private func put(_ entry: NoteLibrary.Entry) {
        spot = nil
        listing = false
        slide = nil
        guard shown?.file != entry.url else { return }
        sheet = false
        let model = own.flatMap { $0.file == entry.url && !$0.removed ? $0 : nil } ?? NoteModel(entry.note, file: entry.url, date: entry.date)
        if shelf == .deleted { gone = model } else { note = model }
    }

    func show(_ model: NoteModel?) {
        slide = nil
        sheet = false
        listing = false
        shelf = .notes
        note = model
    }

    func toggleList() {
        withAnimation(shapeMotion) { if narrow { listing.toggle() } else { folded.toggle() } }
    }

    func toggleSheet() { withAnimation(shapeMotion) { slide = nil; sheet.toggle() } }

    func toggleDetails() { withAnimation(shapeMotion) { details.toggle() } }

    // MARK: Everything at once

    func seek(_ on: Bool = true) {
        guard on != seeking else { return }
        if on { feed() }
        if on { askAudio(false) }
        withAnimation(Style.fade) { seeking = on }
        if !on { seeker.reset() }
    }

    func feed() {
        // A note being taken is saved at every sentence: the library has it like the others.
        seeker.feed(notes: library.entries, deleted: deleted.entries, dictations: keeps ? actions.dictations() : Self.sample)
    }

    /// A preview does not show what the owner dictated.
    private static let sample = [Dictation(date: .now, text: "Ti mando il contratto firmato entro stasera, poi sentiamoci per il budget.", seconds: 5, app: "Mail")]

    /// A note asked for from outside the window: it is on the page whatever was there.
    func arrive(at entry: NoteLibrary.Entry) {
        withAnimation(shapeMotion) {
            seeking = false
            filter = .init()
            move(.notes)
            put(entry)
            sheet = false
        }
        seeker.reset()
    }

    func open(_ result: Seeker.Result) {
        switch result.place {
        case .dictation(let text): seeker.copy(text, of: result.id)
        case .settings(let page):
            withAnimation(shapeMotion) {
                seeking = false
                settings.page = page
                move(.settings)
                listing = false
            }
            seeker.reset()
        case .note(let entry, let time, let picture):
            let count = (spot?.count ?? 0) + 1
            // All in one: with an animation for each, a part of the window now and then stayed as it was.
            withAnimation(shapeMotion) {
                seeking = false
                // The list has to have it too.
                filter = .init()
                move(result.kind == .deleted ? .deleted : .notes)
                put(entry)
                sheet = false
                spot = Spot(file: entry.url, time: time, picture: picture, forms: result.forms, count: count)
            }
            seeker.reset()
        }
    }

    /// The entries as the list has them, for going up and down.
    var listed: [NoteLibrary.Entry] {
        switch shelf {
        case .notes: library.groups(filter, but: live?.file).flatMap(\.entries)
        case .deleted: deletedNewestFirst
        case .settings: []
        }
    }

    var deletedNewestFirst: [NoteLibrary.Entry] { deleted.entries.sorted { $0.added > $1.added } }

    /// The next or the one before; from nothing, the first.
    @discardableResult
    func step(_ by: Int) -> URL? {
        let entries = listed
        guard !entries.isEmpty else { return nil }
        let now = entries.firstIndex { $0.url == shown?.file }
        let next = entries[now.map { min(max(0, $0 + by), entries.count - 1) } ?? 0]
        open(next)
        return next.url
    }

    /// Esc undoes the last step in: the picture, the list over the page, the filter, the shelf, the note.
    func back() {
        withAnimation(shapeMotion) {
            if seeking { seek(false) }
            else if askingAudio { askAudio(false) }
            else if slide != nil { slide = nil }
            else if spot != nil { spot = nil }
            else if sheet { sheet = false }
            else if narrow, listing, shelf == .notes, note != nil { listing = false }
            else if shelf == .notes, !filter.isEmpty { filter = .init() }
            else if shelf == .deleted, gone != nil { gone = nil }
            else if shelf != .notes { go(.notes) }
            else if note != nil, live == nil { note = nil }
        }
    }

    // MARK: What is done to a note

    /// The open note's file changed in another app, or here: the page follows it.
    func followFiles() {
        if let changed = follow(note, in: library) { withAnimation(Style.fade) { note = changed.note } }
        if let changed = follow(gone, in: deleted) { withAnimation(Style.fade) { gone = changed.note } }
    }

    /// Nil when there is nothing to change on the page; a note read again changes by itself.
    private func follow(_ note: NoteModel?, in library: NoteLibrary) -> (note: NoteModel?, Void)? {
        guard let note, note.saved != nil, let file = note.file, library.ready else { return nil }
        guard let entry = library.entries.first(where: { $0.url == file }) else {
            return FileManager.default.fileExists(atPath: file.path) ? nil : (nil, ())
        }
        if entry.note != note.saved { note.read(entry.note) }
        return nil
    }

    /// More can go in a note that is kept and not being written by somebody else.
    func canGoOn(_ note: NoteModel?) -> Bool {
        guard let note, let file = note.file else { return false }
        return shelf == .notes && !note.recording && !note.removed && live == nil && importing?.into != file
    }

    /// Recording goes on in it, so its words come back on the page.
    func resume(_ note: NoteModel) {
        guard canGoOn(note) else { return }
        slide = nil
        sheet = false
        actions.resume(note)
    }

    /// Audio files into notes. One is read at once; several are shown first, in the order they were recorded.
    func offerAudio(_ urls: [URL]) {
        Task {
            let found = await AudioImport.inOrder(recordings.map(\.url) + urls)
            // Added to an order the owner has made: theirs stays, the new ones follow.
            let all = recordings + found.filter { file in !recordings.contains { $0.id == file.id } }
            guard importing == nil, !all.isEmpty else { return }
            guard all.count > 1 else { return importAudio([all]) }
            askAudio(into: addingTo)
            withAnimation(Style.fade) { recordings = all }
        }
    }

    /// Each group into a note: the list shows how far it is.
    func importAudio(_ groups: [[Recording]]) {
        guard importing == nil else { return }
        let note = addingTo
        askAudio(false)
        go(.notes)
        actions.importAudio(groups, note)
    }

    func askAudio(_ on: Bool = true, into note: NoteModel? = nil) {
        guard on != askingAudio, !on || importing == nil else { return }
        if on { seek(false) }
        withAnimation(Style.fade) {
            askingAudio = on
            addingTo = note
            recordings = []
        }
    }

    func chooseAudio() {
        let urls = AudioImport.choose()
        if !urls.isEmpty { offerAudio(urls) }
    }

    func beginRename() {
        guard shelf == .notes, note != nil else { return }
        listing = false
        renames += 1
    }

    func rename(_ note: NoteModel, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != note.title, !note.removed else { return }
        let before = note.title
        note.title = title
        guard change(note, undo: { note.title = before }, { SavedNote.retitled($0, to: title) }) else { return }
        remember(String(localized: "Rename"), of: note) { $0.rename($1, to: before) }
    }

    func pin(_ note: NoteModel) {
        note.pinned.toggle()
        let pinned = note.pinned
        guard change(note, undo: { note.pinned = !pinned }, { SavedNote.setting("pinned", to: pinned ? "true" : nil, in: $0) }) else { return }
        remember(pinned ? String(localized: "Pin") : String(localized: "Unpin"), of: note) { if $1.pinned == pinned { $0.pin($1) } }
    }

    func pin(_ entry: NoteLibrary.Entry) { pin(model(of: entry)) }

    private func model(of entry: NoteLibrary.Entry) -> NoteModel {
        [note, own].compactMap(\.self).first { $0.file == entry.url && !$0.removed } ?? NoteModel(entry.note, file: entry.url, date: entry.date)
    }

    // MARK: The way back

    /// Puts the way back from what was just done in the history; done while going back, it is the way forward again.
    private func remember(_ name: String, _ back: @escaping @MainActor (Desk) -> Void) {
        history.registerUndo(withTarget: self) { desk in
            MainActor.assumeIsolated {
                // It is seen where it happens.
                if desk.shelf == .settings { desk.go(.notes) }
                back(desk)
            }
        }
        // Going back and forward it keeps the name it had.
        if !history.isUndoing, !history.isRedoing { history.setActionName(name) }
    }

    /// The same for a change in a note, which by then can be on the page, being taken, or only a file.
    private func remember(_ name: String, of note: NoteModel, _ back: @escaping @MainActor (Desk, NoteModel) -> Void) {
        remember(name) { desk in
            if !note.removed, note === desk.note || note === desk.own { return back(desk, note) }
            guard let file = note.file, let entry = NoteLibrary.entry(at: file, date: note.started) else { return desk.fail(CocoaError(.fileNoSuchFile)) }
            back(desk, desk.model(of: entry))
        }
    }

    /// While it is taken every sentence writes the whole file; after, only what changed in it. False when it could not be written.
    private func change(_ note: NoteModel, undo: () -> Void, _ edit: (String) -> String) -> Bool {
        if note.recording { actions.save(note); return true }
        do {
            try note.rewrite(edit)
            library.refresh()
            return true
        } catch {
            undo()
            fail(error)
            return false
        }
    }

    func name(_ voice: Int, _ name: String, in note: NoteModel) {
        guard note.saved != nil else { actions.name(voice, name, note); return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let label = note.transcript.voices.first(where: { $0.voice == voice })?.speaker.label, let file = note.file else { return }
        do {
            let before = try String(contentsOf: file, encoding: .utf8)
            try replace(before, with: SavedNote.relabelled(before, from: label, to: name), in: note)
        } catch { fail(error) }
    }

    /// The whole file, for what can't be told back from the result: two voices given one name. Only if nobody changed it since.
    private func replace(_ before: String, with after: String, in note: NoteModel) throws {
        guard after != before else { return }
        var same = false
        try note.rewrite { same = $0 == before; return same ? after : $0 }
        guard same else { throw CocoaError(.fileWriteUnknown) }
        note.read(SavedNote(markdown: after))
        library.refresh()
        remember(String(localized: "Rename"), of: note) { desk, note in
            do { try desk.replace(after, with: before, in: note) } catch { desk.fail(error) }
        }
    }

    /// As the file is: it may have words of the owner's. A note with nothing in it has no file.
    func copy(_ note: NoteModel) {
        Inserter.copy(note.file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? note.markdown)
        withAnimation(Style.fade) { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(Style.fade) { copied = false }
        }
    }

    /// Sentences with other marks in them, by their id: in the note's file, and only there in it.
    func mark(_ texts: [String: String], in note: NoteModel) {
        let before = Self.sentences(texts.keys, in: note)
        do {
            if note.recording {
                for (line, text) in texts { note.transcript.reword(line, to: text) }
                actions.save(note)
            } else {
                var missing = false
                try note.rewrite { markdown in
                    var out = markdown
                    for (number, turn) in note.transcript.turns.enumerated() where turn.lines.contains(where: { texts[$0.id] != nil }) {
                        guard let next = SavedNote.rewording(turn: number, turn.lines.map { ($0.text, texts[$0.id] ?? $0.text) }, in: out) else { missing = true; return markdown }
                        out = next
                    }
                    return out
                }
                if missing { throw CocoaError(.fileReadCorruptFile) }
                for (line, text) in texts { note.transcript.reword(line, to: text) }
            }
            if before != texts {
                remember(String(localized: "Highlight"), of: note) { desk, note in
                    // The same sentences, as they were left.
                    guard Self.sentences(texts.keys, in: note) == texts else { return desk.fail(CocoaError(.fileWriteUnknown)) }
                    desk.mark(before, in: note)
                }
            }
        } catch { fail(error) }
        library.refresh()
    }

    private static func sentences(_ ids: Dictionary<String, String>.Keys, in note: NoteModel) -> [String: String] {
        Dictionary(note.transcript.lines.filter { ids.contains($0.id) }.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
    }

    /// The slide asked about: deleted for good, it is the one thing here that has no way back.
    var doubted: MeetingTranscript.Shot?

    /// Asks about the slide that is open.
    func doubtSlide() {
        guard shelf == .notes else { return }
        doubted = note?.transcript.shots.first { $0.path == slide }
    }

    /// The picture and the text read in it, out of the note and off the disk at once, not into the Trash: it can be what nobody should have seen.
    /// First out of the note's file; then the picture, and if that stays it is said.
    func delete(_ shot: MeetingTranscript.Shot, from note: NoteModel) {
        let shots = note.transcript.shots, place = shots.firstIndex(of: shot)
        do {
            if note.recording {
                note.transcript.removeShot(shot.path)
                actions.save(note)
                if let file = note.file, try String(contentsOf: file, encoding: .utf8) != note.markdown { throw CocoaError(.fileWriteUnknown) }
            } else {
                try note.rewrite { SavedNote.removing(shot: shot.path, from: $0) }
            }
            let picture = Notes.folder.appendingPathComponent(shot.path)
            withAnimation(shapeMotion) {
                note.transcript.removeShot(shot.path)
                if slide == shot.path { slide = place.flatMap { shots.indices.contains($0 + 1) ? shots[$0 + 1].path : $0 > 0 ? shots[$0 - 1].path : nil } }
                if note.transcript.shots.isEmpty { sheet = false }
            }
            ShotImages.shared.forget(picture)
            if FileManager.default.fileExists(atPath: picture.path) { try FileManager.default.removeItem(at: picture) }
            let folder = picture.deletingLastPathComponent()
            if folder.standardizedFileURL != Notes.folder.standardizedFileURL, (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
                try? FileManager.default.removeItem(at: folder)
            }
        } catch {
            let why = error.localizedDescription
            withAnimation(Style.fade) { notice = .problem(String(localized: "The slide could not be deleted: \(why)")) }
        }
        library.refresh()
    }

    func canDelete(_ note: NoteModel?) -> Bool { note?.file != nil && note?.recording == false && slide == nil }

    /// Into the deleted notes, for 30 days. In the list the next note takes its place, so several can be looked at and let go.
    func delete(_ url: URL) {
        guard live?.file != url else { return }
        let entries = listed, place = entries.firstIndex { $0.url == url }, shown = note?.file == url
        do {
            let now = try NoteLibrary.move(url, to: Notes.deleted)
            remember(String(localized: "Delete Note")) { $0.putBack(now, opening: shown) }
            if let own, own.file == url { own.removed = true }
            withAnimation(slideMotion) {
                if note?.file == url {
                    note = nil
                    if !narrow, let place, entries.count > 1 { open(entries[place + 1 < entries.count ? place + 1 : place - 1]) }
                    if narrow { listing = true }
                }
                notice = .deleted(now)
            }
        } catch { fail(error, moving: true) }
        library.refresh()
        deleted.refresh()
    }

    /// The button beside "Note deleted": the same as ⌘Z, unless something else was done since.
    func undoDelete(_ url: URL) {
        if history.canUndo, history.undoActionName == String(localized: "Delete Note") { history.undo() } else { putBack(url) }
    }

    /// `opening`: it was on the page when it was deleted, and comes back there.
    func putBack(_ url: URL, opening: Bool = false) {
        do {
            let now = try NoteLibrary.move(url, to: Notes.folder)
            remember(String(localized: "Put Back")) { $0.delete(now) }
            if let own, own.file == now { own.removed = false }
            withAnimation(slideMotion) {
                if gone?.file == url { gone = nil }
                notice = nil
                if opening, shelf == .notes, let date = NoteFiles.date(ofID: NoteFiles.id(of: now)), let entry = NoteLibrary.entry(at: now, date: date) { put(entry) }
            }
        } catch { fail(error, moving: true) }
        library.refresh()
        deleted.refresh()
    }

    /// Before their days are over: into the Mac's Trash, where they can still be found.
    func discard(_ urls: [URL]) {
        Task {
            do {
                try await NoteLibrary.discard(urls)
                withAnimation(slideMotion) { if let file = gone?.file, urls.contains(file) { gone = nil } }
                letting = false
            } catch { fail(error, moving: true) }
            deleted.refresh()
        }
    }

    private func fail(_ error: Error, moving: Bool = false) {
        let why = error.localizedDescription
        let words = moving ? String(localized: "The note could not be moved: \(why)") : String(localized: "The note could not be saved: \(why)")
        withAnimation(Style.fade) { notice = .problem(words) }
    }
}
