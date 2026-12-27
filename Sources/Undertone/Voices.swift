import CoreML
import FluidAudio
import Foundation
import Observation
import OSLog
import UndertoneCore

/// Who is speaking: NVIDIA Nemotron 3 Diarization on Core ML, on the Neural Engine, through FluidAudio. It hears a dictation
/// whole, once it has ended, beside the speech model; each side of a call as it speaks, about 3 s behind (`follow`, `hear`).
/// It tells up to 8 voices apart. Off until the owner turns it on in Settings, for dictation, for notes or for both: only then is the model downloaded (about 190 MB) and prepared, which takes minutes the first time and under
/// a second later. A second, small model (CAM++, about 30 MB) draws the voiceprint
/// that `VoiceNames` recognises a named voice by.
actor Voices {
    static let shared = Voices()

    static var inDictation: Bool { UserDefaults.standard.bool(forKey: "separatesVoices") }
    static var inNotes: Bool { UserDefaults.standard.bool(forKey: "separatesVoicesInNotes") }
    /// Either needs the model.
    static var enabled: Bool { inDictation || inNotes }

    enum State: Equatable, Sendable {
        case off, downloading(Double), preparing, ready, failed

        var isUnderWay: Bool {
            switch self {
            case .downloading, .preparing: true
            case .off, .ready, .failed: false
            }
        }
    }

    /// What the switch is waiting for, watched by Settings.
    @Observable @MainActor
    final class Status {
        fileprivate(set) var state = State.off
        /// For screenshots: a state the real one does not overwrite.
        fileprivate var frozen = false

        func freeze(_ state: State) {
            self.state = state
            frozen = true
        }

        fileprivate func update(_ state: State) {
            if !frozen, state != self.state { self.state = state }
        }
    }

    @MainActor static let status = Status()

    private let log = Logger(subsystem: "Undertone", category: "voices")
    private var diarizer: Nemotron3Diarizer?
    private var models: Nemotron3Models?
    private var calls: [Side: Call] = [:]
    /// How many recordings are being read from a file: they need the model whatever the switches say.
    private var borrowed = 0
    private var embedder: CampPlusEmbedder?
    private var loading: Task<Bool, Never>?

    /// Turns a switch, and loads or lets go of the model.
    @MainActor static func setInDictation(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "separatesVoices")
        apply()
    }

    @MainActor static func setInNotes(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "separatesVoicesInNotes")
        apply()
    }

    /// Makes the model follow the switches: at launch, and at each turn of one.
    @MainActor static func apply() {
        guard enabled else {
            status.update(.off)
            VoiceNames.shared.clearLast()
            Task { await shared.unload() }
            return
        }
        guard !status.state.isUnderWay, status.state != .ready else { return }
        status.update(.preparing)
        Task {
            let loaded = await shared.load()
            status.update(!enabled ? .off : loaded ? .ready : .failed)
            // Turned off while it was loading.
            if !enabled { await shared.unload() }
        }
    }

    func load() async -> Bool {
        if diarizer != nil { return true }
        // Turned off and on again meanwhile: the one load is waited for, not begun twice.
        if let loading { return await loading.value }
        let task = Task { await prepare() }
        loading = task
        defer { loading = nil }
        return await task.value
    }

    private func prepare() async -> Bool {
        let started = Date()
        do {
            // The preset that costs the Neural Engine least for its accuracy; its longer wait does not matter after the end.
            let config = Nemotron3Config.fast32
            let models = try await Nemotron3Models.loadFromHuggingFace(config: config, computeUnits: .cpuAndNeuralEngine) { progress in
                guard case .downloading = progress.phase else { return }
                let part = (progress.fractionCompleted * 100).rounded() / 100
                Task { @MainActor in
                    // The whole of it down, the Neural Engine still has to prepare it.
                    if Self.status.state.isUnderWay { Self.status.update(part < 1 ? .downloading(part) : .preparing) }
                }
            }
            self.models = models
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
        if !Self.enabled, borrowed == 0 { diarizer = nil; models = nil; embedder = nil; calls = [:] }
    }

    /// The model for a recording read from a file, with the switches off too. False when it could not be loaded; `giveBack` follows either way.
    func borrow() async -> Bool {
        borrowed += 1
        return await load()
    }

    /// The recording has been read: its voices are let go, and the model too if no switch wants it.
    func giveBack(_ taker: UUID) {
        borrowed -= 1
        calls = calls.filter { $0.key.taker != taker }
        unload()
    }

    // MARK: A call, as it goes on

    /// One side of what one Notetaker hears: a file can be read while a call is being taken, and their voices are not each other's.
    struct Side: Hashable, Sendable {
        let taker: UUID
        let channel: MeetingTranscript.Channel
    }

    /// One side of the call of the open note, the microphone or the others, or of the last one, which may be taken up again: the model remembers who is who
    /// for as long as this lives. Their sound is kept in memory only, and only until there is enough of each for a voiceprint.
    private struct Call {
        let diarizer: Nemotron3Diarizer
        /// Samples given to it since it began.
        var fed = 0
        /// The sound the voices have not been told apart in yet, from sample `recentStart`.
        var recent: [Float] = []
        var recentStart = 0
        var alone: [Int: [Float]] = [:]
        /// How much of a voice its last voiceprint was drawn from.
        var drawn: [Int: Int] = [:]
    }

    /// What was newly told apart, in seconds from where the call began to be followed, and the voiceprints drawn again.
    struct Heard: Sendable {
        var spans: [Turns.Span] = []
        var until = 0.0
        var prints: [Int: [Float]] = [:]
    }

    /// A voiceprint is drawn at 3 s of a voice alone, and again, better, at 10 and at 20.
    private static let printed = [3, 10, 20].map { $0 * Int(Engine.sampleRate) }

    /// Begins to follow a call, or goes on with the one before. Returns where in it the next sample falls and whether it is a
    /// new one; nil while the model is not ready.
    func follow(_ side: Side, anew: Bool) -> (position: Int, new: Bool)? {
        if !anew, let call = calls[side] { return (call.fed, false) }
        guard let models else { return nil }
        calls[side] = Call(diarizer: Nemotron3Diarizer(config: .fast32, models: models))
        return (0, true)
    }

    /// More of the call's sound; nil when it was not enough to tell more.
    func hear(_ side: Side, _ audio: [Float]) async -> Heard? {
        guard var call = calls[side] else { return nil }
        call.fed += audio.count
        call.recent += audio
        call.diarizer.appendAudio(audio)
        var heard = Heard()
        do {
            var frame = call.diarizer.streamedFrameCount
            let chunks = try call.diarizer.processBufferedAudio()
            for chunk in chunks {
                let start = Double(frame) / 100
                // Even the shortest: the cut between two chunks can leave a crumb of a stretch on one side.
                heard.spans += Nemotron3Diarizer.segments(
                    probabilities: chunk.probabilities, frameCount: chunk.frameCount, minDurationSeconds: 0.05
                ).map { .init(voice: $0.speakerIndex, start: start + Double($0.startSeconds), end: start + Double($0.endSeconds)) }
                frame += chunk.frameCount
            }
            heard.until = Double(frame) / 100
        } catch {
            log.error("Voices of the call not heard: \(error.localizedDescription, privacy: .public)")
        }
        guard heard.until > 0 else {
            calls[side] = call
            return nil
        }
        let most = Self.printed.last!
        for voice in Set(heard.spans.map(\.voice)) where call.alone[voice, default: []].count < most {
            for piece in Turns.alone(voice, in: heard.spans) {
                let from = max(0, Int(piece.lowerBound * Engine.sampleRate) - call.recentStart)
                let to = min(call.recent.count, Int(piece.upperBound * Engine.sampleRate) - call.recentStart)
                if from < to { call.alone[voice, default: []] += call.recent[from..<to] }
            }
        }
        let past = min(call.recent.count, Int(heard.until * Engine.sampleRate) - call.recentStart)
        if past > 0 {
            call.recent.removeFirst(past)
            call.recentStart += past
        }
        var due: [Int: [Float]] = [:]
        for (voice, sound) in call.alone {
            guard let step = Self.printed.last(where: { $0 <= sound.count }), step > call.drawn[voice, default: 0] else { continue }
            call.drawn[voice] = step
            due[voice] = Array(sound.prefix(most))
            // Enough is enough: the sound of this voice is not needed again.
            if step == most { call.alone[voice] = [Float](repeating: 0, count: most) }
        }
        calls[side] = call
        for (voice, sound) in due { heard.prints[voice] = await draw(sound) }
        return heard
    }

    /// The end of the call: what was still waiting for more sound is told apart with silence after it. The call can go on.
    func hearOut(_ side: Side) async -> Heard? {
        guard calls[side] != nil else { return nil }
        return await hear(side, [Float](repeating: 0, count: Int((Nemotron3Config.fast32.latencySeconds + Nemotron3Config.fast32.chunkSeconds) * Engine.sampleRate)))
    }

    private func draw(_ sound: [Float]) async -> [Float]? {
        guard let embedder else { return nil }
        do { return try await embedder.embed(audio: sound) } catch {
            log.error("Voiceprint not drawn: \(error.localizedDescription, privacy: .public)")
            return nil
        }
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
        var alone: [Float] = []
        for piece in Turns.alone(voice, in: spans) {
            let start = min(samples.count, Int(piece.lowerBound * Engine.sampleRate))
            let end = min(samples.count, Int(piece.upperBound * Engine.sampleRate))
            alone += samples[start..<end]
        }
        guard Double(alone.count) >= 2 * Engine.sampleRate else { return nil }
        return await draw(Array(alone.prefix(Int(30 * Engine.sampleRate))))
    }

    /// The text with each turn on its own line after its voice, "Sara: …" or "Voice 2: …"; nil when there is only one voice.
    static func labelled(_ turns: [Turns.Turn], names: [Int: String]) -> String? {
        let turns = turns.map { Turns.Turn(voice: $0.voice, text: Cleanup.clean($0.text)) }.filter { !$0.text.isEmpty }
        guard Set(turns.map(\.voice)).count > 1 else { return nil }
        return turns.map { (names[$0.voice] ?? String(localized: "Voice \($0.voice)")) + ": " + $0.text }.joined(separator: "\n")
    }
}
