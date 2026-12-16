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

    var recording: Bool { ended == nil }

    init(started: Date) {
        self.started = started
        title = String(localized: "Note · ") + Self.titleDate.string(from: started)
    }

    var markdown: String { transcript.markdown(title: title) }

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
/// nothing is lost if the app stops. No audio is kept.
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

    private struct Chunk: Sendable {
        var audio: [Float]
        var arrived: Date
    }

    init(engine: Engine) {
        self.engine = engine
    }

    /// Opens a note. Returns at once: the microphone and the tap come up behind, and the audio waits for the VAD the first time.
    func start(microphone: Microphones.Input?) -> NoteModel {
        let started = Date()
        let model = NoteModel(started: started)
        model.microphone = microphone?.name
        self.model = model
        theirs = Ring(seconds: 40)
        if vad == nil {
            vad = Task { try await VadManager(config: VadConfig(defaultThreshold: 0.85)) }
        }

        for channel in [Channel.me, .them] {
            let (stream, feed) = AsyncStream<Chunk>.makeStream()
            feeds[channel] = feed
            workers.append(Task { await self.listen(channel, stream, started: started) })
        }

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
        return model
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

    /// Writes the note as Markdown in the Notes folder, once it has a line.
    func save() {
        guard let model, !model.transcript.isEmpty else { return }
        let url = model.file ?? Notes.url(for: model.started)
        do {
            try FileManager.default.createDirectory(at: Notes.folder, withIntermediateDirectories: true)
            try model.markdown.write(to: url, atomically: true, encoding: .utf8)
            model.file = url
        } catch {
            log.error("Note not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: One channel

    private func listen(_ channel: Channel, _ stream: AsyncStream<Chunk>, started: Date) async {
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
                    await read(output, channel, offset: offset!, reader: reader)
                }
            }
        }
        for output in ear.flush() {
            await read(output, channel, offset: offset ?? 0, reader: reader)
        }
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
                model.transcript.partial(channel, segment: segment, start: time, text: text)
            }

        case .final(let segment, let start, let audio):
            reader.closed.insert(segment)
            guard let model else { return }
            let time = Self.seconds(offset + start)
            let cleaned = Cleanup.clean((try? await engine.transcribe(audio, quietly: true).text) ?? "")
            let text = await Smart.polish(cleaned, enabled: Smart.inNotes)
            if channel == .me, isEcho(audio, at: offset + start, text: text, time: time) {
                model.transcript.remove(.me, segment: segment)
                log.info("Echo dropped: \(text.count) characters")
                return
            }
            model.transcript.final(channel, segment: segment, start: time, text: text)
            save()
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
