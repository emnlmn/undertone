import AppKit
import FluidAudio
import Observation
import OSLog
import UndertoneCore

/// A note while it is taken and after: what it heard, line by line, and where it is kept. The note window shows it.
@Observable @MainActor
final class NoteModel {
    enum MacSound: Equatable {
        /// Not tapped: macOS before 14.2, or the tap failed.
        case off
        /// Tapped, nothing heard yet (no call yet, or System Audio Recording refused: the tap then gives silence).
        case waiting
        case heard
    }

    var title: String
    let started: Date
    var ended: Date?
    var transcript = MeetingTranscript()
    var microphone: String?
    var macSound: MacSound = .off
    /// The app of the call the note was taken from, when it was: in a call the other side should be heard from this Mac.
    var call: String?
    var file: URL?
    /// When that call began, if the note was there before it.
    var callSince: Date?
    /// There is a call whose shared screens can be kept.
    var linked = false
    /// Whether shared screens are kept, while it records: those of the call going on, or of one that begins later. Nil once it has ended.
    var slides: Bool?

    var recording: Bool { ended == nil }
    /// Seconds between its start and now, or its end, in which nothing was recorded: it was taken up again later.
    private(set) var paused = 0.0
    /// The moment its times are counted from.
    var clock: Date { started.addingTimeInterval(paused) }

    /// The file it was read from, for a note taken before; nil for the Notetaker's own.
    var saved: SavedNote?
    /// In the Trash: nothing writes it again.
    var removed = false
    /// Kept above the others in the list.
    var pinned = false

    init(started: Date) {
        self.started = started
        title = String(localized: "Note · ") + Self.titleDate.string(from: started)
    }

    /// A note taken before, from its file.
    init(_ saved: SavedNote, file: URL, date: Date) {
        started = saved.started ?? date
        title = ""
        self.file = file
        read(saved)
    }

    /// The file as it is now: changed here, or in another app.
    func read(_ saved: SavedNote) {
        self.saved = saved
        title = saved.title.isEmpty ? String(localized: "Note · ") + Self.titleDate.string(from: started) : saved.title
        pinned = saved.pinned
        ended = saved.ended ?? started.addingTimeInterval(saved.duration)
        if transcript != saved.transcript { transcript = saved.transcript }
    }

    /// Seconds from its start to its end, or to now.
    func duration(at now: Date = Date()) -> Double { saved?.duration ?? max(0, (ended ?? now).timeIntervalSince(clock)) }

    /// The title is the one every note begins with: a kind and a moment, not a name the owner gave.
    var untitled: Bool { Self.isDefault(title, for: started) }

    /// As the interface says it: that first title in today's language, whatever the file was written in.
    var shownTitle: String { untitled ? String(localized: "Note · ") + Self.titleDate.string(from: started) : title }

    nonisolated static func isDefault(_ title: String, for date: Date) -> Bool { SavedNote.isDefault(title, for: date) }

    /// What stands before the transcript: the owner's words, a summary.
    var preface: String { saved?.preface ?? extras.preface }

    /// What the file holds that the model does not write by itself, taken from it before it is written again.
    private(set) var extras = NoteExtras()
    /// The file as `extras`, the title and the pin were last taken from it or written to it.
    fileprivate var absorbed: String?

    /// Takes in what was changed in the file since it was last seen: by an agent, or by the owner in another app.
    func absorb(_ file: String) {
        guard file != absorbed else { return }
        var title = title, pinned = pinned, extras = extras
        NoteExtras.absorb(file, since: absorbed, title: &title, pinned: &pinned, extras: &extras)
        if title != self.title { self.title = title }
        if pinned != self.pinned { self.pinned = pinned }
        if extras != self.extras { self.extras = extras }
        absorbed = file
    }

