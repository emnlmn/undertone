import AppKit
import AVFoundation
import FluidAudio
import OSLog
import SwiftUI
import UndertoneCore

/// The owner's voice in the welcome: heard while fn is held, drawn as it is heard. The figure is the real voiceprint, computed again
/// every half second from what has been said so far, so it moves until it knows the voice and then stays. The model that draws it is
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
    /// fn was let go and nothing had been heard.
    private(set) var missed = false
    private(set) var problem: String?
    /// The model that draws did not come: the welcome goes on without the figure.
    private(set) var failed = false
    /// A made-up or recorded voice, for a screenshot: nothing of it is saved.
    private(set) var pretended = false
    @ObservationIgnored let figure = Figure()

    /// The speech model's reading of the samples; nil while it is not ready.
    @ObservationIgnored var read: ([Float]) async -> String? = { _ in nil }
    @ObservationIgnored var isReady: () -> Bool = { false }

    private let recorder = Recorder(keepsSamples: false)
    private let log = Logger(subsystem: "Undertone", category: "welcome")
    @ObservationIgnored private var feed: AsyncStream<[Float]>.Continuation?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var embedder: Task<CampPlusEmbedder?, Never>?
    @ObservationIgnored private var vad: Task<VadManager?, Never>?
    @ObservationIgnored private var all: [Float] = []
    @ObservationIgnored private var voiced: [Float] = []
    @ObservationIgnored private var drawnAt = 0
    @ObservationIgnored private var drawing = false

    /// The figure is whole, or there will be none.
    var settled: Bool { phase == .drawn && (print != nil || failed) }
    var part: Double { min(1, spoken / Self.goal) }

    /// Gets the two small models, while the owner reads the first line.
    func prepare() {
        if embedder == nil || failed {
            failed = false
            embedder = Task { [log] in
                do { return try await CampPlusEmbedder.load() } catch {
                    log.error("Voiceprint model not loaded: \(error.localizedDescription, privacy: .public)")
                    return nil
                }
            }
        }
        if vad == nil { vad = Task { try? await VadManager(config: VadConfig(defaultThreshold: 0.6)) } }
    }

    /// Begins again from nothing.
    func reset() {
        close()
        (phase, spoken, print, words, missed, problem, pretended) = (.waiting, 0, nil, nil, false, nil, false)
        (voiced, drawnAt) = ([], 0)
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
    }

    func press() {
        guard phase == .waiting, Permissions.microphone == .authorized else { return }
        listen()
        let feed = self.feed
        recorder.onChunk = { feed?.yield($0) }
        recorder.onLevel = { [weak self] level in
            DispatchQueue.main.async { if self?.phase == .listening { self?.figure.level = Double(level) } }
        }
        Sounds.playStart()
        recorder.start(device: Microphones.current()?.id) { [weak self] error in
            self?.problem = error.localizedDescription
            self?.phase = .waiting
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
        let (stream, feed) = AsyncStream<[Float]>.makeStream()
        self.feed = feed
        worker = Task { [weak self] in await self?.hear(stream) }
    }

    /// The last of the sound is in: enough, or the figure waits for more of it.
    private func ended() {
        figure.level = 0
        feed?.finish()
        feed = nil
        let worker = self.worker
        Task {
            await worker?.value
            guard phase == .listening else { return }
            if spoken >= Self.goal { await finish() } else {
                missed = spoken < 0.3
                phase = .waiting
            }
        }
    }

    private func hear(_ stream: AsyncStream<[Float]>) async {
        let vad = await self.vad?.value
        var state = VadStreamState.initial()
        var pending: [Float] = []
        for await chunk in stream {
            pending += chunk
            while pending.count >= VadManager.chunkSize {
                let window = Array(pending.prefix(VadManager.chunkSize))
                pending.removeFirst(VadManager.chunkSize)
                all += window
                let speaks: Bool
                if let vad, let heard = try? await vad.processStreamingChunk(window, state: state) {
                    state = heard.state
                    speaks = heard.probability > 0.6
                } else {
                    speaks = !Level.isSilent(window)
                }
                guard !Task.isCancelled else { return }
                guard speaks else { continue }
                voiced += window
                spoken = Double(voiced.count) / Engine.sampleRate
                figure.part = part
                if spoken >= 1, voiced.count - drawnAt >= Int(Engine.sampleRate / 2), !drawing { sketch() }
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
            if let print = await draw(sound), phase == .listening { figure.aim(at: print) }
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
                figure.level = Double(Level.meter(chunk))
                try? await Task.sleep(for: .milliseconds(100))
            }
            ended()
        }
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
        if part >= 1 {
            if self.print == nil { figure.pulse() }
            self.print = print
            words = text
        }
    }
}

