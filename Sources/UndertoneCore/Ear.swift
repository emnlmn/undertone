import Foundation

/// Cuts one channel's speech into sentences from the VAD's verdict on each window, as Otai's `hear` does (`hear/src/ear.rs`).
/// Pure: the audio and the probability come in, the pieces to read go out.
///
/// - A sentence opens on the first window the VAD calls speech, with `preRoll` of the audio before it, so the first syllable
///   is kept.
/// - While it is open it is read again as a whole, the partial: every window for the first second, then every `partialEvery`.
///   A sliding window was measured worse in Otai (ADR 0089 there): the whole sentence is read each time.
/// - It closes after `silence` without speech, keeping `tail` of that silence, and is read one last time: the final.
/// - At `longest` it is cut where it is quietest in its last five seconds; the rest goes on as the next sentence.
/// - Exact digital silence (a tap that stopped, a muted source) never opens a sentence: the VAD misfires on it.
public struct Ear: Sendable {
    public struct Settings: Sendable {
        public var sampleRate: Int = 16_000
        public var threshold: Float = 0.5
        /// Below this a window counts as silence; between the two it neither opens nor closes.
        public var release: Float = 0.35
        public var preRoll: Double = 0.45
        public var silence: Double = 0.6
        public var tail: Double = 0.3
        public var longest: Double = 15
        public var partialEvery: Double = 1
        public init() {}
    }

    public enum Output: Sendable, Equatable {
        /// The open sentence so far. `start` is its first sample, counted from the channel's first sample.
        case partial(segment: Int, start: Int, audio: [Float])
        case final(segment: Int, start: Int, audio: [Float])
    }

    public let settings: Settings
    /// Samples received so far.
    public private(set) var position = 0
    private var recent: [Float] = []
    private var open: [Float]?
    private var openStart = 0
    private var silent = 0
    private var sinceRead = 0
    private var segment = 0

    public init(settings: Settings = Settings()) {
        self.settings = settings
    }

    public var isOpen: Bool { open != nil }

    private func samples(_ seconds: Double) -> Int { Int(seconds * Double(settings.sampleRate)) }

    /// One window of audio and the VAD's probability that it is speech.
    public mutating func push(_ window: [Float], probability: Float) -> [Output] {
        defer { position += window.count }
        let digitalSilence = !window.contains { $0 != 0 }
        let speech = !digitalSilence && probability >= settings.threshold
        let quiet = digitalSilence || probability < settings.release

        guard var current = open else {
            recent.append(contentsOf: window)
            if recent.count > samples(settings.preRoll) + window.count {
                recent.removeFirst(recent.count - samples(settings.preRoll) - window.count)
            }
            guard speech else { return [] }
            // Opens with the pre-roll before this window.
            let keep = min(recent.count, samples(settings.preRoll) + window.count)
            open = Array(recent.suffix(keep))
            openStart = position + window.count - keep
            recent = []
            silent = 0
            sinceRead = 0
            return [.partial(segment: segment, start: openStart, audio: open!)]
        }

        current.append(contentsOf: window)
        silent = quiet ? silent + window.count : (speech ? 0 : silent)
        sinceRead += window.count
        open = current

        if silent >= samples(settings.silence) {
            let drop = max(0, silent - samples(settings.tail))
            let audio = Array(current.dropLast(drop))
            let out = Output.final(segment: segment, start: openStart, audio: audio)
            recent = Array(current.suffix(samples(settings.preRoll)))
            close()
            return [out]
        }

        if current.count >= samples(settings.longest) {
            let cut = Self.quietest(in: current, last: samples(5), frame: samples(0.1))
            let out = Output.final(segment: segment, start: openStart, audio: Array(current[..<cut]))
            let rest = Array(current[cut...])
            let restStart = openStart + cut
            close()
            open = rest
            openStart = restStart
            return [out, .partial(segment: segment, start: openStart, audio: rest)]
        }

        let elapsed = current.count
        let every = elapsed < samples(1) ? 0 : samples(settings.partialEvery)
        if sinceRead >= every {
            sinceRead = 0
            return [.partial(segment: segment, start: openStart, audio: current)]
        }
        return []
    }

    /// The end of the recording: the open sentence, if any, becomes final.
    public mutating func flush() -> [Output] {
        guard let current = open else { return [] }
        let drop = max(0, silent - samples(settings.tail))
        let out = Output.final(segment: segment, start: openStart, audio: Array(current.dropLast(drop)))
        close()
        return current.count - drop > 0 ? [out] : []
    }

    private mutating func close() {
        open = nil
        silent = 0
        sinceRead = 0
        segment += 1
    }

    /// Where to cut `audio`: the middle of its quietest `frame` within its `last` samples.
    static func quietest(in audio: [Float], last: Int, frame: Int) -> Int {
        let from = max(0, audio.count - last)
        var best = audio.count
        var bestPower = Float.infinity
        var index = from
        while index + frame <= audio.count {
            var power: Float = 0
            for i in index..<(index + frame) { power += audio[i] * audio[i] }
            if power < bestPower {
                bestPower = power
                best = index + frame / 2
            }
            index += frame
        }
        return max(1, best)
    }
}