    /// Goes on from where it ended: its times too, whenever that was. A note read from its file is from here on the Notetaker's own.
    fileprivate func takeUp(_ markdown: String?) {
        var length = duration()
        if let markdown {
            let saved = SavedNote(markdown: markdown)
            read(saved)
            length = saved.length
            extras = NoteExtras(markdown: markdown)
            absorbed = markdown
            written = markdown
        }
        saved = nil
        ended = nil
        let now = Date()
        paused = now.timeIntervalSince(started) - length
        callSince = now
    }

    /// Changes the note's file and only what `edit` changes in it: the owner may have written in it since.
    func rewrite(_ edit: (String) -> String) throws {
        guard let file else { return }
        let before = try String(contentsOf: file, encoding: .utf8), after = edit(before)
        guard after != before else { return }
        try after.write(to: file, atomically: true, encoding: .utf8)
        if before == written { written = after }
    }

    var markdown: String {
        transcript.markdown(title: title, header: .init(started: started, ended: ended, voices: transcript.hasVoices, pinned: pinned,
                                                          duration: ended == nil ? nil : duration()), extras: extras)
    }

    /// The file as it was last written, to see whether the owner has changed it since.
    fileprivate(set) var written: String?

    /// "14 December, 17:42": in the interface's language, not half in the system's.
    private static let titleDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale.current
        f.dateFormat = "d MMMM, HH:mm"
        return f
    }()
}

/// A voice of the note being taken, as the page draws it.
struct HeardVoice: Identifiable, Equatable {
    var id: Int
    var name: String?
    var prints: [[Float]]
    /// The owner has named it, here or before.
    var known: Bool
    /// How much of its shape there is, 0...1: it comes with what it says.
    var part = 1.0
}

/// The Notetaker: the microphone ("You") and the Mac's sound ("Them") as two channels, each cut into sentences by the VAD and
/// read by Parakeet while they are spoken, as Otai's `hear` does. The note is written to the Notes folder at every sentence, so
/// nothing is lost if the app stops. No audio is kept. With Tell Voices Apart on for notes, "Them" is divided into its voices, a few
/// seconds after they are heard, and the voices the owner has named are written with their names.
@MainActor
final class Notetaker {
    typealias Channel = MeetingTranscript.Channel

    private(set) var model: NoteModel?
    var isRunning: Bool { model?.recording == true }

    /// The microphone's level, for the pill.
    var onLevel: ((Float) -> Void)?
    /// The level of what plays on the Mac.
    var onTheirLevel: ((Float) -> Void)?
    /// The voices of the note so far, in the order they were first heard, and the last one of each side.
    var onVoices: (([HeardVoice], _ latest: [Channel: HeardVoice]) -> Void)?
    /// The microphone's first sound.
    var onLive: (() -> Void)?

    private let log = Logger(subsystem: "Undertone", category: "notetaker")
    private let engine: Engine
    private var vad: Task<VadManager, Error>?
    private var mic: Recorder?
    private var stopMac: (() -> Void)?
    private var feeds: [Channel: AsyncStream<Chunk>.Continuation] = [:]
    private var workers: [Task<Void, Never>] = []
    private var theirs = Ring(seconds: 40)
    private let screen = SharedScreen()
    /// The call of the open note, for capturing its shared screens from any moment of it.
    private(set) var screenCall: CallApps.App?
    private var watching = false

    /// Whose the sentences of one side are: the others in the call, or the owner and who is in the room with them.
    private struct Side {
        var voices = CallVoices()
        /// The voices are being followed: the sentences wait to be told whose they are.
        var following = false
        /// The voices model numbers its voices from 0 each time it begins: those of a second beginning in one note come after,
        /// and those of the microphone far from the others'.
        var base: Int
        var began = false

        static let microphone = 10_000

        init(_ channel: Channel) { base = channel == .me ? Self.microphone : 0 }
    }

