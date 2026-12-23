import SwiftUI
import UndertoneCore

/// The shape of a note: its time from left to right, a bar for what was said in each moment, the owner above the line and the
/// others below, a dot where nobody spoke. It is drawn from the transcript, so no two notes have the same one: in the list it tells a
/// monologue from a conversation, over the note it is the way through it.
struct Trace: View {
    let slices: [MeetingTranscript.Slice]
    /// The speaker drawn above the line, by their place in the transcript's `speakers`.
    let above: Int
    /// The part being read, 0...1: the rest is dimmer. Nil lights it all.
    var lit: ClosedRange<Double>?
    var bar: CGFloat = 2.5
    /// One voice only: nothing is ever under the line, so it stands at the bottom.
    var alone = false

    var body: some View {
        Canvas { context, size in
            guard !slices.isEmpty else { return }
            let step = size.width / CGFloat(slices.count), middle = alone ? size.height - 1.5 : size.height / 2
            for (index, slice) in slices.enumerated() {
                let x = (CGFloat(index) + 0.5) * step - bar / 2
                let from = Double(index) / Double(slices.count), to = Double(index + 1) / Double(slices.count)
                let bright = lit.map { to > $0.lowerBound && from < $0.upperBound } ?? true
                guard let speaker = slice.speaker else {
                    let dot = CGRect(x: x + bar / 2 - 1, y: middle - 1, width: 2, height: 2)
                    context.fill(Path(ellipseIn: dot), with: .color(Style.ink.opacity(bright ? 0.32 : 0.16)))
                    continue
                }
                let height = max(bar, (middle - 1) * slice.amount.squareRoot())
                let rect = CGRect(x: x, y: speaker == above ? middle - 0.5 - height : middle + 0.5, width: bar, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: bar / 2), with: .color(Style.light.opacity(bright ? 0.95 : 0.34)))
            }
        }
        .accessibilityHidden(true)
    }

    /// The owner, when they are told apart; else who spoke first.
    static func above(_ speakers: [MeetingTranscript.Speaker]) -> Int { speakers.firstIndex(of: .me) ?? 0 }
}

/// The shape of the open note, over its transcript: under the pointer it says when and who, a click or a drag goes there.
struct TraceBar: View {
    let transcript: MeetingTranscript
    let duration: Double
    let height: CGFloat
    /// The seconds on screen below.
    let reading: ClosedRange<Double>?
    /// The picture beside the words.
    var shown: String?
    /// The moment under the pointer; nil when it leaves.
    var peek: (Double?) -> Void = { _ in }
    let go: (Double) -> Void
    @State private var width: CGFloat = 0
    @State private var pointer: CGFloat?
    /// The turn VoiceOver last went to.
    @State private var stepped: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let speakers = transcript.speakers
        let wide = width
        let slices = transcript.slices(max(1, Int(wide / 5)), duration: duration)
        VStack(spacing: 5) {
            Trace(slices: slices, above: Trace.above(speakers), lit: reading.map { $0.lowerBound / duration...max($0.lowerBound, $0.upperBound) / duration }, alone: speakers.count < 2)
                .frame(height: tall)
            if !transcript.shots.isEmpty { chapters.frame(height: 3).transition(.opacity) }
        }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { self.width = $0 }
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
                if !CGRect(x: 0, y: -6, width: width, height: tall + 20).contains(drag.location) { pointer = nil; peek(nil) }
            })
            .animation(reduceMotion ? nil : Style.fade, value: reading)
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

    private var tall: CGFloat { transcript.speakers.count < 2 ? height / 2 + 2 : height }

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
        let slice = slices.isEmpty ? nil : slices[min(slices.count - 1, Int(x / max(1, width) * CGFloat(slices.count)))]
        let who = slice?.speaker.flatMap { $0 < speakers.count ? speakers[$0].shown : nil }
        let time = MeetingTranscript.clock(x / max(1, width) * duration)
        return ZStack(alignment: .topLeading) {
            Capsule().fill(Style.ink).frame(width: 1.5, height: tall + (transcript.shots.isEmpty ? 6 : 14)).offset(x: x - 0.75, y: -3)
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
