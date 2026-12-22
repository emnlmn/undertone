import AppKit
import AVFoundation
import FluidAudio
import OSLog
import SwiftUI
import UndertoneCore

/// The owner's voice in the welcome: heard while fn is held, drawn as it is heard. The figure is the real voiceprint, computed again
/// a few times a second from what has been said so far, so it moves until it knows the voice and then stays. The model that draws it is
/// small (about 30 MB) and comes long before the speech model; what was said is read when that one is ready.
///
/// The sound stays in memory, and only until it has been read or the welcome is closed. The voiceprint is saved with the name.
@Observable @MainActor
final class FirstVoice {
    enum Phase { case waiting, listening, drawn }

    /// Seconds of speech, pauses left out, that draw the whole figure.
    static let goal = 6.0
    private static let longest = 20.0

    private(set) var phase: Phase = .waiting
    private(set) var spoken = 0.0
    private(set) var print: [Float]?
    /// What was said, once the speech model has read it.
    private(set) var words: String?
    /// The two small models are here, or will not come: until then fn does nothing and the figure shows it is waiting.
    private(set) var loaded = false
    /// The microphone is taking its time to come up (an iPhone can take a second or two).
    private(set) var opening = false
    /// fn was let go and nothing had been heard.
    private(set) var missed = false
    private(set) var problem: String?
    /// The model that draws did not come: the welcome goes on without the figure.
    private(set) var failed = false
    /// A made-up or recorded voice, for a screenshot: nothing of it is saved.
    private(set) var pretended = false
    @ObservationIgnored let figure = Figure()

    /// The speech model's reading of the samples; nil where only the figure matters.
    @ObservationIgnored var read: (([Float]) async -> String?)?
    @ObservationIgnored var isReady: () -> Bool = { false }

    private let recorder = Recorder(keepsSamples: false)
    private let log = Logger(subsystem: "Undertone", category: "welcome")
    @ObservationIgnored private var feed: AsyncStream<[Float]>.Continuation?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var embedder: Task<CampPlusEmbedder?, Never>?
    @ObservationIgnored private var vad: VadManager?
    @ObservationIgnored private var loadingVad = false
    @ObservationIgnored private var all: [Float] = []
    @ObservationIgnored private var voiced: [Float] = []
    @ObservationIgnored private var drawnAt = 0
    @ObservationIgnored private var pressed = Date()
    @ObservationIgnored private var loudest: Float = 0
    @ObservationIgnored private var drawing = false

    /// There is a figure to look at, even if its last touch is still to come.
    private(set) var sketched = false
    /// The figure is whole, or there will be none.
    var settled: Bool { phase == .drawn && (print != nil || failed) }
    var part: Double { min(1, spoken / Self.goal) }

    /// Gets the two small models, while the owner reads the first line.
    func prepare() {
        if embedder == nil || failed {
            failed = false
            embedder = Task { [log] in
                do {
                    let embedder = try await CampPlusEmbedder.load()
                    // The first drawing is slow: made now, on silence, not on the first word.
                    _ = try? await embedder.embed(audio: [Float](repeating: 0.001, count: 2 * VadManager.chunkSize))
                    return embedder
                } catch {
                    log.error("Voiceprint model not loaded: \(error.localizedDescription, privacy: .public)")
                    return nil
                }
            }
        }
        Task {
            _ = await embedder?.value
            while loadingVad { try? await Task.sleep(for: .milliseconds(50)) }
            // `--loading`: stays as it is, for a screenshot.
            loaded = !CommandLine.arguments.contains("--loading")
            figure.waiting = !loaded
        }
        figure.waiting = !loaded
        if vad == nil, !loadingVad {
            loadingVad = true
            Task {
                vad = try? await VadManager(config: VadConfig(defaultThreshold: 0.35))
                loadingVad = false
            }
        }
    }

    /// Begins again from nothing.
    func reset() {
        close()
        (phase, spoken, print, words, missed, problem, pretended) = (.waiting, 0, nil, nil, false, nil, false)
        (voiced, drawnAt, sketched) = ([], 0, false)
        figure.reset()
    }

    /// The welcome is closed: the microphone too, and the sound is let go of.
    func close() {
        if phase == .listening { recorder.stop { _ in } ; phase = .waiting }
        feed?.finish()
        feed = nil
        worker?.cancel()
        reading?.cancel()
        (all, voiced) = ([], [])
        figure.level = 0
        figure.held = false
        opening = false
    }

    func press() {
        guard loaded, phase == .waiting, Permissions.microphone == .authorized else { return }
        listen()
        (pressed, loudest) = (Date(), 0)
        let feed = self.feed
        recorder.onChunk = { feed?.yield($0) }
        let pressed = pressed
        recorder.onLive = { [weak self, log] in
            log.info("Microphone live \(Date().timeIntervalSince(pressed), format: .fixed(precision: 2)) s after the press")
            DispatchQueue.main.async { self?.opening = false }
        }
        recorder.onLevel = { [weak self] level in
            DispatchQueue.main.async { if self?.phase == .listening { self?.figure.level = Double(level) } }
        }
        Sounds.playStart()
        opening = true
        recorder.start(device: Microphones.current()?.id) { [weak self] error in
            self?.problem = error.localizedDescription
            self?.phase = .waiting
            self?.opening = false
            self?.figure.held = false
            self?.feed?.finish()
        }
    }

