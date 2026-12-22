import Foundation

/// What a person's voiceprint is sculpted from: its 192 numbers, each pushing out or digging in the surface at one place of its own.
/// The same voice always makes the same body, and two voices never do (Sculpture.swift draws it).
public enum Voiceprint {
    public static let size = 192

    /// The numbers of a voice, each about ±1 whatever the loudness of the print. Several prints of a person give their mean.
    /// Empty when there is nothing to draw.
    public static func numbers(of prints: [[Float]]) -> [Float] {
        let whole = prints.filter { $0.count == size }
        guard !whole.isEmpty else { return [] }
        let sum = (0..<size).map { i in whole.reduce(0) { $0 + $1[i] } }
        let length = sum.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard length > 0, length.isFinite else { return [] }
        return sum.map { $0 / length * Float(size).squareRoot() }
    }

    /// Where each number acts: directions spread evenly over the sphere (a Fibonacci spiral), of length 1.
    public static let places: [SIMD3<Float>] = (0..<size).map { i in
        let y = 1 - 2 * (Double(i) + 0.5) / Double(size)
        let around = (1 - y * y).squareRoot(), angle = Double(i) * .pi * (3 - 5.0.squareRoot())
        return SIMD3(Float(around * cos(angle)), Float(y), Float(around * sin(angle)))
    }
}
