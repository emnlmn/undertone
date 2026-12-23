import SwiftUI
import UndertoneCore

/// The shape of a note: its time from left to right, a bar for how much was said in each moment, whoever said it, a dot where nobody
/// spoke. One row however many the voices are: in a long meeting a bar is a minute, and a minute has several of them. It is drawn from the transcript, so no two notes have the same one: in the list it tells a
/// monologue from a conversation, over the note it is the way through it.
struct Trace: View {
    let slices: [MeetingTranscript.Slice]
    /// The part being read, 0...1: the rest is dimmer. Nil lights it all.
    var lit: ClosedRange<Double>?
    var bar: CGFloat = 2.5
    /// The voice under the pointer, by its place in the transcript's `speakers`: its part of every bar is lit, the rest dim.
    var voice: Int?

    var body: some View {
        Canvas { context, size in
            guard !slices.isEmpty else { return }
            let step = size.width / CGFloat(slices.count), base = size.height - 1
            // One path for each light, not one for each bar: this is drawn again as the page scrolls.
            var bright = Path(), dim = Path(), dots = Path(), dimDots = Path()
            for (index, slice) in slices.enumerated() {
                let x = (CGFloat(index) + 0.5) * step - bar / 2
                let from = Double(index) / Double(slices.count), to = Double(index + 1) / Double(slices.count)
                let on = lit.map { to > $0.lowerBound && from < $0.upperBound } ?? true
                guard slice.speaker != nil else {
                    let dot = CGRect(x: x + bar / 2 - 1, y: base - 1, width: 2, height: 2)
                    if on { dots.addEllipse(in: dot) } else { dimDots.addEllipse(in: dot) }
                    continue
                }
                func add(_ amount: Double, to path: inout Path) {
                    let height = max(bar, base * amount)
                    path.addRoundedRect(in: CGRect(x: x, y: size.height - height, width: bar, height: height), cornerSize: CGSize(width: bar / 2, height: bar / 2))
                }
                if on && voice == nil { add(slice.amount, to: &bright) } else { add(slice.amount, to: &dim) }
                if let voice, let part = slice.parts[voice] { add(part, to: &bright) }
            }
            context.fill(dimDots, with: .color(Style.ink.opacity(0.16)))
            context.fill(dots, with: .color(Style.ink.opacity(0.32)))
            context.fill(dim, with: .color(Style.light.opacity(0.34)))
            context.fill(bright, with: .color(Style.light.opacity(0.95)))
        }
        .accessibilityHidden(true)
    }
}

/// The shape of the open note, over its transcript: under the pointer it says when, who and how much of the note is theirs, and lights
/// all they said; a click or a drag goes there.
struct TraceBar: View {
    let transcript: MeetingTranscript
    let duration: Double
    let height: CGFloat
    /// What is on screen below.
    let reading: Reading
    /// The picture beside the words.
    var shown: String?
    /// The moment under the pointer; nil when it leaves.
    var peek: (Double?) -> Void = { _ in }
    let go: (Double) -> Void
    @State private var width: CGFloat = 0
    @State private var shape = Shape()
    @State private var pointer: CGFloat?
    /// A preview's pointer, 0...1: nobody's real one is moved for a picture.
    private static let pretend = CommandLine.arguments.firstIndex(of: "point").flatMap { CommandLine.arguments.count > $0 + 1 ? Double(CommandLine.arguments[$0 + 1]) : nil }
    /// The turn VoiceOver last went to.
    @State private var stepped: Double?

    /// The bars and the voices as last counted. Every word of the note is counted for them: only when the note or the width is another, not at
    /// every move of the pointer or of the page.
    @MainActor private final class Shape {
        private var transcript: MeetingTranscript?
        private var count = 0, duration = 0.0
        private(set) var slices: [MeetingTranscript.Slice] = []
        private(set) var speakers: [MeetingTranscript.Speaker] = []

        func of(_ new: MeetingTranscript, _ count: Int, _ duration: Double) -> Shape {
            guard transcript != new || self.count != count || self.duration != duration else { return self }
            (transcript, self.count, self.duration) = (new, count, duration)
            slices = new.slices(count, duration: duration)
            speakers = new.speakers
            return self
        }
    }

