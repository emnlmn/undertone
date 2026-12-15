import Foundation

/// Whether a sentence the microphone heard is only the others' voices coming back from the speakers, as Otai judges it
/// (`hear/src/echo.rs`, ADR 0113 there): without headphones the microphone hears the call too, and the note would say every line
/// twice. No echo cancellation: Apple's voice processing ducks all other audio, and the others ate the owner's words in Otai.
///
/// The loudness of the two, every 20 ms in dB, follows the same shape when it is an echo: the microphone's sentence is an echo when
/// it correlates with the Mac's sound at r ≥ 0.85, at a delay of 0 to 400 ms, and the Mac was playing in at least 30% of it.
public enum Echo {
    public static let frame = 320  // 20 ms at 16 kHz
    public static let correlation: Float = 0.85
    public static let maxLag = 20  // 400 ms in frames
    public static let activeDB: Float = -55
    public static let activeShare: Float = 0.3

    /// `mine` and `theirs` cover the same span of time; `theirs` may run up to 400 ms longer at its start, for the delay.
    public static func isEcho(mine: [Float], theirs: [Float]) -> Bool {
        let me = envelope(mine)
        let them = envelope(theirs)
        guard me.count >= 10, them.count >= me.count else { return false }
        let active = them.filter { $0 > activeDB }.count
        guard Float(active) >= activeShare * Float(them.count) else { return false }
        let lags = min(maxLag, them.count - me.count)
        for lag in 0...lags {
            // The microphone hears the speakers late: my frame i against their frame i + (lags - lag), so lag 0 is no delay.
            let offset = them.count - me.count - lag
            let slice = Array(them[offset..<(offset + me.count)])
            if pearson(me, slice) >= correlation { return true }
        }
        return false
    }

    /// Loudness in dBFS, every 20 ms.
    public static func envelope(_ samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count - frame + 1, by: frame).map { start in
            var power: Float = 0
            for i in start..<(start + frame) { power += samples[i] * samples[i] }
            return 10 * log10(max(power / Float(frame), 1e-10))
        }
    }

    static func pearson(_ a: [Float], _ b: [Float]) -> Float {
        let n = Float(a.count)
        let ma = a.reduce(0, +) / n
        let mb = b.reduce(0, +) / n
        var num: Float = 0, da: Float = 0, db: Float = 0
        for i in a.indices {
            let x = a[i] - ma, y = b[i] - mb
            num += x * y
            da += x * x
            db += y * y
        }
        guard da > 0, db > 0 else { return 0 }
        return num / (da.squareRoot() * db.squareRoot())
    }

    /// The second net, on the words (Otai's daemon, `src/hear.rs`): a line of mine of three words or more whose words are at least
    /// 80% in what the others said within four seconds of it.
    public static func repeats(_ mine: String, theirs: [String]) -> Bool {
        let words = Self.words(mine)
        guard words.count >= 3 else { return false }
        let pool = Set(theirs.flatMap(Self.words))
        let found = words.filter(pool.contains).count
        return Float(found) >= 0.8 * Float(words.count)
    }

    /// A line of mine is not kept, nor shown while it is read, when it is the others coming back: its words are in what they said
    /// (three words or more, as `repeats`), or it is a scrap of one or two words heard while the Mac was playing their voices
    /// for most of it ("Estuvimos el": the model reading a sliver of echo in another language).
    public static func isEchoLine(_ mine: String, theirs: [String], macShare: Float) -> Bool {
        if repeats(mine, theirs: theirs) { return true }
        let words = Self.words(mine)
        guard !words.isEmpty, words.count <= 2 else { return false }
        let pool = Set(theirs.flatMap(Self.words))
        return words.allSatisfy(pool.contains) || macShare >= 0.5
    }

    /// The share of 20 ms frames in which the Mac was playing sound, 0...1.
    public static func activeShare(_ samples: [Float]) -> Float {
        let frames = envelope(samples)
        guard !frames.isEmpty else { return 0 }
        return Float(frames.filter { $0 > activeDB }.count) / Float(frames.count)
    }

    static func words(_ text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }
}