    private var sides: [Channel: Side] = [.me: Side(.me), .them: Side(.them)]
    private var prints: [Int: [Float]] = [:]
    /// The voice that spoke last on each side.
    private var latest: [Channel: Int] = [:]
    /// The voices that have a print, as they came.
    private var order: [Int] = []
    /// The names the owner gave in this note: no likeness changes them.
    private var given: [Int: String] = [:]
    /// The names that were in the file of a note taken up again.
    private var read: [Int: String] = [:]
    /// False while a recording is read from a file: nothing is written.
    private var keeps = true
    /// How many samples of that recording have been read.
    private var taken = 0
    /// Whose voices these are, for the voices model.
    let id = UUID()

    private struct Chunk: Sendable {
        var audio: [Float]
        var arrived: Date
    }

    init(engine: Engine) {
        self.engine = engine
    }

    /// Opens a note. Returns at once: the microphone and the tap come up behind, and the audio waits for the VAD the first time.
    /// With a `call`, and Capture Shared Screens on, what is shared in it is kept as pictures beside the note.
    func start(microphone: Microphones.Input?, call: CallApps.App? = nil) -> NoteModel {
        let model = NoteModel(started: Date())
        forget()
        open(model, microphone: microphone, call: call)
        return model
    }

    private func forget() {
        run = 0
        sides = [.me: Side(.me), .them: Side(.them)]
        prints = [:]
        given = [:]
        read = [:]
        latest = [:]
        order = []
        onVoices?([], [:])
        keeps = true
    }

    /// Takes up again a note: the same file and window, the new lines after the old ones, their times going on from its last. In the note
    /// just stopped a voice is the one it was; in one read from its file the voices have a name or a number, and no print to know them by. With the call it was taken from, its shared screens are kept again too.
    func resume(_ model: NoteModel, microphone: Microphones.Input?, call: CallApps.App?) -> Bool {
        guard !model.recording, self.model?.recording != true, let file = model.file else { return false }
        if model === self.model, model.saved == nil {
            model.takeUp(nil)
        } else {
            guard let markdown = try? String(contentsOf: file, encoding: .utf8) else { return false }
            forget()
            lastCall = nil
            model.takeUp(markdown)
            read = model.transcript.names
        }
        run += 1
        open(model, microphone: microphone, call: call ?? lastCall)
        return true
    }

    /// A call has begun while the note is being taken: it is the note's from here on. Its sound was coming in already, with all of the Mac's;
    /// what is shared in it is kept if Capture Shared Screens is on.
    func join(_ call: CallApps.App) {
        guard let model, model.recording, screenCall?.bundleID != call.bundleID else { return }
        screen.stop()
        watching = false
        screenCall = call
        lastCall = call
        model.linked = true
        capturesScreen(SharedScreen.isOn)
    }

    /// The call of the last note, for taking it up again.
    private var lastCall: CallApps.App?
    /// How many times the note was taken up again: each run counts its sentences from zero, so they are kept apart by it.
    private var run = 0

