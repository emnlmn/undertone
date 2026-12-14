import FluidAudio
import Foundation
import OSLog
import UndertoneCore

/// Parakeet TDT 0.6B v3 on Core ML, on the Neural Engine, through FluidAudio: the same model Otai listens with (ADR 0104 there).
/// The first load downloads the model (about 600 MB, into FluidAudio's cache) and compiles it for the Neural Engine (25-40 s);
/// later launches load it in under a second.
actor Engine {
    enum Failure: LocalizedError {
        case notReady
        var errorDescription: String? { "The speech model is not loaded yet." }
    }

    /// The model. `.ultra` is FluidAudio's newer post-training of v3, same contract; v3 is what Otai measured on Italian.
    static let version: AsrModelVersion = .v3
    static let sampleRate = 16_000.0

    private let log = Logger(subsystem: "Undertone", category: "engine")
    private var manager: AsrManager?
    /// The voice detector: what is read starts at the first word, and a recording with no voice is not read.
    private var vad: VadManager?

    var isReady: Bool { manager != nil }

    func load(vocabulary: [String], progress: @escaping @Sendable (DownloadProgress) -> Void) async throws {
        let started = Date()
        let models = try await AsrModels.downloadAndLoad(version: Self.version, progressHandler: progress)
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        await manager.setCustomVocabulary(vocabulary.map { CustomVocabularyTerm(text: $0) })
        self.manager = manager
        vad = try? await VadManager()
        log.info("Model ready in \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s")
    }

    func setVocabulary(_ terms: [String]) async {
        await manager?.setCustomVocabulary(terms.map { CustomVocabularyTerm(text: $0) })
    }

    /// The samples from just before the first word, or nil when there is no voice in them. Without the detector, all of them.
    func voiced(_ samples: [Float]) async -> [Float]? {
        guard let vad, let windows = try? await vad.process(samples) else { return samples }
        return Insertion.fromFirstWord(
            samples, voice: windows.map(\.probability), window: VadManager.chunkSize, sampleRate: Self.sampleRate
        )
    }

    /// The text of an audio file, in any format AVFoundation reads.
    func transcribe(file: URL) async throws -> String {
        guard let manager else { throw Failure.notReady }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        return try await manager.transcribe(file, decoderState: &state).text
    }

    /// The text of 16 kHz mono samples. A recording under one second is padded with silence: the model refuses very short input.
    /// The text and how long the model took to read it, in seconds.
    func transcribe(_ samples: [Float], quietly: Bool = false) async throws -> (text: String, seconds: Double) {
        guard let manager else { throw Failure.notReady }
        var audio = samples
        let shortest = Int(Self.sampleRate)
        if audio.count < shortest { audio += [Float](repeating: 0, count: shortest - audio.count) }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(audio, decoderState: &state)
        if !quietly { log.info("Read \(Double(samples.count) / Self.sampleRate, format: .fixed(precision: 1)) s of speech in \(result.processingTime, format: .fixed(precision: 2)) s") }
        return (result.text, result.processingTime)
    }
}
