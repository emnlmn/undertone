import Foundation

/// An SVG path's `d`, read into absolute moves, lines and cubic curves: what a vector mark needs to be drawn at any size. Every
/// command of the spec, relative and absolute; arcs and quadratics become cubics. Pure.
public enum SVGPath {
    public enum Segment: Equatable, Sendable {
        case move(Point)
        case line(Point)
        case curve(Point, Point, Point)  // control 1, control 2, end
        case close
    }

    public struct Point: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public init(_ x: Double, _ y: Double) {
            self.x = x
            self.y = y
        }
    }

    /// The segments of `d`; nil when it is not a path.
    public static func parse(_ d: String) -> [Segment]? {
        var reader = Reader(Array(d.utf8))
        var out: [Segment] = []
        var current = Point(0, 0), start = Point(0, 0)
        // The last control point, for the smooth commands that reflect it.
        var lastCubic: Point?, lastQuad: Point?
        var command: UInt8?

        while true {
            reader.skipSeparators()
            guard !reader.atEnd else { break }
            if let letter = reader.letter() {
                command = letter
            } else if command == nil {
                return nil
            }
            guard let c = command else { return nil }
            let relative = c >= UInt8(ascii: "a")
            let base = relative ? current : Point(0, 0)
            func point() -> Point? {
                guard let x = reader.number(), let y = reader.number() else { return nil }
                return Point(base.x + x, base.y + y)
            }
            var cubicControl: Point?, quadControl: Point?

            switch c | 0x20 {  // lower case
            case UInt8(ascii: "m"):
                guard let p = point() else { return nil }
                out.append(.move(p))
                current = p
                start = p
                // Pairs after a move are lines.
                command = relative ? UInt8(ascii: "l") : UInt8(ascii: "L")
            case UInt8(ascii: "l"):
                guard let p = point() else { return nil }
                out.append(.line(p))
                current = p
            case UInt8(ascii: "h"):
                guard let x = reader.number() else { return nil }
                current = Point(relative ? current.x + x : x, current.y)
                out.append(.line(current))
            case UInt8(ascii: "v"):
                guard let y = reader.number() else { return nil }
                current = Point(current.x, relative ? current.y + y : y)
                out.append(.line(current))
            case UInt8(ascii: "c"):
                guard let c1 = point(), let c2 = point(), let p = point() else { return nil }
                out.append(.curve(c1, c2, p))
                current = p
                cubicControl = c2
            case UInt8(ascii: "s"):
                let c1 = lastCubic.map { Point(2 * current.x - $0.x, 2 * current.y - $0.y) } ?? current
                guard let c2 = point(), let p = point() else { return nil }
                out.append(.curve(c1, c2, p))
                current = p
                cubicControl = c2
            case UInt8(ascii: "q"):
                guard let q = point(), let p = point() else { return nil }
                out.append(quadratic(from: current, q, p))
                current = p
                quadControl = q
            case UInt8(ascii: "t"):
                let q = lastQuad.map { Point(2 * current.x - $0.x, 2 * current.y - $0.y) } ?? current
                guard let p = point() else { return nil }
                out.append(quadratic(from: current, q, p))
                current = p
                quadControl = q
            case UInt8(ascii: "a"):
                guard let rx = reader.number(), let ry = reader.number(), let rotation = reader.number(),
                      let large = reader.flag(), let sweep = reader.flag(), let p = point()
                else { return nil }
                out += arc(from: current, to: p, rx: rx, ry: ry, rotation: rotation, large: large, sweep: sweep)
                current = p
            case UInt8(ascii: "z"):
                out.append(.close)
                current = start
                command = nil  // a command letter must follow
            default:
                return nil
            }
            lastCubic = cubicControl
            lastQuad = quadControl
        }
        return out
    }

    private static func quadratic(from p0: Point, _ q: Point, _ p: Point) -> Segment {
        .curve(
            Point(p0.x + 2 / 3 * (q.x - p0.x), p0.y + 2 / 3 * (q.y - p0.y)),
            Point(p.x + 2 / 3 * (q.x - p.x), p.y + 2 / 3 * (q.y - p.y)),
            p
        )
    }

    /// An elliptical arc as cubics, a quarter turn at most each (SVG 1.1, F.6.5 and F.6.6).
    static func arc(from p0: Point, to p1: Point, rx: Double, ry: Double, rotation: Double, large: Bool, sweep: Bool) -> [Segment] {
        if p0 == p1 { return [] }
        var rx = abs(rx), ry = abs(ry)
        if rx == 0 || ry == 0 { return [.line(p1)] }
        let phi = rotation * .pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy
        let y1 = -sinPhi * dx + cosPhi * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 {
            rx *= lambda.squareRoot()
            ry *= lambda.squareRoot()
        }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var factor = (max(0, num) / den).squareRoot()
        if large == sweep { factor = -factor }
        let cx1 = factor * rx * y1 / ry
        let cy1 = -factor * ry * x1 / rx
        let cx = cosPhi * cx1 - sinPhi * cy1 + (p0.x + p1.x) / 2
        let cy = sinPhi * cx1 + cosPhi * cy1 + (p0.y + p1.y) / 2

        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let theta1 = angle(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var delta = angle((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }

        let pieces = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / Double(pieces)
        let k = 4 / 3 * tan(step / 4)
        func at(_ t: Double) -> (Point, Point) {
            // The point at angle t, and the derivative's direction there.
            let x = rx * cos(t), y = ry * sin(t)
            let tx = -rx * sin(t), ty = ry * cos(t)
            return (
                Point(cx + cosPhi * x - sinPhi * y, cy + sinPhi * x + cosPhi * y),
                Point(cosPhi * tx - sinPhi * ty, sinPhi * tx + cosPhi * ty)
            )
        }
        var segments: [Segment] = []
        var t = theta1
        for i in 0..<pieces {
            let (a, da) = at(t)
            let (b, db) = at(t + step)
            let end = i == pieces - 1 ? p1 : b
            segments.append(.curve(Point(a.x + k * da.x, a.y + k * da.y), Point(b.x - k * db.x, b.y - k * db.y), end))
            t += step
        }
        return segments
    }

    /// Numbers as SVG writes them: "-1.5.5e2" is -1.5 then 0.5e2; separators are optional.
    private struct Reader {
        let bytes: [UInt8]
        var i = 0
        init(_ bytes: [UInt8]) { self.bytes = bytes }

        var atEnd: Bool { i >= bytes.count }

        mutating func skipSeparators() {
            while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D, UInt8(ascii: ",")].contains(bytes[i]) { i += 1 }
        }

        mutating func letter() -> UInt8? {
            guard i < bytes.count else { return nil }
            let b = bytes[i]
            guard (b >= 65 && b <= 90) || (b >= 97 && b <= 122), b != UInt8(ascii: "e"), b != UInt8(ascii: "E") else { return nil }
            i += 1
            return b
        }

        mutating func flag() -> Bool? {
            skipSeparators()
            guard i < bytes.count, bytes[i] == UInt8(ascii: "0") || bytes[i] == UInt8(ascii: "1") else { return nil }
            defer { i += 1 }
            return bytes[i] == UInt8(ascii: "1")
        }

        mutating func number() -> Double? {
            skipSeparators()
            let begin = i
            if i < bytes.count, bytes[i] == UInt8(ascii: "-") || bytes[i] == UInt8(ascii: "+") { i += 1 }
            var digits = false, dot = false
            while i < bytes.count {
                let b = bytes[i]
                if b >= 48 && b <= 57 { digits = true; i += 1 }
                else if b == UInt8(ascii: "."), !dot { dot = true; i += 1 }
                else { break }
            }
            if digits, i < bytes.count, bytes[i] == UInt8(ascii: "e") || bytes[i] == UInt8(ascii: "E") {
                var j = i + 1
                if j < bytes.count, bytes[j] == UInt8(ascii: "-") || bytes[j] == UInt8(ascii: "+") { j += 1 }
                if j < bytes.count, bytes[j] >= 48 && bytes[j] <= 57 {
                    i = j
                    while i < bytes.count, bytes[i] >= 48 && bytes[i] <= 57 { i += 1 }
                }
            }
            guard digits else {
                i = begin
                return nil
            }
            return Double(String(decoding: bytes[begin..<i], as: UTF8.self))
        }
    }
}
