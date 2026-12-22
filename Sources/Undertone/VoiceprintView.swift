import SwiftUI
import UndertoneCore

/// A known person's voice (see Sculpture.swift). It takes its shape once, as it appears; under the pointer it speaks and turns.
/// Still otherwise: nothing runs while nobody looks.
struct VoiceprintView: View {
    let prints: [[Float]]
    @State private var figure: Figure
    @State private var hovering = false
    @State private var moving = true

    init(prints: [[Float]]) {
        self.prints = prints
        let figure = Figure(prints: prints)
        figure.turning = false
        _figure = State(initialValue: figure)
    }

    var body: some View {
        FigureView(figure: figure, paused: !moving)
            .onHover { over in
                hovering = over
                figure.level = over ? 0.8 : 0
                figure.turning = over
                moving = true
            }
            .onChange(of: prints) { _, prints in
                // A sample more, or a name joined to another: the same person, a little different.
                let numbers = Voiceprint.numbers(of: prints)
                if !numbers.isEmpty { figure.aim(at: numbers) }
                moving = true
                Task { await settle() }
            }
            .task(id: hovering) { await settle() }
            .accessibilityHidden(true)
    }

    private func settle() async {
        guard !hovering else { return }
        try? await Task.sleep(for: .seconds(2.4))
        if !Task.isCancelled, !hovering { moving = false }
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
                    context.stroke(Self.closed(points), with: .color(Style.light.opacity(0.24 + 0.76 * lit)), lineWidth: 1.25)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// A smooth closed line through the points (Catmull-Rom, as Bézier curves).
    private static func closed(_ points: [CGPoint]) -> Path {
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
