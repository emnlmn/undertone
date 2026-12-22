import SwiftUI
import UndertoneCore

/// A person's voiceprint, drawn from its own numbers (see Voiceprint). It draws itself once, from the middle out; under the
/// pointer it speaks: a wave leaves the centre and crosses the rings. With Reduce Motion it is there at once and only brightens.
struct VoiceprintView: View {
    let prints: [[Float]]
    @State private var born = Date()
    @State private var hovering = false
    @State private var since = Date.distantPast
    @State private var moving = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let rings = Voiceprint.rings(of: prints)
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !moving || reduceMotion)) { time in
            Canvas { context, size in
                draw(rings, in: context, size: size, at: time.date)
            }
        }
        .contentShape(Circle())
        .onHover { hovering = $0; since = Date(); moving = true }
        // Still again once it is drawn, or once the last wave has faded: nothing runs while nobody looks.
        .task(id: hovering) {
            guard !hovering else { return }
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { moving = false }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ rings: [[Double]], in context: GraphicsContext, size: CGSize, at now: Date) {
        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
        // Room for the wave, which swells a ring a little.
        let radius = min(size.width, size.height) / 2 * 0.95
        let age = now.timeIntervalSince(born)
        let held = now.timeIntervalSince(since)
        let voice = reduceMotion ? 0 : hovering ? min(1, held / 0.2) : max(0, 1 - held / 0.5)
        for (index, ring) in rings.enumerated() {
            let place = Double(index) / Double(max(1, rings.count - 1))
            // A wave every 1.5 s, from before the centre to past the edge.
            let front = (now.timeIntervalSinceReferenceDate / 1.5).truncatingRemainder(dividingBy: 1) * 1.6 - 0.3
            let wave = voice * exp(-pow((place - front) / 0.13, 2))
            let path = Self.closed(ring.enumerated().map { point, distance in
                let angle = Double(point) / Double(ring.count) * 2 * .pi - .pi / 2
                let reach = distance * radius * (1 + 0.05 * wave)
                return CGPoint(x: centre.x + cos(angle) * reach, y: centre.y + sin(angle) * reach)
            })
            let drawn = reduceMotion || !moving ? 1 : min(1, max(0, (age - Double(index) * 0.05) / 0.7))
            let shown = 1 - pow(1 - drawn, 4)
            let rest = reduceMotion && hovering ? 1 : 0.82 - 0.42 * place
            context.stroke(
                shown < 1 ? path.trimmedPath(from: 0, to: shown) : path,
                with: .color(Style.light.opacity(min(1, rest + 0.6 * wave))),
                style: StrokeStyle(lineWidth: max(1, size.width / 130) * (1 + 0.5 * wave), lineCap: .round, lineJoin: .round)
            )
        }
    }

    /// A smooth closed line through the points (Catmull-Rom, as Bézier curves).
    fileprivate static func closed(_ points: [CGPoint]) -> Path {
        let n = points.count
        return Path { path in
            guard n > 2 else { return }
            path.move(to: points[0])
            for i in 0..<n {
                let (a, b, c, d) = (points[(i + n - 1) % n], points[i], points[(i + 1) % n], points[(i + 2) % n])
                path.addCurve(
                    to: c,
                    control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6),
                    control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6)
                )
            }
            path.closeSubpath()
        }
    }
}

/// A voiceprint still to come: four rings that never settle, for the voices model on its way. With `part`, they light from the
/// middle out as it downloads; without, a wave crosses them. Done, they are all lit and still.
struct VoiceprintLoader: View {
    var part: Double?
    var done = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: done || reduceMotion)) { time in
            Canvas { context, size in
                let now = reduceMotion ? 0 : time.date.timeIntervalSinceReferenceDate
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                for ring in 0..<4 {
                    let place = Double(ring + 1) / 4
                    let radius = size.width / 2 * 0.86 * place
                    let points = (0..<16).map { point in
                        let angle = Double(point) / 16 * 2 * .pi
                        // Two slow swells against each other: the outline drifts and never repeats the same way.
                        let swell = 0.09 * sin(3 * angle + now * 1.7 + place) + 0.06 * sin(2 * angle - now * 1.1)
                        return CGPoint(x: centre.x + cos(angle) * radius * (1 + swell), y: centre.y + sin(angle) * radius * (1 + swell))
                    }
                    let front = (now / 1.4).truncatingRemainder(dividingBy: 1) * 1.6 - 0.1
                    let wave = reduceMotion ? 0.5 : exp(-pow((place - front) / 0.24, 2))
                    let lit = done ? 1 : part.map { min(1, max(0, $0 * 4 - Double(ring))) } ?? wave
                    context.stroke(VoiceprintView.closed(points), with: .color(Style.light.opacity(0.24 + 0.76 * lit)), lineWidth: 1.25)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
