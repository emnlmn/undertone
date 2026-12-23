import AppKit
import Observation
import SwiftUI

/// The words of an open dictation, on a small line of paper just above the caret of the field they will be typed into: the owner
/// sees they are understood where they are looking, not only that the island listens.
///
/// - It shows once there are words, and once the field has held still for a moment (`settle`), so switching windows does not make it
///   flash. A new field hides it until that one has held still too.
/// - What is already a closed sentence is white; the sentence still being spoken is dim, since its reading can still change.
/// - When the text is typed, the line drops into the field: it takes the final words, then falls into the caret as they appear
///   there. Cancelled or failed, it only fades.
/// - Where the app does not say where its caret is, it does not show (see Caret).
///
/// It never takes a click or the focus, and it is left out of screen sharing: a draft is not for the people watching.
@MainActor
final class CaretLine {
    @Observable @MainActor
    final class Model {
        var settled = ""
        var open = ""
        var visible = false
        /// Falling into the caret: the text has been typed.
        var dropping = false
        /// No room above the caret (a field at the top of the screen): the line hangs under it instead.
        var below = false
    }

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "showsLiveText") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "showsLiveText") }
    }

    /// How long the field must hold still before the line shows.
    static let settle: TimeInterval = 0.45
    /// How often the caret is asked for while the dictation is open.
    private static let every: TimeInterval = 0.12

    let model = Model()
    private let panel = CaretPanel()
    private let queue = DispatchQueue(label: "Undertone.caret", qos: .userInitiated)
    private var timer: Timer?
    private var asking = false
    private var spot: Caret.Spot?
    private var fieldSince = Date.distantFuture
    private var active = false
    private var hideWork: DispatchWorkItem?

    init() {
        let host = NSHostingView(rootView: CaretLineView(model: model))
        host.sizingOptions = []
        panel.contentView = host
        panel.setContentSize(CaretLineView.canvas)
    }

    /// A dictation opened: follow the caret until it ends.
    func begin() {
        guard Self.enabled else { return }
        hideWork?.cancel()
        model.settled = ""
        model.open = ""
        model.dropping = false
        model.visible = false
        spot = nil
        fieldSince = .distantFuture
        active = true
        timer?.invalidate()
        let timer = Timer(timeInterval: Self.every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.ask() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        ask()
    }

    func setText(settled: String, open: String) {
        guard active, !model.dropping else { return }
        let (settled, open) = Self.tail(settled: settled, open: open)
        model.settled = settled
        model.open = open
        update()
    }

    /// The text was typed: the line takes it and falls into the field with it.
    func land(_ text: String) {
        guard active else { return }
        stopAsking()
        guard model.visible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            dismiss()
            return
        }
        let (settled, _) = Self.tail(settled: text, open: "")
        model.settled = settled
        model.open = ""
        // A beat for the final words to be read on the line, about the time the app takes to show the paste.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { [weak self] in
            guard let self, !self.active else { return }
            // The removal takes the transition of the last frame drawn: the drop is set first, the leaving on the next turn.
            self.model.dropping = true
            DispatchQueue.main.async {
                self.model.visible = false
                self.orderOutLater()
            }
        }
    }

    /// Cancelled, failed, nothing heard: the line fades where it is.
    func dismiss() {
        stopAsking()
        model.visible = false
        orderOutLater()
    }

    private func stopAsking() {
        active = false
        timer?.invalidate()
        timer = nil
    }

    private func orderOutLater() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func ask() {
        guard active, !asking else { return }
        asking = true
        queue.async { [weak self] in
            let found = Caret.locate()
            DispatchQueue.main.async {
                guard let self else { return }
                self.asking = false
                guard self.active else { return }
                if found?.field != self.spot?.field { self.fieldSince = found == nil ? .distantFuture : Date() }
                self.spot = found
                self.update()
            }
        }
    }

    private func update() {
        guard active else { return }
        let words = !(model.settled.isEmpty && model.open.isEmpty)
        guard let spot, words, Date().timeIntervalSince(fieldSince) >= Self.settle else {
            if model.visible { model.visible = false }
            return
        }
        place(at: spot.rect)
        hideWork?.cancel()
        if !panel.isVisible { panel.orderFrontRegardless() }
        if !model.visible { model.visible = true }
    }

    /// The panel's place: the line's first letter over the caret, a few points above its line; under it when there is no room above.
    private func place(at caret: CGRect) {
        let canvas = CaretLineView.canvas
        let room = CaretLineView.room
        let screen = NSScreen.screens.first { $0.frame.intersects(caret.insetBy(dx: -1, dy: -1)) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let below = caret.maxY + CaretLineView.lift + CaretLineView.tallest > area.maxY
        if model.below != below { model.below = below }
        var x = caret.minX - room - CaretLineView.padding.width
        x = min(max(x, area.minX + 4 - room), area.maxX - 4 - room - CaretLineView.widest)
        let y = below
            ? caret.minY - CaretLineView.lift + room - canvas.height
            : caret.maxY + CaretLineView.lift - room
        let frame = NSRect(x: x.rounded(), y: y.rounded(), width: canvas.width, height: canvas.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    /// The end of what was said, as much as fits in two lines, cut at a word: older words have already been seen, and "…" says
    /// some were. The end is never cut. The cut is taken from the closed sentences first, so the dim part stays whole while it can.
    static func tail(settled: String, open: String) -> (String, String) {
        let joiner = settled.isEmpty || open.isEmpty ? "" : " "
        let settled = settled + joiner
        guard !fits(settled + open) else { return (settled, open) }
        // Words, each with the part it belongs to; each with the space before it.
        var words: [(text: String, open: Bool)] = []
        for (part, isOpen) in [(settled, false), (open, true)] {
            var word = ""
            for character in part {
                if character.isWhitespace, !word.isEmpty, !word.last!.isWhitespace { words.append((word, isOpen)); word = "" }
                word.append(character)
            }
            if !word.isEmpty { words.append((word, isOpen)) }
        }
        var first = 1
        while first < words.count {
            let kept = words[first...]
            let settledPart = kept.filter { !$0.open }.map(\.text).joined()
            let openPart = kept.filter(\.open).map(\.text).joined()
            let candidate = settledPart.isEmpty ? ("", "…" + openPart.trimmingLeadingSpace) : ("…" + settledPart.trimmingLeadingSpace, openPart)
            if fits(candidate.0 + candidate.1) { return candidate }
            first += 1
        }
        let last = words.last ?? ("", true)
        return last.open ? ("", "…" + last.text.trimmingLeadingSpace) : ("…" + last.text.trimmingLeadingSpace, "")
    }

    /// Whether the text takes at most two lines on the paper, measured in the line's own font. A few points narrower than the line,
    /// so SwiftUI, which wraps by its own rules, never needs a third and cuts the end.
    private static func fits(_ text: String) -> Bool {
        measure(text) <= twoLines
    }

    private static let font = NSFont.systemFont(ofSize: CaretLineView.fontSize)
    private static let twoLines = measure("A\nA") + 1

    private static func measure(_ text: String) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = CaretLineView.lineSpacing
        style.lineBreakMode = .byWordWrapping
        let string = NSAttributedString(string: text, attributes: [.font: font, .paragraphStyle: style])
        return string.boundingRect(
            with: NSSize(width: CaretLineView.textWidth - 8, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height.rounded(.up)
    }
}

private extension String {
    var trimmingLeadingSpace: String { String(drop { $0.isWhitespace }) }
}

// MARK: The panel

/// Floats over the app being typed into, on every Space, and is never clicked, never key, never shared.
private final class CaretPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: CaretLineView.canvas),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        appearance = NSAppearance(named: .darkAqua)
        isMovable = false
        animationBehavior = .none
        sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

// MARK: The view

struct CaretLineView: View {
    /// The longest line: about 50 characters at 13 pt.
    static let widest: CGFloat = 360
    /// Three lines and their padding: two are measured to fit, the third is room for SwiftUI wrapping otherwise.
    static let tallest: CGFloat = 70
    /// From the caret's line to the paper.
    static let lift: CGFloat = 6
    static let padding = CGSize(width: 11, height: 7)
    static let fontSize: CGFloat = 13
    static let lineSpacing: CGFloat = 1
    /// The room for the words inside the paper.
    static let textWidth = widest - 2 * padding.width
    /// Room around the paper for its shadow.
    static let room: CGFloat = 24
    static let canvas = CGSize(width: widest + 2 * room, height: tallest + 2 * room)

    let model: CaretLine.Model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let anchor: Alignment = model.below ? .topLeading : .bottomLeading
        ZStack(alignment: anchor) {
            Color.clear
            if model.visible {
                paper
                    .transition(model.dropping ? drop : .focus(reduceMotion))
            }
        }
        .frame(width: Self.widest, height: Self.tallest, alignment: anchor)
        .padding(Self.room)
        .frame(width: Self.canvas.width, height: Self.canvas.height)
        .animation(reduceMotion ? Style.fade : model.dropping ? Self.fall : Style.shape, value: model.visible)
    }

    /// The drop: quick, gathering speed into the field.
    private static let fall = Animation.easeIn(duration: 0.2)

    private var paper: some View {
        (Text(model.settled).foregroundStyle(.white) + Text(model.open).foregroundStyle(Style.dim))
            .font(.system(size: Self.fontSize))
            .lineSpacing(Self.lineSpacing)
            // Two lines are measured to fit (CaretLine.tail); a third, if SwiftUI wraps otherwise, shows instead of cutting the end.
            .lineLimit(3)
            .truncationMode(.head)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.opacity)
            .padding(.horizontal, Self.padding.width)
            .padding(.vertical, Self.padding.height)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Style.paper))
            .shadow(color: .black.opacity(0.4), radius: 12, y: 5)
            .animation(reduceMotion ? Style.fade : Style.shape, value: model.settled + model.open)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.settled + model.open)
    }

    /// Into the caret: smaller, toward the corner over it, out of focus.
    private var drop: AnyTransition {
        .asymmetric(
            insertion: .focus(reduceMotion),
            removal: .modifier(
                active: Drop(on: true, below: model.below), identity: Drop(on: false, below: model.below)
            )
        )
    }
}

private struct Drop: ViewModifier {
    let on: Bool
    let below: Bool
    func body(content: Content) -> some View {
        content
            .scaleEffect(on ? 0.35 : 1, anchor: below ? .topLeading : .bottomLeading)
            .offset(y: on ? (below ? -8 : 8) : 0)
            .blur(radius: on ? 3 : 0)
            .opacity(on ? 0 : 1)
    }
}
