import FluidAudio
import Foundation
import OSLog
import UndertoneCore

/// Parakeet TDT 0.6B v3 on Core ML, on the Neural Engine, through FluidAudio: the same model Otai listens with (ADR 0104 there).
/// The first load downloads the model (about 470 MB, into FluidAudio's cache) and compiles it for the Neural Engine (25-40 s);
/// later launches load it in under a second.
/// The language hint: nil is automatic (the model recognises the language). A hint makes the decoder skip tokens of another
/// script, which keeps a language away from its look-alikes; it does not force the language.
enum SpokenLanguage {
    private static let key = "spokenLanguage"
    static var chosen: Language? {
        get { UserDefaults.standard.string(forKey: key).flatMap(Language.init(rawValue:)) }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: key) }
    }
    static func name(_ language: Language) -> String {
        Locale.current.localizedString(forLanguageCode: language.rawValue)?.localizedCapitalized ?? language.rawValue
    }
}

actor Engine {
    enum Failure: LocalizedError {
        case notReady
        var errorDescription: String? { String(localized: "The speech model is not loaded yet.") }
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

    /// The voice detector's verdict on one window of a stream (`VadManager.chunkSize` samples): the probability of speech and the
    /// state to hand to the next window. Nil before the detector is loaded.
    func speech(_ window: [Float], state: VadStreamState) async -> (probability: Float, state: VadStreamState)? {
        guard let vad, let result = try? await vad.processStreamingChunk(window, state: state) else { return nil }
        return (result.probability, result.state)
    }

    /// The text of an audio file, in any format AVFoundation reads.
    func transcribe(file: URL) async throws -> String {
        guard let manager else { throw Failure.notReady }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        return try await manager.transcribe(file, decoderState: &state, language: SpokenLanguage.chosen).text
    }

    /// The text of 16 kHz mono samples. A recording under one second is padded with silence: the model refuses very short input.
    /// The text, how long the model took to read it, in seconds, and the words with their times.
    func transcribe(_ samples: [Float], quietly: Bool = false) async throws -> (text: String, seconds: Double, words: [Turns.Word]) {
        guard let manager else { throw Failure.notReady }
        var audio = samples
        let shortest = Int(Self.sampleRate)
        if audio.count < shortest { audio += [Float](repeating: 0, count: shortest - audio.count) }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(audio, decoderState: &state, language: SpokenLanguage.chosen)
        if !quietly { log.info("Read \(Double(samples.count) / Self.sampleRate, format: .fixed(precision: 1)) s of speech in \(result.processingTime, format: .fixed(precision: 2)) s") }
        let words = buildWordTimings(from: result.tokenTimings ?? []).map { Turns.Word($0.word, start: $0.startTime, end: $0.endTime) }
        return (result.text, result.processingTime, words)
    }
}
