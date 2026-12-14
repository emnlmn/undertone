import Foundation

/// The loudness of the microphone, for the meter in the pill and to tell a silent dictation.
public enum Level {
    /// The quietest and loudest level the meter shows, in dBFS.
    public static let floorDB: Float = -55
    public static let ceilingDB: Float = -10

    /// The meter's height for a buffer, 0...1: its RMS in dBFS mapped linearly from `floorDB` to `ceilingDB`.
    public static func meter(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        let rms = (sum / Float(samples.count)).squareRoot()
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        return min(1, max(0, (db - floorDB) / (ceilingDB - floorDB)))
    }

    public static func meter(_ samples: [Float]) -> Float {
        samples.withUnsafeBufferPointer(meter)
    }

    /// Whether a recording holds no speech worth reading: its peak stays under `floor` (about -50 dBFS).
    public static func isSilent(_ samples: [Float], floor: Float = 3e-3) -> Bool {
        !samples.contains { abs($0) >= floor }
    }
}
