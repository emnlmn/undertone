import CoreML
import FluidAudio
import Foundation
import OSLog
import UndertoneCore

/// Who is speaking in a dictation: NVIDIA Nemotron 3 Diarization on Core ML, on the Neural Engine, through FluidAudio. It hears
/// the whole recording once it has ended, beside the speech model, and tells up to 8 voices apart. Off until the owner turns it
/// on in Settings: only then is the model downloaded (about 190 MB) and prepared, which takes minutes the first time and under
/// a second later. A second, small model (CAM++, about 30 MB) draws the voiceprint
/// that `VoiceNames` recognises a named voice by.
actor Voices {
    static let shared = Voices()

    private static let key = "separatesVoices"
    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    enum State: Equatable, Sendable { case off, preparing, ready, failed }
    /// For the menu: what the switch is waiting for.
    @MainActor private(set) static var state = State.off

    private let log = Logger(subsystem: "Undertone", category: "voices")
    private var diarizer: Nemotron3Diarizer?
    private var embedder: CampPlusEmbedder?
    private var loading = false

    /// Turns the switch, and loads or lets go of the model.
    @MainActor static func toggle() {
        enabled.toggle()
        apply()
    }

    /// Makes the model follow the switch: at launch, and at each turn of it.
    @MainActor static func apply() {
        guard enabled else {
            state = .off
            VoiceNames.shared.clearLast()
            Task { await shared.unload() }
            return
        }
        guard state != .preparing, state != .ready else { return }
        state = .preparing
        Task {
            let loaded = await shared.load()
            state = !enabled ? .off : loaded ? .ready : .failed
        }
    }

    func load() async -> Bool {
        if diarizer != nil { return true }
        guard !loading else { return false }
        loading = true
        defer { loading = false }
        let started = Date()
        do {
            // The preset that costs the Neural Engine least for its accuracy; its longer wait does not matter after the end.
            let config = Nemotron3Config.fast32
            let models = try await Nemotron3Models.loadFromHuggingFace(config: config, computeUnits: .cpuAndNeuralEngine)
            diarizer = Nemotron3Diarizer(config: config, models: models)
            // Without it the voices are still told apart, with no names.
            do { embedder = try await CampPlusEmbedder.load() } catch {
                log.error("Voiceprints not loaded: \(error.localizedDescription, privacy: .public)")
            }
            log.info("Voices ready in \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s")
            return true
        } catch {
            log.error("Voices not loaded: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func unload() {
        if !Self.enabled { diarizer = nil; embedder = nil }
    }

    /// The stretches of each voice in 16 kHz mono samples; none before the model is ready, or if it fails: the text is then
    /// written as with the switch off.
    func spans(_ samples: [Float]) -> [Turns.Span] {
        guard let diarizer else { return [] }
        let started = Date()
        do {
            let (probabilities, frames) = try diarizer.processComplete(samples)
            let segments = Nemotron3Diarizer.segments(probabilities: probabilities, frameCount: frames)
            log.info("\(Set(segments.map(\.speakerIndex)).count) voices heard in \(Date().timeIntervalSince(started), format: .fixed(precision: 2)) s")
            return segments.map { .init(voice: $0.speakerIndex, start: Double($0.startSeconds), end: Double($0.endSeconds)) }
        } catch {
            log.error("Voices not heard: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// The voiceprint of one voice, from up to 30 s of it speaking alone; nil under 2 s, too little to know a voice by.
    func print(of voice: Int, in spans: [Turns.Span], samples: [Float]) async -> [Float]? {
        guard let embedder else { return nil }
        var alone: [Float] = []
        for piece in Turns.alone(voice, in: spans) {
            let start = min(samples.count, Int(piece.lowerBound * Engine.sampleRate))
            let end = min(samples.count, Int(piece.upperBound * Engine.sampleRate))
            alone += samples[start..<end]
        }
        guard Double(alone.count) >= 2 * Engine.sampleRate else { return nil }
        do { return try await embedder.embed(audio: Array(alone.prefix(Int(30 * Engine.sampleRate)))) } catch {
            log.error("Voiceprint not drawn: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The text with each turn on its own line after its voice, "Giulia: …" or "Voice 2: …"; nil when there is only one voice.
    static func labelled(_ turns: [Turns.Turn], names: [Int: String]) -> String? {
        let turns = turns.map { Turns.Turn(voice: $0.voice, text: Cleanup.clean($0.text)) }.filter { !$0.text.isEmpty }
        guard Set(turns.map(\.voice)).count > 1 else { return nil }
        return turns.map { (names[$0.voice] ?? String(localized: "Voice \($0.voice)")) + ": " + $0.text }.joined(separator: "\n")
    }
}