    var body: some View {
        let shape = shape.of(transcript, max(1, Int(width / 5)), duration)
        let slices = shape.slices, speakers = shape.speakers, reading = reading.span
        VStack(spacing: 5) {
            Trace(slices: slices, lit: reading.map { $0.lowerBound / duration...max($0.lowerBound, $0.upperBound) / duration },
                  voice: speakers.count > 1 ? pointer.flatMap { slice(at: $0, slices)?.speaker } : nil)
                .frame(height: height)
            if !transcript.shots.isEmpty { chapters.frame(height: 3).transition(.opacity) }
        }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { self.width = $0; if let at = Self.pretend { pointer = $0 * at } }
            .overlay(alignment: .topLeading) { if let pointer { mark(at: pointer, slices, speakers) } }
            .contentShape(Rectangle().inset(by: -6))
            .onContinuousHover { phase in
                if case .active(let place) = phase {
                    pointer = min(max(0, place.x), width)
                    if width > 0 { peek(pointer! / width * duration) }
                } else {
                    pointer = nil
                    peek(nil)
                }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                guard width > 0 else { return }
                pointer = min(max(0, drag.location.x), width)
                go(pointer! / width * duration)
            }.onEnded { drag in
                // Let go outside, the pointer is not here any more, and nothing else would say so.
                if !CGRect(x: 0, y: -6, width: width, height: height + 20).contains(drag.location) { pointer = nil; peek(nil) }
            })
            .accessibilityElement()
            .accessibilityLabel(Text("Who spoke, and when"))
            .accessibilityValue(Text(verbatim: speakers.map(\.shown).joined(separator: ", ")))
            // Up and down go from one turn to the next: from the last one gone to while it is on the page, since the last turns never get to its top.
            .accessibilityAdjustableAction { way in
                let starts = transcript.turns.compactMap(\.lines.first?.start)
                let here = stepped.flatMap { reading?.contains($0) ?? true ? $0 : nil }
                let now = here ?? reading?.lowerBound ?? (way == .increment ? -1 : duration)
                if let next = way == .increment ? starts.first(where: { $0 > now + 0.1 }) : starts.last(where: { $0 < now - 0.1 }) {
                    stepped = next
                    go(next)
                }
            }
    }

    private func slice(at x: CGFloat, _ slices: [MeetingTranscript.Slice]) -> MeetingTranscript.Slice? {
        slices.isEmpty ? nil : slices[min(slices.count - 1, Int(x / max(1, width) * CGFloat(slices.count)))]
    }

    /// "Sara · 31%": who, and how much of all that was said is theirs, when they are not alone.
    private func share(of voice: Int, _ slices: [MeetingTranscript.Slice], _ speakers: [MeetingTranscript.Speaker]) -> String? {
        guard speakers.indices.contains(voice) else { return nil }
        let all = slices.reduce(0) { $0 + $1.amount }
        guard speakers.count > 1, all > 0 else { return speakers[voice].shown }
        let theirs = slices.reduce(0) { $0 + ($1.parts[voice] ?? 0) } / all
        return "\(speakers[voice].shown) · \(theirs.formatted(.percent.precision(.fractionLength(0))))"
    }

    /// The shared screens as the chapters of a film: one stretch for each, from when it came up to the next.
    private var chapters: some View {
        Canvas { context, size in
            let shots = transcript.shots
            for (index, shot) in shots.enumerated() {
                let from = min(1, shot.start / duration) * size.width
                let to = index + 1 < shots.count ? min(1, shots[index + 1].start / duration) * size.width - 2 : size.width
                let rect = CGRect(x: from, y: 0, width: max(2, to - from), height: size.height)
                context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(Style.light.opacity(shot.path == shown ? 1 : 0.46)))
            }
        }
    }

    private func mark(at x: CGFloat, _ slices: [MeetingTranscript.Slice], _ speakers: [MeetingTranscript.Speaker]) -> some View {
        let who = slice(at: x, slices)?.speaker.flatMap { share(of: $0, slices, speakers) }
        let time = MeetingTranscript.clock(x / max(1, width) * duration)
        return ZStack(alignment: .topLeading) {
            Capsule().fill(Style.ink).frame(width: 1.5, height: height + (transcript.shots.isEmpty ? 6 : 14)).offset(x: x - 0.75, y: -3)
            Text(verbatim: who.map { "\(time) · \($0)" } ?? time)
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Capsule().fill(Style.raised))
                // On the side with room for it.
                .alignmentGuide(.leading) { [width] in x > width / 2 ? $0.width - x + 6 : -x - 6 }
                .offset(y: -23)
        }
        .allowsHitTesting(false)
    }
}

extension MeetingTranscript.Speaker {
    /// As the interface says it; `label` is as the file has it.
    var shown: String {
        switch self {
        case .me: String(localized: "You")
        case .them: String(localized: "Them")
        case .voice(let number): String(localized: "Voice \(number)")
        case .named(let name): name
        }
    }
}
