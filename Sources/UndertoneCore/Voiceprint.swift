import Foundation

/// The drawing of a person's voiceprint: rings one round the other, like a fingerprint's. Every number of the print is one
/// distance between two rings, so the same voice always draws the same figure and two voices never do.
public enum Voiceprint {
    /// The numbers a ring takes: 192 make 12 rings.
    static let points = 16

    /// The rings from the inside out, each as its distances from the centre at even angles; the farthest point is at 1.
    /// Several prints of a person draw their mean. A ring never touches the one inside it.
    public static func rings(of prints: [[Float]]) -> [[Double]] {
        guard let size = prints.first?.count, size >= points else { return [] }
        let same = prints.filter { $0.count == size }
        let mean = (0..<size).map { i in same.reduce(0) { $0 + Double($1[i]) } }
        let length = mean.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard length > 0 else { return [] }
        // A number of a print of length 1 is about 1/√size: brought to about 1, then held within ±1.
        let even = mean.map { tanh($0 / length * Double(size).squareRoot()) }
        var edge = [Double](repeating: 1.6, count: points)
        var rings: [[Double]] = []
        for ring in 0..<(size / points) {
            for point in 0..<points { edge[point] += 1 + 0.62 * even[ring * points + point] }
            rings.append(edge)
        }
        let farthest = edge.max() ?? 1
        return rings.map { $0.map { $0 / farthest } }
    }
}
