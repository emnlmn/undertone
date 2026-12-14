import AVFoundation

/// Undertone's sounds, drawn here rather than recorded: a felt mallet on a low marimba. A fifth rising (A4, then E5) when it
/// starts listening; on to the octave (E5, then A5, left to ring) when it is done; one low D when a dictation is dropped.
/// Warm, round, quiet.
@MainActor
enum Sounds {
    static var on: Bool {
        get { UserDefaults.standard.object(forKey: "playsSounds") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "playsSounds") }
    }

    /// Short: it plays as the microphone opens, so its tail would be in the dictation.
    private static let start = player([440, 659.25], ring: 0.07)  // A4, then E5
    /// Done: the start's fifth carried on up to the octave, the last note left to ring: the phrase the start opened, closed.
    private static let stop = player([659.25, 880], step: 0.09, ring: 0.24)  // E5, then A5
    private static let cancel = player([293.66], volume: 0.22)  // D4

    static func playStart() { play(start) }
    static func playStop() { play(stop) }
    static func playCancel() { play(cancel) }

    private static func play(_ player: AVAudioPlayer?) {
        guard on, let player else { return }
        player.currentTime = 0
        player.play()
    }

    /// Notes 65 ms apart, each left to ring under the next. A note is its fundamental, slightly detuned against itself for
    /// warmth, with the octave and the marimba's fourth partial (3.9 times) under it: the partials die first, so the strike is
    /// soft and the tail is pure.
    private static func player(
        _ notes: [Double], volume: Float = 0.3, step: Double = 0.065, ring: Double = 0.16
    ) -> AVAudioPlayer? {
        let rate = 44_100.0
        let length = Int(rate * (step * Double(notes.count - 1) + ring * 3))
        var samples = [Double](repeating: 0, count: length)
        for (index, f) in notes.enumerated() {
            let offset = Int(rate * step * Double(index))
            for i in 0..<(length - offset) {
                let t = Double(i) / rate
                let attack = min(1, t / 0.007)
                let body = (sin(2 * .pi * f * t) + sin(2 * .pi * (f + 0.9) * t)) * 0.5 * exp(-t / ring)
                let octave = 0.14 * sin(4 * .pi * f * t) * exp(-t / 0.06)
                let strike = 0.06 * sin(2 * .pi * 3.9 * f * t) * exp(-t / 0.018)
                samples[offset + i] += 0.5 * attack * (body + octave + strike)
            }
        }
        // The last 60 ms fade to nothing, so no note is cut.
        let fade = Int(rate * 0.06)
        for i in 0..<fade { samples[length - fade + i] *= 1 - Double(i) / Double(fade) }
        let player = try? AVAudioPlayer(data: wav(samples, rate: Int(rate)))
        player?.volume = volume
        player?.prepareToPlay()
        return player
    }

    /// 16-bit mono PCM in a WAV container.
    private static func wav(_ samples: [Double], rate: Int) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + bytes))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(rate)); append(UInt32(rate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(bytes))
        for sample in samples { append(Int16(max(-1, min(1, sample)) * Double(Int16.max))) }
        return data
    }
}
