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
    /// Whether the shared screens of the call are being kept, while it records; nil without a call to capture.
    var slides: Bool?

    var recording: Bool { ended == nil }
    /// Ended, kept, and still the Notetaker's last note: it can go on.
    var canResume = false

    init(started: Date) {
        self.started = started
        title = String(localized: "Note · ") + Self.titleDate.string(from: started)
    }

    var markdown: String {
        transcript.markdown(title: title, header: .init(started: started, ended: ended, voices: transcript.hasVoices))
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
    private var screenCall: CallApps.App?

    /// Whose the others' sentences are.
    private var voices = CallVoices()
    /// The voices are being followed: the sentences of the others wait to be told whose they are.
    private var following = false
    /// The voices model numbers its voices from 0 each time it begins: those of a second beginning in one note come after.
    private var voiceBase = -100
    private var prints: [Int: [Float]] = [:]
    /// The names the owner gave in this note: no likeness changes them.
    private var given: [Int: String] = [:]
    /// False for a recording read from a file, for development: nothing is written.
    private var keeps = true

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
        self.model?.canResume = false
        let model = NoteModel(started: Date())
        run = 0
        voices = CallVoices()
        voiceBase = -100
        prints = [:]
        given = [:]
        keeps = true
        open(model, microphone: microphone, call: call)
        return model
    }

    /// Takes up again the note just stopped, the last one: the same file and window, the new lines after the old ones, their
    /// times still counted from the note's start. With the call it was taken from, its shared screens are kept again too.
    func resume(_ model: NoteModel, microphone: Microphones.Input?) -> Bool {
        guard model === self.model, !model.recording else { return false }
        model.ended = nil
        model.canResume = false
        run += 1
        open(model, microphone: microphone, call: lastCall)
        return true
    }

    /// The call of the last note, for taking it up again.
    private var lastCall: CallApps.App?
    /// How many times the note was taken up again: each run counts its sentences from zero, so they are kept apart by it.
    private var run = 0

    private func open(_ model: NoteModel, microphone: Microphones.Input?, call: CallApps.App?) {
        let started = model.started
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
            mac.onChunk = { audio in themFeed.yield(Chunk(audio: audio, arrived: Date())) }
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
        if call != nil { model.slides = false }
        capturesScreen(SharedScreen.isOn)
    }

    private func listen(from started: Date) {
        let (sound, tell) = AsyncStream<(audio: [Float], at: Int)>.makeStream()
        for channel in [Channel.me, .them] {
            let (stream, feed) = AsyncStream<Chunk>.makeStream()
            feeds[channel] = feed
            let base = run * 1_000_000
            workers.append(Task {
                await self.listen(channel, stream, started: started, base: base, tell: channel == .them ? tell : nil)
            })
        }
        workers.append(Task { await self.follow(sound) })
    }

    /// Development: a recording as if the others had said it in a call, as fast as it can be read. Nothing is written.
    func replay(_ samples: [Float]) async -> NoteModel {
        let model = start(silently: true)
        var at = 0
        while at < samples.count {
            let next = min(samples.count, at + 1600)
            // The first chunk ends now, so the note must have begun that much earlier.
            feeds[.them]?.yield(Chunk(audio: Array(samples[at..<next]), arrived: model.started.addingTimeInterval(Double(next) / Engine.sampleRate)))
            at = next
        }
        await stop()
        return model
    }

    private func start(silently: Bool) -> NoteModel {
        let model = NoteModel(started: Date())
        self.model = model
        keeps = false
        theirs = Ring(seconds: 40)
        vad = Task { try await VadManager(config: VadConfig(defaultThreshold: 0.85)) }
        listen(from: model.started)
        return model
    }

    /// Starts or stops keeping the call's shared screens in the open note, at any moment of it: from the offer's switch at the
    /// start, or from the note's window after. Without the permission it is asked, and nothing starts until it is given.
    func capturesScreen(_ on: Bool) {
        guard let model, model.recording, let call = screenCall else { return }
        guard on else {
            screen.stop()
            model.slides = false
            return
        }
        guard SharedScreen.permitted else { return }
        if model.slides == true { return }
        model.slides = true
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
            screen.start(app: call, started: model.started, folder: folder)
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
        model.slides = nil
        stopMac?()
        stopMac = nil
        for feed in feeds.values { feed.finish() }
        feeds = [:]
        for worker in workers { await worker.value }
        workers = []
        model.ended = Date()
        save()
        model.canResume = model.file != nil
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
        model.canResume = false
        self.model = nil
    }

    /// Writes the note as Markdown in the Notes folder, once it has a line. `target` is a note that may have ended: a picture's
    /// text can arrive after.
    func save(_ target: NoteModel? = nil) {
        guard keeps, let model = target ?? model, !model.transcript.isEmpty || !model.transcript.shots.isEmpty else { return }
        let url = model.file ?? Notes.url(for: model.started)
        do {
            try FileManager.default.createDirectory(at: Notes.folder, withIntermediateDirectories: true)
            let text = model.markdown
            try text.write(to: url, atomically: true, encoding: .utf8)
            model.file = url
            model.written = text
        } catch {
            log.error("Note not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: One channel

    private func listen(_ channel: Channel, _ stream: AsyncStream<Chunk>, started: Date, base: Int,
                        tell: AsyncStream<(audio: [Float], at: Int)>.Continuation?) async {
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
            if channel == .them {
                theirs.append(chunk.audio, at: at)
                tell?.yield((chunk.audio, at))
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
        }
        for output in ear.flush() {
            await read(output.after(base), channel, offset: offset ?? 0, reader: reader)
        }
        tell?.finish()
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
            guard !reader.closed.contains(segment), !reader.busy else { return }
            reader.busy = true
            Task {
                defer { reader.busy = false }
                let text = (try? await engine.transcribe(audio, quietly: true).text).map(Cleanup.clean)
                guard let text, !reader.closed.contains(segment), let model else { return }
                let time = Self.seconds(offset + start)
                // The others coming back from the speakers are not shown as mine even while they are read.
                if channel == .me, Echo.isEchoLine(text, theirs: model.transcript.theirs(around: time),
                                                   macShare: macShare(at: offset + start, count: audio.count)) { return }
                model.transcript.partial(channel, segment: segment, start: time, text: text, waits: channel == .them && following)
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
            let waits = channel == .them && following
            model.transcript.final(channel, segment: segment, start: time, text: text, waits: waits)
            if waits {
                let words = (heard?.words ?? []).map { Turns.Word($0.text, start: time + $0.start, end: time + $0.end) }
                if voices.add(segment, words: words, end: time + Self.seconds(audio.count)) { await place(segment) }
            }
            save()
        }
    }

    // MARK: The voices of the others

    /// Gives the others' sound to the voices model while the switch is on, from whenever the model is ready, and their
    /// sentences the voices it finds.
    private func follow(_ sound: AsyncStream<(audio: [Float], at: Int)>) async {
        /// From the model's own count of samples to the note's.
        var shift: Int?
        var batch: [Float] = []
        for await (audio, at) in sound {
            guard Voices.inNotes || !keeps else {
                if following { await settle() }
                shift = nil
                batch = []
                continue
            }
            if shift == nil {
                // A new note is a new call; one taken up again goes on with its voices.
                guard let (position, new) = await Voices.shared.follow(anew: voiceBase < 0) else { continue }
                if new { voiceBase += 100 }
                shift = at - position
                following = true
            }
            batch += audio
            // Every half second is often enough: the model takes 2.5 s at a time.
            guard batch.count >= Int(Engine.sampleRate / 2) else { continue }
            if let heard = await Voices.shared.hear(batch) { await take(heard, shift: shift!) }
            batch = []
        }
        guard let shift else { return }
        if let heard = await Voices.shared.hear(batch) { await take(heard, shift: shift) }
        if let heard = await Voices.shared.hearOut() { await take(heard, shift: shift) }
        await settle()
    }

    private func take(_ heard: Voices.Heard, shift: Int) async {
        let later = Self.seconds(shift)
        let spans = heard.spans.map { Turns.Span(voice: voiceBase + $0.voice, start: later + $0.start, end: later + $0.end) }
        let due = voices.hear(spans, until: later + heard.until)
        for sentence in due { await place(sentence) }
        for (voice, print) in heard.prints { prints[voiceBase + voice] = print }
        if !heard.prints.isEmpty { recognise() }
        if !due.isEmpty || !heard.prints.isEmpty { save() }
    }

    private func place(_ sentence: Int) async {
        var pieces = voices.place(sentence)
        if pieces.count > 1 {
            // The sentence was polished whole; cut in two, each part is by itself.
            for index in pieces.indices {
                pieces[index].text = await Smart.polish(Cleanup.clean(pieces[index].text), enabled: Smart.inNotes)
            }
            pieces.removeAll { $0.text.isEmpty }
        }
        model?.transcript.place(segment: sentence, pieces)
    }

    /// No more is coming about the voices: what still waits is placed with what is known.
    private func settle() async {
        for sentence in voices.waiting() { await place(sentence) }
        following = false
    }

    private func recognise() {
        guard let model else { return }
        let names = VoiceNames.shared.book.names(for: prints.filter { given[$0.key] == nil })
        model.transcript.names = names.filter { !given.values.contains($0.value) }.merging(given) { $1 }
    }

    /// The voices of this note heard for long enough to be known again, each with what names it here and in the book.
    func heardVoices() -> [VoiceNames.Heard] {
        guard let model else { return [] }
        let guesses = VoiceNames.shared.book.names(for: prints.filter { model.transcript.names[$0.key] == nil }, guessing: true)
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
        guard model.ended != nil, let file = model.file, let now = try? String(contentsOf: file, encoding: .utf8), now != model.written else {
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