    func release() {
        guard phase == .listening else { return }
        Sounds.playStop()
        recorder.stop { [weak self] _ in self?.ended() }
    }

    private func listen() {
        prepare()
        (phase, missed, problem) = (.listening, false, nil)
        figure.held = true
        let (stream, feed) = AsyncStream<[Float]>.makeStream()
        self.feed = feed
        worker = Task { [weak self] in await self?.hear(stream) }
    }

    /// The last of the sound is in: enough, or the figure waits for more of it.
    private func ended() {
        figure.level = 0
        figure.held = false
        opening = false
        feed?.finish()
        feed = nil
        let worker = self.worker
        Task {
            await worker?.value
            log.info("Held \(Date().timeIntervalSince(self.pressed), format: .fixed(precision: 1)) s, \(self.spoken, format: .fixed(precision: 1)) s of speech so far, loudest \(self.loudest, format: .fixed(precision: 2))")
            guard phase == .listening else { return }
            if spoken >= Self.goal { await finish() } else {
                missed = spoken < 0.3
                phase = .waiting
            }
        }
    }

    private func hear(_ stream: AsyncStream<[Float]>) async {
        var state = VadStreamState.initial()
        var pending: [Float] = []
        for await chunk in stream {
            pending += chunk
            while pending.count >= VadManager.chunkSize {
                let window = Array(pending.prefix(VadManager.chunkSize))
                pending.removeFirst(VadManager.chunkSize)
                all += window
                loudest = max(loudest, Level.meter(window))
                let speaks: Bool
                if let vad, let heard = try? await vad.processStreamingChunk(window, state: state) {
                    state = heard.state
                    speaks = heard.probability > 0.35
                } else {
                    // Not here yet: by loudness alone, rather than wait for it.
                    speaks = !Level.isSilent(window, floor: 0.02)
                }
                guard !Task.isCancelled else { return }
                guard speaks else { continue }
                voiced += window
                spoken = Double(voiced.count) / Engine.sampleRate
                figure.part = part
                if spoken >= 0.5, voiced.count - drawnAt >= Int(Engine.sampleRate / 4), !drawing { sketch() }
                if spoken >= Self.longest, phase == .listening { release() }
            }
        }
    }

    /// The figure as it is known so far.
    private func sketch() {
        drawing = true
        drawnAt = voiced.count
        let sound = voiced
        Task {
            if let print = await draw(sound), phase == .listening {
                figure.aim(at: print)
                sketched = true
            }
            drawing = false
        }
    }

    private func draw(_ sound: [Float]) async -> [Float]? {
        guard let embedder = await embedder?.value else { return nil }
        let start = Date()
        let print = try? await embedder.embed(audio: sound)
        log.info("Voiceprint of \(Double(sound.count) / Engine.sampleRate, format: .fixed(precision: 1)) s drawn in \(Date().timeIntervalSince(start), format: .fixed(precision: 3)) s")
        return print
    }

    private func finish() async {
        phase = .drawn
        let print = await draw(voiced)
        self.print = print
        voiced = []
        if let print {
            figure.aim(at: print)
            figure.pulse()
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        } else {
            failed = true
        }
        guard let read else { all = []; return }
        reading = Task {
            while !isReady() {
                try? await Task.sleep(for: .milliseconds(400))
                if Task.isCancelled { return }
            }
            guard !all.isEmpty else { return }
            let text = await read(all)
            all = []
            if !Task.isCancelled, let text, !text.isEmpty { withAnimation(Style.shape) { words = text } }
        }
    }

    // MARK: For development

    /// A recording as if it were being said, at its own pace: the same way through as the microphone's.
    func play(_ samples: [Float]) {
        guard phase == .waiting else { return }
        pretended = true
        listen()
        Task {
            for at in stride(from: 0, to: samples.count, by: 1600) {
                let chunk = Array(samples[at..<min(samples.count, at + 1600)])
                feed?.yield(chunk)
                if phase == .listening { figure.level = Double(Level.meter(chunk)) }
                try? await Task.sleep(for: .milliseconds(100))
            }
            ended()
        }
    }

    func play(path: String) {
        if let samples = try? AudioConverter().resampleAudioFile(path: path) { play(samples) }
    }

    /// A made-up voice, whole or being said, for a screenshot and for the README's recording.
    func pretend(part: Double, saying text: String? = nil) {
        pretended = true
        spoken = part * Self.goal
        figure.part = part
        var seed: UInt64 = 11
        let print = (0..<192).map { _ -> Float in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (Float(seed >> 40) / Float(1 << 24) - 0.5) * 0.25
        }
        if part > 0.12 { figure.aim(at: print) }
        figure.level = part < 1 ? 0.35 + 0.35 * abs(sin(part * 60)) : 0
        phase = part < 1 ? .listening : .drawn
        figure.held = part < 1
        if part >= 1 {
            if self.print == nil { figure.pulse() }
            self.print = print
            words = text
        }
    }
}