/// The rings while they are being drawn: each one drifts until its turn comes, then takes its place in the voiceprint. The sound goes
/// through them from the middle out, a ring at a time.
@MainActor
final class Figure {
    static let rings = 12
    private static let points = 16

    /// How much of the figure is drawn, 0...1.
    var part = 0.0
    var level = 0.0
    private var target: [[Double]] = []
    private var shape: [[Double]] = []
    private var formed = [Double](repeating: 0, count: rings)
    /// The level at the last instants, newest first: ring n shows the one of n steps ago.
    private var past = [Double](repeating: 0, count: rings * 3)
    private var beat = 0.0
    private var pulsing = 0.0
    private var last: Date?

    func aim(at print: [Float]) {
        target = Voiceprint.rings(of: [print])
        if shape.isEmpty { shape = target }
    }

    /// One wave of its own: the figure is whole.
    func pulse() { pulsing = 0.22 }

    func reset() {
        (part, level, target, shape) = (0, 0, [], [])
        formed = formed.map { _ in 0 }
        past = past.map { _ in 0 }
    }

    func step(to now: Date) {
        let passed = min(0.1, now.timeIntervalSince(last ?? now))
        last = now
        let settle = 1 - exp(-passed / 0.28)
        for ring in target.indices {
            for point in target[ring].indices { shape[ring][point] += (target[ring][point] - shape[ring][point]) * settle }
        }
        for ring in formed.indices {
            let due = target.isEmpty ? 0 : min(1, max(0, part * Double(Self.rings) - Double(ring)))
            formed[ring] += (due - formed[ring]) * settle
        }
        // A sixtieth of a second to a step, whatever the screen's rate.
        beat += passed * 60
        pulsing = max(0, pulsing - passed)
        while beat >= 1 {
            beat -= 1
            let goal = pulsing > 0 ? 1 : level
            past.removeLast()
            past.insert(past[0] + (goal - past[0]) * 0.35, at: 0)
        }
    }

    func draw(in context: GraphicsContext, size: CGSize, at now: Date, still: Bool) {
        let time = still ? 0 : now.timeIntervalSinceReferenceDate
        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) / 2 * 0.88
        let line = max(1, size.width / 150)
        for ring in 0..<Self.rings {
            let place = Double(ring) / Double(Self.rings - 1)
            let sound = still ? 0 : past[ring * 2]
            let own = formed[ring]
            let points = (0..<Self.points).map { point in
                let angle = Double(point) / Double(Self.points) * 2 * .pi - .pi / 2
                let swell = 0.05 * sin(3 * angle + time * 1.3 + place * 2) + 0.035 * sin(2 * angle - time * 0.9 + place)
                let loose = (Double(ring) + 2.2) / (Double(Self.rings) + 1.6) * 0.82 * (1 + swell)
                let mine = shape.isEmpty ? loose : shape[ring][point]
                let reach = (loose + (mine - loose) * own) * radius * (1 + 0.12 * sound)
                return CGPoint(x: centre.x + cos(angle) * reach, y: centre.y + sin(angle) * reach)
            }
            let light = 0.2 + (0.72 - 0.34 * place) * own + 0.5 * sound
            context.stroke(
                VoiceprintView.closed(points), with: .color(Style.light.opacity(min(1, light))),
                style: StrokeStyle(lineWidth: line * (0.85 + 0.15 * own + 0.5 * sound), lineCap: .round, lineJoin: .round)
            )
        }
    }
}

struct FigureView: View {
    let figure: Figure
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { time in
            Canvas { context, size in
                figure.step(to: time.date)
                figure.draw(in: context, size: size, at: time.date, still: reduceMotion)
            }
        }
        .contentShape(Circle())
    }
}
