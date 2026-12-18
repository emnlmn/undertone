import FluidAudio
import Foundation
import UndertoneCore

/// The words of an open dictation while they are spoken, for the line at the caret. Only shown, never typed: the text that is typed
/// is still read once, whole, when the dictation ends (Controller.write).
///
/// Read as a note is (Notetaker.listen): Ear cuts the voice into sentences, the open sentence is read again as it grows (one reading at
/// a time, a busy reader skips), and a closed sentence is read once more and kept. So a long hands-free dictation is never read whole
/// over and over.
@MainActor
final class LiveText {
    /// The sentences already closed, and the one still being spoken. Called on the main thread at every reading.
    var onText: (_ settled: String, _ open: String) -> Void = { _, _ in }

    private let engine: Engine
    private var feed: AsyncStream<[Float]>.Continuation?
    private var worker: Task<Void, Never>?
    /// Each dictation's reading has its own number, so a late answer of the last one is not shown in this one.
    private var round = 0
    private var finals: [Int: String] = [:]
    private var partial: (segment: Int, text: String)?
    private var busy = false

    init(engine: Engine) {
        self.engine = engine
    }

    /// Where the recorder's audio thread hands each buffer; nil while no dictation is open. AsyncStream's continuation is
    /// thread-safe, the lock only guards swapping it.
    private nonisolated let gate = Gate()

    /// The audio of each buffer, from the audio thread.
    nonisolated func push(_ chunk: [Float]) {
        gate.feed?.yield(chunk)
    }

    func start() {
        stop()
        round += 1
        finals = [:]
        partial = nil
        busy = false
        let (stream, feed) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .unbounded)
        self.feed = feed
        gate.feed = feed
        let round = self.round
        worker = Task { [weak self] in await self?.listen(stream, round: round) }
    }

    func stop() {
        gate.feed = nil
        feed?.finish()
        feed = nil
        worker?.cancel()
        worker = nil
        round += 1
    }

    private func listen(_ stream: AsyncStream<[Float]>, round: Int) async {
        var settings = Ear.Settings()
        settings.threshold = 0.85
        settings.release = 0.7
        settings.partialEvery = 0.6  // a little quicker than a note's: the owner is looking at it
        var ear = Ear(settings: settings)
        var pending: [Float] = []
        var state = VadStreamState.initial()
        for await chunk in stream {
            guard !Task.isCancelled else { return }
            pending += chunk
            while pending.count >= VadManager.chunkSize {
                let window = Array(pending.prefix(VadManager.chunkSize))
                pending.removeFirst(VadManager.chunkSize)
                var probability: Float = 0
                if let speech = await engine.speech(window, state: state) {
                    state = speech.state
                    probability = speech.probability
                }
                for output in ear.push(window, probability: probability) { await read(output, round: round) }
            }
        }
    }

    private func read(_ output: Ear.Output, round: Int) async {
        switch output {
        case .partial(let segment, _, let audio):
            guard finals[segment] == nil, !busy else { return }
            busy = true
            Task {
                defer { if round == self.round { busy = false } }
                let text = (try? await engine.transcribe(audio, quietly: true).text).map(Cleanup.clean)
                guard round == self.round, let text, finals[segment] == nil else { return }
                partial = (segment, text)
                publish()
            }
        case .final(let segment, _, let audio):
            finals[segment] = ""
            let text = Cleanup.clean((try? await engine.transcribe(audio, quietly: true).text) ?? "")
            guard round == self.round else { return }
            finals[segment] = text
            if partial?.segment == segment { partial = nil }
            publish()
        }
    }

    private func publish() {
        let settled = finals.keys.sorted().compactMap { finals[$0] }.filter { !$0.isEmpty }.joined(separator: " ")
        onText(settled, partial?.text ?? "")
    }
}

private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var _feed: AsyncStream<[Float]>.Continuation?
    var feed: AsyncStream<[Float]>.Continuation? {
        get { lock.withLock { _feed } }
        set { lock.withLock { _feed = newValue } }
    }
}
