import Foundation
import Testing
@testable import UndertoneCore

@Suite struct SVGPathTests {
    typealias P = SVGPath.Point

    func near(_ a: P, _ b: P, _ tolerance: Double = 1e-9) -> Bool {
        abs(a.x - b.x) < tolerance && abs(a.y - b.y) < tolerance
    }

    func end(_ segment: SVGPath.Segment) -> P? {
        switch segment {
        case .move(let p), .line(let p): p
        case .curve(_, _, let p): p
        case .close: nil
        }
    }

    @Test func absoluteAndRelativeLines() {
        #expect(SVGPath.parse("M1 2L3 4h2v-1l1,1z") == [
            .move(P(1, 2)), .line(P(3, 4)), .line(P(5, 4)), .line(P(5, 3)), .line(P(6, 4)), .close,
        ])
    }

    @Test func pairsAfterAMoveAreLines() {
        #expect(SVGPath.parse("m1 1 2 0 0 2") == [.move(P(1, 1)), .line(P(3, 1)), .line(P(3, 3))])
    }

    @Test func numbersWithoutSeparators() {
        // "-1.5.5" is -1.5 then .5; an exponent belongs to its number.
        #expect(SVGPath.parse("M-1.5.5L1e1-2") == [.move(P(-1.5, 0.5)), .line(P(10, -2))])
    }

    @Test func smoothCurvesReflectTheLastControl() {
        let segments = SVGPath.parse("M0 0C0 1 1 2 2 2S4 3 4 4")
        #expect(segments?.last == .curve(P(3, 2), P(4, 3), P(4, 4)))
    }

    @Test func anArcEndsWhereItSaysAndStaysOnItsCircle() {
        // A half circle of radius 5 from (0, 0) to (10, 0), centre (5, 0).
        let segments = SVGPath.arc(from: P(0, 0), to: P(10, 0), rx: 5, ry: 5, rotation: 0, large: false, sweep: true)
        #expect(segments.count == 2)
        #expect(end(segments.last!).map { near($0, P(10, 0)) } == true)
        if case .curve(_, _, let mid) = segments[0] {
            #expect(abs(((mid.x - 5) * (mid.x - 5) + mid.y * mid.y).squareRoot() - 5) < 1e-9)
        }
    }

    @Test func packedArcFlags() {
        // Flags written together, as minifiers do: "a1 1 0 011 1".
        let segments = SVGPath.parse("M0 0a1 1 0 011 1")
        #expect(segments.flatMap { $0.last.flatMap(end) }.map { near($0, P(1, 1)) } == true)
    }

    @Test func everyCallMarkReadsWhole() {
        for name in CallMarks.paths.keys {
            let segments = SVGPath.parse(CallMarks.path(for: name)!)
            #expect(segments != nil, "\(name)")
            #expect((segments?.count ?? 0) > 3, "\(name)")
            // On the 24 × 24 grid, give or take a curve's control point.
            for segment in segments ?? [] {
                if let p = end(segment) { #expect(p.x > -1 && p.x < 25 && p.y > -1 && p.y < 25, "\(name)") }
            }
        }
    }
}