    private func open(_ model: NoteModel, microphone: Microphones.Input?, call: CallApps.App?) {
        let started = model.clock
        model.microphone = microphone?.name
        self.model = model
        theirs = Ring(seconds: 40)
        if vad == nil {
            vad = Task { try await VadManager(config: VadConfig(defaultThreshold: 0.85)) }
        }

        listen(from: started)

        let mic = Recorder(keepsSamples: false)
        let meFeed = feeds[.me]!
        mic.onChunk = { audio in meFeed.yield(Chunk(audio: audio, arrived: Date())) }
        mic.onLevel = { [weak self] level in
            DispatchQueue.main.async { self?.onLevel?(level) }
        }
        mic.onLive = { [weak self] in
            DispatchQueue.main.async { self?.onLive?() }
        }
        mic.start(device: microphone?.id) { [weak self] error in
            self?.log.error("Microphone failed: \(error.localizedDescription, privacy: .public)")
            self?.model?.microphone = nil
        }
        self.mic = mic

        if #available(macOS 14.2, *) {
            let mac = SystemAudio()
            let themFeed = feeds[.them]!
            mac.onChunk = { [weak self] audio in
                themFeed.yield(Chunk(audio: audio, arrived: Date()))
                let level = Level.meter(audio)
                DispatchQueue.main.async { self?.onTheirLevel?(level) }
            }
            do {
                try mac.start()
                model.macSound = .waiting
                stopMac = { mac.stop() }
            } catch {
                log.error("Mac sound not tapped: \(error.localizedDescription, privacy: .public)")
            }
        }
        screenCall = call
        lastCall = call
        model.linked = call != nil
        watching = false
        capturesScreen(SharedScreen.isOn)
    }

    private func listen(from started: Date) {
        for channel in [Channel.me, .them] {
            let (sound, tell) = AsyncStream<(audio: [Float], at: Int)>.makeStream()
            let (stream, feed) = AsyncStream<Chunk>.makeStream()
            feeds[channel] = feed
            let base = run * 1_000_000
            workers.append(Task {
                await self.listen(channel, stream, started: started, base: base, tell: tell)
            })
            workers.append(Task { await self.follow(channel, sound) })
        }
    }

    /// A recording as if the others had said it in a call, or as if it came from the microphone, as fast as it can be read. Nothing is
    /// written: `keep` does it. Cancelled, it ends with what it has read. `progress` goes from 0 to 1.
    func replay(_ samples: [Float], as channel: Channel = .them, started: Date = Date(), progress: (Double) -> Void = { _ in }) async -> NoteModel {
        let model = start(silently: started)
        var at = 0
        while at < samples.count, !Task.isCancelled {
            // Half a minute ahead of the reading, no more: a long recording is not copied whole, and a cancelled one ends soon.
            guard at - taken < Int(30 * Engine.sampleRate) else {
                try? await Task.sleep(for: .milliseconds(20))
                continue
            }
            progress(Double(taken) / Double(samples.count))
            let next = min(samples.count, at + 1600)
            // The first chunk ends now, so the note must have begun that much earlier.
            feeds[channel]?.yield(Chunk(audio: Array(samples[at..<next]), arrived: model.started.addingTimeInterval(Double(next) / Engine.sampleRate)))
            at = next
        }
        await stop()
        model.ended = started.addingTimeInterval(Double(samples.count) / Engine.sampleRate)
        return model
    }

    /// Writes the note of a recording that was replayed.
    func keep(titled title: String) {
        guard let model else { return }
        model.title = title
        keeps = true
        save()
    }

    private func start(silently started: Date) -> NoteModel {
        let model = NoteModel(started: started)
        self.model = model
        keeps = false
        taken = 0
        theirs = Ring(seconds: 40)
        vad = Task { try await VadManager(config: VadConfig(defaultThreshold: 0.85)) }
        listen(from: model.started)
        return model
    }

    /// Starts or stops keeping the call's shared screens in the open note, at any moment of it: from the offer's switch at the
    /// start, or from the note's window after. Without the permission it is asked, and nothing starts until it is given. With no call yet
    /// it is only on: it starts when one begins.
    func capturesScreen(_ on: Bool) {
        guard let model, model.recording else { return }
        guard on else {
            screen.stop()
            watching = false
            model.slides = false
            return
        }
        model.slides = SharedScreen.permitted
        guard SharedScreen.permitted, let call = screenCall, !watching else { return }
        watching = true
        do {
            screen.onShot = { [weak self, weak model] shot in
                guard let model else { return }
                model.transcript.add(shot)
                self?.save(model)
            }
            screen.onText = { [weak self, weak model] path, lines in
                // Not for a note thrown away: ended without a file, it is not written again.
                guard let model, model.recording || model.file != nil else { return }
                model.transcript.setText(lines, forShot: path)
                self?.save(model)
            }
            let folder = Notes.url(for: model.started).deletingPathExtension()
            screen.start(app: call, started: model.clock, folder: folder)
        }
    }

    /// Ends the note: the open sentences are read to the end and the note is written one last time.
    @discardableResult
    func stop() async -> NoteModel? {
        guard let model, model.recording else { return nil }
        if let mic {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                mic.stop { _ in done.resume() }
            }
        }
        mic = nil
        screen.stop()
        screenCall = nil
        watching = false
        model.linked = false
        model.slides = nil
        stopMac?()
        stopMac = nil
        for feed in feeds.values { feed.finish() }
        feeds = [:]
        for worker in workers { await worker.value }
        workers = []
        model.ended = Date()
        save()
        return model
    }

    /// Ends the note and keeps nothing of it: its file and its pictures are deleted. For a note started by itself and stopped
    /// within its first seconds.
    func discard() async {
        guard let model else { return }
        await stop()
        let file = Notes.url(for: model.started)
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: file.deletingPathExtension())
        model.file = nil
        self.model = nil
    }

    /// Writes the note as Markdown in the Notes folder, once it has a line. `target` is a note that may have ended: a picture's
    /// text can arrive after. `empty`: written with no line yet, for an agent that writes in it.
    func save(_ target: NoteModel? = nil, empty: Bool = false) {
        guard keeps, let model = target ?? model, !model.removed,
              // Once it has a file, that is written even with nothing left: a picture deleted is not to stay in it.
              empty || model.file != nil || !model.transcript.isEmpty || !model.transcript.shots.isEmpty else { return }
        let url = model.file ?? Notes.url(for: model.started)
        do {
            try FileManager.default.createDirectory(at: Notes.folder, withIntermediateDirectories: true)
            // The note is written whole: what was put in its file meanwhile is taken from there first, or it would be lost.
            if let there = try? String(contentsOf: url, encoding: .utf8) { model.absorb(there) }
            let text = model.markdown
            try text.write(to: url, atomically: true, encoding: .utf8)
            model.file = url
            model.written = text
            model.absorbed = text
        } catch {
            log.error("Note not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: One channel

    private func listen(_ channel: Channel, _ stream: AsyncStream<Chunk>, started: Date, base: Int,
                        tell: AsyncStream<(audio: [Float], at: Int)>.Continuation) async {
        var settings = Ear.Settings()
        settings.threshold = 0.85  // FluidAudio's Silero on Core ML, its own default
        settings.release = 0.7
        var ear = Ear(settings: settings)
        var pending: [Float] = []
        var offset: Int?
        var received = 0
        var state = VadStreamState.initial()
        let reader = Reader()

        for await chunk in stream {
            if offset == nil {
                let since = chunk.arrived.timeIntervalSince(started)
                offset = max(0, Int(since * Engine.sampleRate) - chunk.audio.count)
            }
            let at = offset! + received
            received += chunk.audio.count
            tell.yield((chunk.audio, at))
            if channel == .them {
                theirs.append(chunk.audio, at: at)
                if model?.macSound == .waiting, Level.meter(chunk.audio) > 0.05 { model?.macSound = .heard }
            }
            pending += chunk.audio
            while pending.count >= VadManager.chunkSize {
                let window = Array(pending.prefix(VadManager.chunkSize))
                pending.removeFirst(VadManager.chunkSize)
                var probability: Float = 0
                if let vad = try? await vad?.value,
                   let result = try? await vad.processStreamingChunk(window, state: state) {
                    state = result.state
                    probability = result.probability
                }
                for output in ear.push(window, probability: probability) {
                    await read(output.after(base), channel, offset: offset!, reader: reader)
                }
            }
            if !keeps { taken = received }
        }
        for output in ear.flush() {
            await read(output.after(base), channel, offset: offset ?? 0, reader: reader)
        }
        tell.finish()
    }

    /// One channel's reading: the sentences already final (or dropped as echo), and whether a partial is being read.
    @MainActor private final class Reader {
        var closed: Set<Int> = []
        var busy = false
    }

    private func read(_ output: Ear.Output, _ channel: Channel, offset: Int, reader: Reader) async {
        switch output {
        case .partial(let segment, let start, let audio):
            // One partial at a time for each channel; a busy channel skips, so partials never pile up behind the speech.
            // Nobody watches a file being read: its sentences are read once, whole.
            guard keeps, !reader.closed.contains(segment), !reader.busy else { return }
            reader.busy = true
            Task {
                defer { reader.busy = false }
                let text = (try? await engine.transcribe(audio, quietly: true).text).map(Cleanup.clean)
                guard let text, !reader.closed.contains(segment), let model else { return }
                let time = Self.seconds(offset + start)
                // The others coming back from the speakers are not shown as mine even while they are read.
                if channel == .me, Echo.isEchoLine(text, theirs: model.transcript.theirs(around: time),
                                                   macShare: macShare(at: offset + start, count: audio.count)) { return }
                model.transcript.partial(channel, segment: segment, start: time, text: text, waits: sides[channel]!.following)
            }

        case .final(let segment, let start, let audio):
            reader.closed.insert(segment)
            guard let model else { return }
            let time = Self.seconds(offset + start)
            let heard = try? await engine.transcribe(audio, quietly: true)
            let cleaned = Cleanup.clean(heard?.text ?? "")
            let text = await Smart.polish(cleaned, enabled: Smart.inNotes)
            if channel == .me, isEcho(audio, at: offset + start, text: text, time: time) {
                model.transcript.remove(.me, segment: segment)
                log.info("Echo dropped: \(text.count) characters")
                return
            }
            let waits = sides[channel]!.following
            model.transcript.final(channel, segment: segment, start: time, text: text, waits: waits)
            if waits {
                let words = (heard?.words ?? []).map { Turns.Word($0.text, start: time + $0.start, end: time + $0.end) }
                if sides[channel]!.voices.add(segment, words: words, end: time + Self.seconds(audio.count)) { await place(segment, channel) }
            }
            save()
        }
    }

    // MARK: The voices of each side

    /// Gives a side's sound to the voices model while the switch is on, from whenever the model is ready, and its sentences the
    /// voices it finds.
    private func follow(_ channel: Channel, _ sound: AsyncStream<(audio: [Float], at: Int)>) async {
        let line = Voices.Side(taker: id, channel: channel)
        /// From the model's own count of samples to the note's.
        var shift: Int?
        var batch: [Float] = []
        for await (audio, at) in sound {
            guard Voices.inNotes || !keeps else {
                if sides[channel]!.following { await settle(channel) }
                shift = nil
                batch = []
                continue
            }
            if shift == nil {
                // A new note is a new call; one taken up again goes on with its voices.
                guard let (position, new) = await Voices.shared.follow(line, anew: !sides[channel]!.began) else { continue }
                if new, sides[channel]!.began { sides[channel]!.base += 100 }
                sides[channel]!.began = true
                shift = at - position
                sides[channel]!.following = true
            }
            batch += audio
            // Every half second is often enough: the model takes 2.5 s at a time.
            guard batch.count >= Int(Engine.sampleRate / 2) else { continue }
            if let heard = await Voices.shared.hear(line, batch) { await take(heard, channel, shift: shift!) }
            batch = []
        }
        guard let shift else { return }
        if let heard = await Voices.shared.hear(line, batch) { await take(heard, channel, shift: shift) }
        if let heard = await Voices.shared.hearOut(line) { await take(heard, channel, shift: shift) }
        await settle(channel)
    }

    private func take(_ heard: Voices.Heard, _ channel: Channel, shift: Int) async {
        let later = Self.seconds(shift), base = sides[channel]!.base
        let spans = heard.spans.map { Turns.Span(voice: base + $0.voice, start: later + $0.start, end: later + $0.end) }
        let due = sides[channel]!.voices.hear(spans, until: later + heard.until) { span in
            channel == .them ? 0
                : Double(macShare(at: Int(span.start * Engine.sampleRate), count: Int((span.end - span.start) * Engine.sampleRate)))
        }
        for sentence in due { await place(sentence, channel) }
        for (voice, print) in heard.prints { prints[base + voice] = print }
        // An echo of the others on the microphone is nobody there.
        if let last = spans.filter({ sides[channel]!.voices.isPerson($0.voice) }).max(by: { $0.end < $1.end }) { latest[channel] = last.voice }
        defer { tellVoices() }
        if !due.isEmpty || !heard.prints.isEmpty { recognise() }
        if !due.isEmpty || !heard.prints.isEmpty { save() }
    }

    private func place(_ sentence: Int, _ channel: Channel) async {
        var pieces = sides[channel]!.voices.place(sentence)
        if pieces.count > 1 {
            // The sentence was polished whole; cut in two, each part is by itself.
            for index in pieces.indices {
                pieces[index].text = await Smart.polish(Cleanup.clean(pieces[index].text), enabled: Smart.inNotes)
            }
            pieces.removeAll { $0.text.isEmpty }
        }
        model?.transcript.place(channel, segment: sentence, pieces)
    }

    /// No more is coming about the voices: what still waits is placed with what is known.
    private func settle(_ channel: Channel) async {
        for sentence in sides[channel]!.voices.waiting() { await place(sentence, channel) }
        sides[channel]!.following = false
    }

    /// Every voice with a print, as the page draws it: a known one is the person of the book, any other its own print, more of it the more it
    /// has spoken.
    private func tellVoices() {
        guard let onVoices, let model else { return }
        let book = VoiceNames.shared.book
        var all: [Int: HeardVoice] = [:]
        for channel in [Channel.me, .them] {
            let side = prints.filter { ($0.key >= Side.microphone) == (channel == .me) && sides[channel]!.voices.isPerson($0.key) }
            let names = book.names(for: side)
            for (voice, print) in side {
                let person = (given[voice] ?? names[voice]).flatMap { name in book.people.first { $0.name.compare(name, options: .caseInsensitive) == .orderedSame } }
                let label = model.transcript.voices.first { $0.voice == voice }?.speaker ?? (side.count == 1 ? channel == .me ? .me : .them : nil)
                all[voice] = HeardVoice(id: voice, name: person?.name ?? given[voice] ?? label?.shown, prints: person?.prints ?? [print], known: person != nil,
                                        part: person != nil ? 1 : min(1, 0.3 + 0.7 * (sides[channel]!.voices.time(voice) - 3) / 17))
            }
        }
        order += all.keys.filter { !order.contains($0) }.sorted()
        // One person heard on both sides, or twice, is one voice of the conversation.
        var seen: Set<String> = []
        let cast = order.compactMap { all[$0] }.filter { !$0.known || seen.insert($0.name ?? "").inserted }
        onVoices(cast, latest.compactMapValues { all[$0] })
    }

    private func recognise() {
        guard let model else { return }
        // Only who is written in the note: an echo of Anna on the microphone must not take her name from her.
        let written = Set(model.transcript.voices.map(\.voice))
        let names = VoiceNames.shared.book.names(for: prints.filter { written.contains($0.key) && given[$0.key] == nil })
        model.transcript.names = names.filter { !given.values.contains($0.value) }.merging(read) { $1 }.merging(given) { $1 }
    }

    /// The voices of this note heard for long enough to be known again, each with what names it here and in the book.
    func heardVoices() -> [VoiceNames.Heard] {
        guard let model else { return [] }
        let guesses = VoiceNames.shared.book.names(for: prints.filter { voice, _ in
            model.transcript.names[voice] == nil && model.transcript.voices.contains { $0.voice == voice }
        }, guessing: true)
            .filter { !model.transcript.names.values.contains($0.value) }
        return model.transcript.voices.enumerated().compactMap { index, item in
            guard let print = prints[item.voice] else { return nil }
            let said = model.transcript.lines.filter { $0.voice == item.voice }.map(\.text).max { $0.count < $1.count } ?? ""
            return .init(number: index + 1, name: model.transcript.names[item.voice], guess: guesses[item.voice], words: said, print: print,
                         named: { [weak self, weak model] name in
                             if let model { self?.give(name, to: item.voice, in: model) }
                         })
        }
    }

    /// The owner says who a voice of the note is: written in the note, and known from now on if it spoke for long enough.
    func name(_ voice: Int, _ name: String, in model: NoteModel) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, model === self.model else { return }
        if let print = prints[voice], let heard = heardVoices().first(where: { $0.print == print }) {
            VoiceNames.shared.teach(heard, name)
        } else {
            give(name, to: voice, in: model)
        }
    }

    private func give(_ name: String, to voice: Int, in model: NoteModel) {
        guard model === self.model else { return }
        func label() -> String? { model.transcript.voices.first { $0.voice == voice }?.speaker.label }
        let before = label()
        given[voice] = name
        recognise()
        // A note that has ended may have been edited since, in another app: then only the labels change in it.
        guard model.ended != nil, let file = model.file else {
            save(model)
            return
        }
        // Deleted meanwhile: a name does not bring it back.
        guard let now = try? String(contentsOf: file, encoding: .utf8) else { return }
        guard now != model.written else {
            save(model)
            return
        }
        guard let before, let after = label() else { return }
        do {
            try now.replacingOccurrences(of: "\n**\(before)** · ", with: "\n**\(after)** · ").write(to: file, atomically: true, encoding: .utf8)
        } catch {
            log.error("Note not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func isEcho(_ audio: [Float], at position: Int, text: String, time: Double) -> Bool {
        let lead = Echo.maxLag * Echo.frame
        if let mac = theirs.slice(from: position - lead, count: audio.count + lead), Echo.isEcho(mine: audio, theirs: mac) {
            return true
        }
        guard let model else { return false }
        return Echo.isEchoLine(text, theirs: model.transcript.theirs(around: time), macShare: macShare(at: position, count: audio.count))
    }

    /// How much of a stretch of the microphone the Mac was playing sound over.
    private func macShare(at position: Int, count: Int) -> Float {
        theirs.slice(from: position, count: count).map(Echo.activeShare) ?? 0
    }

    private static func seconds(_ samples: Int) -> Double { Double(samples) / Engine.sampleRate }
}

/// The Mac's last seconds of sound, by position from the note's start: for the echo, which compares what the microphone heard
/// with what the Mac played at the same time.
private struct Ring {
    private var audio: [Float] = []
    private var base = 0
    private let capacity: Int

    init(seconds: Double) {
        capacity = Int(seconds * Engine.sampleRate)
    }

    mutating func append(_ samples: [Float], at position: Int) {
        if audio.isEmpty { base = position }
        // A gap (a dropped chunk, sleep) is filled with silence so positions stay true.
        let end = base + audio.count
        if position > end { audio += [Float](repeating: 0, count: position - end) }
        audio += samples
        if audio.count > capacity {
            let drop = audio.count - capacity
            audio.removeFirst(drop)
            base += drop
        }
    }

    func slice(from position: Int, count: Int) -> [Float]? {
        let start = position - base
        guard start >= 0, start + count <= audio.count else { return nil }
        return Array(audio[start..<(start + count)])
    }
}

private extension Ear.Output {
    /// The same output, its sentence numbered after `base`: a note taken up again goes on numbering where it was.
    func after(_ base: Int) -> Ear.Output {
        guard base > 0 else { return self }
        switch self {
        case .partial(let segment, let start, let audio): return .partial(segment: segment + base, start: start, audio: audio)
        case .final(let segment, let start, let audio): return .final(segment: segment + base, start: start, audio: audio)
        }
    }
}
