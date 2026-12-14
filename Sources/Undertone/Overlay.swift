import AppKit
import Observation
import SwiftUI

/// The pill at the bottom centre of the screen, and the line above it: a dark capsule, small at rest.
///
/// One capsule that changes shape, never a swap of views: the idle bar opens into the voice, the voice is read where it was drawn,
/// and the pill closes back into the bar. What it says is true: the words written, the seconds the model took, how long Undo lasts.
///
/// - Idle: a small dark bar; while the model downloads it is the download's progress. Under the pointer it opens into the microphone and
///   the Notetaker, with the hint of the one under the pointer above ("Dictate fn", "Start Notetaker ⌥M").
/// - Listening: the voice as white bars that scroll to the left, the oldest fainter. Held with fn it is only the trace; hands-free, ✕ and ✓
///   come in from the sides; a note adds a breathing red dot and its time.
/// - Writing: the bars stop and a light runs over them while the model reads it.
/// - Done: "✓ 23 words · 0.2 s" for a moment, then the bar again.
/// - The line above: a sentence for a few seconds, with an action (Undo, Copy) whose time runs out under it, and a close button.
///
/// It lives in a panel that never becomes key and never activates Undertone, so a click on it leaves the focus in the field being
/// dictated into. The panel is only a little bigger than what it shows, so it does not take clicks meant for the apps below.
@MainActor
final class Overlay {
    enum Mode: Equatable {
        case idle
        case listening(handsFree: Bool, note: Bool, since: Date)
        case writing
        case done(words: Int, seconds: Double)
    }

    struct Banner: Equatable {
        let id = UUID()
        var text: String
        var key: String?
        var action: String?
        var closable = false
        /// When the action stops working, and how long it lasted: drawn as a line running out under the action.
        var deadline: Date?
        var duration: TimeInterval = 0
    }

    @Observable @MainActor
    final class Model {
        static let bars = 19
        var mode: Mode = .idle
        var hovering = false
        /// Under the pointer, on the open idle pill: the Notetaker's half rather than the microphone's.
        var overNote = false
        /// What the microphone's hint says: "Dictate", or why it cannot yet.
        var hint = "Loading…"
        var hintKey: String?
        var banner: Banner?
        /// The model's download and preparation, 0...1, while it lasts.
        var progress: Double?
        var levels = [Float](repeating: 0, count: bars)
        /// Whether the microphone has sent its first sound since the dictation opened. Until then the bars breathe as dots.
        var live = false

        var onMicrophone: () -> Void = {}
        var onNote: () -> Void = {}
        var onFinish: () -> Void = {}
        var onCancel: () -> Void = {}
        var onBannerAction: () -> Void = {}
        var onBannerClose: () -> Void = {}
    }

    /// The SwiftUI view's fixed size: room for the widest line and the open pill with the line above it.
    static let canvas = CGSize(width: 600, height: 160)

    /// The capsule's size in each state. The panel follows it.
    static func pillSize(_ mode: Mode, hovering: Bool) -> CGSize {
        switch mode {
        case .idle: hovering ? CGSize(width: 92, height: 32) : CGSize(width: 40, height: 8)
        case .listening(let handsFree, let note, _):
            CGSize(width: Metrics.voiceWidth(handsFree: handsFree, note: note), height: Metrics.height)
        case .writing: CGSize(width: Metrics.voiceWidth(handsFree: false, note: false), height: Metrics.height)
        case .done(let words, let seconds): CGSize(width: Done.width(words: words, seconds: seconds), height: Metrics.height)
        }
    }

    let model = Model()
    private let panel = PillPanel()
    private var bannerWork: DispatchWorkItem?
    private var bannerAction: (() -> Void)?
    private var doneWork: DispatchWorkItem?
    private var shrinkWork: DispatchWorkItem?
    private var screen: NSScreen?
    private var pendingLevel: Float = 0
    private var lastLevelAt: TimeInterval = 0

    /// Whether the idle pill shows; when not, the pill appears only while a dictation is open or a line is up.
    var showsWhenIdle: Bool {
        get { UserDefaults.standard.object(forKey: "showIdlePill") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "showIdlePill")
            refresh()
        }
    }

    init() {
        let hover = HoverView()
        let host = FirstMouseHostingView(rootView: PillView(model: model))
        // The panel's size is set by refresh(), never by SwiftUI: without this the hosting view sets the window's min and max size
        // from its content, and fights setFrame while the pill opens.
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        hover.addSubview(host)
        NSLayoutConstraint.activate([
            // The view keeps one size, pinned to the panel's bottom centre; the panel only shows more or less of it. If it followed
            // the panel, every resize would lay the pill out again from the top, and the pill would fall into place instead of
            // growing out of the bar.
            host.centerXAnchor.constraint(equalTo: hover.centerXAnchor),
            host.bottomAnchor.constraint(equalTo: hover.bottomAnchor),
            host.widthAnchor.constraint(equalToConstant: Self.canvas.width),
            host.heightAnchor.constraint(equalToConstant: Self.canvas.height),
        ])
        // The pill opens only once the pointer is on the capsule itself (with a few points to spare), not when it comes near the
        // panel's margin; once open, it stays open until the pointer leaves the panel.
        hover.hotRect = { [weak self, weak hover] in
            guard let self, let hover else { return .zero }
            let pill = Self.pillSize(self.model.mode, hovering: self.model.hovering)
            return NSRect(
                x: (hover.bounds.width - pill.width) / 2, y: PillView.margin,
                width: pill.width, height: pill.height
            ).insetBy(dx: -4, dy: -4)
        }
        hover.onHover = { [weak self] inside in
            guard let self, self.model.hovering != inside else { return }
            self.model.hovering = inside
            if !inside { self.model.overNote = false }
            self.refresh()
        }
        hover.onMove = { [weak self] fraction in
            guard let self else { return }
            let overNote = fraction > 0.5
            if self.model.overNote != overNote { self.model.overNote = overNote }
        }
        panel.contentView = hover

        model.onBannerAction = { [weak self] in
            let action = self?.bannerAction
            self?.dismissBanner()
            action?()
        }
        model.onBannerClose = { [weak self] in self?.dismissBanner() }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func show(_ mode: Mode) {
        doneWork?.cancel()
        switch (model.mode, mode) {
        case (.listening, .listening), (.listening, .writing), (.writing, .writing):
            break  // the same trace goes on: from the voice to its reading
        case (_, .listening):
            model.levels = [Float](repeating: 0, count: Model.bars)
            model.live = false
        default:
            break
        }
        model.mode = mode
        refresh()
    }

    func hide() {
        show(.idle)
    }

    /// "✓ 23 words · 0.2 s" for a moment, then the bar.
    func showDone(words: Int, seconds: Double) {
        show(.done(words: words, seconds: seconds))
        let work = DispatchWorkItem { [weak self] in
            guard let self, case .done = self.model.mode else { return }
            self.show(.idle)
        }
        doneWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3, execute: work)
    }

    /// A sentence over the pill for `seconds`, with an optional action and close button. An action's time runs out under it.
    func banner(
        _ text: String, key: String? = nil, action: (title: String, run: () -> Void)? = nil, closable: Bool = false,
        for seconds: TimeInterval = 3
    ) {
        bannerWork?.cancel()
        bannerAction = action?.run
        model.banner = Banner(
            text: text, key: key, action: action?.title, closable: closable,
            deadline: action == nil ? nil : Date().addingTimeInterval(seconds), duration: seconds
        )
        refresh()
        let work = DispatchWorkItem { [weak self] in self?.dismissBanner() }
        bannerWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func dismissBanner() {
        bannerWork?.cancel()
        bannerAction = nil
        guard model.banner != nil else { return }
        model.banner = nil
        refresh()
    }

    func setHint(_ hint: String, key: String?) {
        model.hint = hint
        model.hintKey = key
    }

    /// The microphone's first sound: the bars stop breathing and follow the voice.
    func setLive() {
        guard case .listening = model.mode, !model.live else { return }
        model.live = true
    }

    func setProgress(_ progress: Double?) {
        model.progress = progress
    }

    /// A buffer's level. The trace takes one bar every 50 ms, the loudest of what came in meanwhile: 19 bars hold the last second.
    func push(level: Float) {
        guard case .listening = model.mode, model.live else { return }
        pendingLevel = max(pendingLevel, level)
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLevelAt >= 0.05 else { return }
        lastLevelAt = now
        model.levels.removeFirst()
        model.levels.append(pendingLevel)
        pendingLevel = 0
    }

    /// The panel's size for what it shows, anchored at the bottom centre of the screen with the pointer. It grows at once and
    /// shrinks after the capsule's animation, so the capsule is never clipped.
    private func refresh() {
        let idle = model.mode == .idle
        if idle && model.banner == nil && !showsWhenIdle {
            shrinkWork?.cancel()
            panel.orderOut(nil)
            return
        }
        let pill = Self.pillSize(model.mode, hovering: model.hovering)
        var size = NSSize(width: max(pill.width + 2 * PillView.margin, 84), height: max(pill.height, 14) + 2 * PillView.margin)
        if model.banner != nil {
            size.width = max(size.width, 540)
            size.height += 40
        } else if idle && model.hovering {
            size.width = max(size.width, 260)
            size.height += 40
        }
        // An even width keeps the panel's centre, and so the pill, on the same point whatever the width.
        size.width = (size.width / 2).rounded(.up) * 2

        // While the pointer is on the pill the screen does not change under it.
        if !model.hovering || !panel.isVisible { screen = Self.screenWithPointer() }
        guard let visible = screen?.visibleFrame else { return }
        let frame = NSRect(
            x: (visible.midX - size.width / 2).rounded(),
            y: visible.minY + 10 - PillView.margin,
            width: size.width, height: size.height
        )
        shrinkWork?.cancel()
        let current = panel.frame
        if panel.isVisible && (frame.width < current.width || frame.height < current.height) {
            let grown = NSRect(
                x: min(frame.minX, current.minX), y: frame.minY,
                width: max(frame.width, current.width), height: max(frame.height, current.height)
            )
            panel.setFrame(grown, display: true)
            let work = DispatchWorkItem { [weak self] in self?.panel.setFrame(frame, display: true) }
            shrinkWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        } else {
            panel.setFrame(frame, display: true)
        }
        panel.orderFrontRegardless()
    }

    private static func screenWithPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    }
}

// MARK: The panel

/// A borderless panel that floats over every app and Space, takes clicks, and never becomes key or activates the app.
private final class PillPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 84, height: 40),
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
        becomesKeyOnlyIfNeeded = true
        isMovable = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Tells when the pointer enters, moves (as a fraction of the width) and leaves, whichever app is active.
private final class HoverView: NSView {
    var onHover: (Bool) -> Void = { _ in }
    var onMove: (CGFloat) -> Void = { _ in }
    /// Where the pointer must be for the pill to open.
    var hotRect: () -> NSRect = { .zero }
    private var inside = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) { moved(event) }
    override func mouseMoved(with event: NSEvent) { moved(event) }

    override func mouseExited(with event: NSEvent) {
        guard inside else { return }
        inside = false
        onHover(false)
    }

    private func moved(_ event: NSEvent) {
        guard bounds.width > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !inside {
            guard hotRect().contains(point) else { return }
            inside = true
            onHover(true)
        }
        onMove(point.x / bounds.width)
    }
}

/// A click on an inactive panel acts at once, instead of only bringing the window forward.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: Style

private enum Style {
    static let fill = Color(white: 0.055)
    static let stroke = Color.white.opacity(0.16)
    /// A rim one physical pixel wide: 0.5 pt on a Retina screen, 1 pt at 1x. A fixed 0.5 pt is half a pixel at 1x and blurs away.
    static func hairline(_ scale: CGFloat) -> CGFloat { 1 / max(scale, 1) }
    static let dim = Color.white.opacity(0.56)
    static let record = Color(red: 1, green: 0.27, blue: 0.23)
    /// The capsule's change of shape: quick, settling without a bounce.
    static let shape = Animation.spring(response: 0.3, dampingFraction: 0.86)
    static let fade = Animation.easeOut(duration: 0.15)
}

/// Content comes in out of a slight blur, as if focused, and leaves the same way.
private struct Focus: ViewModifier {
    let away: Bool
    func body(content: Content) -> some View {
        content
            .opacity(away ? 0 : 1)
            .blur(radius: away ? 5 : 0)
            .scaleEffect(away ? 0.94 : 1)
    }
}

private extension AnyTransition {
    static func focus(_ reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .modifier(active: Focus(away: true), identity: Focus(away: false))
    }
}

// MARK: The views

private struct PillView: View {
    /// Room around the capsule in the panel, for its shadow.
    static let margin: CGFloat = 14

    let model: Overlay.Model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            line
            pill
        }
        .padding(.bottom, Self.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? Style.fade : Style.shape, value: model.mode)
        .animation(reduceMotion ? Style.fade : Style.shape, value: model.hovering)
        .animation(Style.fade, value: model.banner)
        .animation(Style.fade, value: model.overNote)
    }

    // The line above the pill: a banner, or the hint of the open idle pill.
    @ViewBuilder private var line: some View {
        if let banner = model.banner {
            BannerView(banner: banner, onAction: model.onBannerAction, onClose: model.onBannerClose)
                .id(banner.id)
                .transition(.focus(reduceMotion))
        } else if case .idle = model.mode, model.hovering {
            Group {
                if model.overNote {
                    BannerView(banner: .init(text: "Start Notetaker", key: "⌥M"))
                } else {
                    BannerView(banner: .init(text: model.hint, key: model.hintKey))
                }
            }
            .transition(.focus(reduceMotion))
        }
    }

    private var pill: some View {
        let size = Overlay.pillSize(model.mode, hovering: model.hovering)
        // At rest the same capsule, small: a dark bar with a light rim, so it reads on a white page as on a dark one.
        let closed = face == .bar
        return ZStack {
            Capsule().fill(Style.fill)
            content
        }
        .frame(width: size.width, height: size.height)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(closed ? 0.28 : 0.16), lineWidth: Style.hairline(displayScale)))
        .shadow(color: .black.opacity(closed ? 0.22 : 0.32), radius: closed ? 3 : 7, y: closed ? 1 : 3)
    }

    private enum Face: Hashable { case bar, buttons, voice, done }

    private var face: Face {
        switch model.mode {
        case .idle: model.hovering ? .buttons : .bar
        case .listening, .writing: .voice
        case .done: .done
        }
    }

    @ViewBuilder private var content: some View {
        Group {
            switch model.mode {
            case .idle:
                if model.hovering {
                    HStack(spacing: 2) {
                        IconButton(symbol: "mic.fill", label: "Start dictation", highlighted: !model.overNote, action: model.onMicrophone)
                        IconButton(symbol: "record.circle", label: "Start Notetaker", highlighted: model.overNote, action: model.onNote)
                    }
                    .padding(3)
                } else {
                    RestingBar(progress: model.progress)
                }

            case .listening(let handsFree, let note, let since):
                voice(handsFree: handsFree, note: note, since: since, reading: false)

            case .writing:
                voice(handsFree: false, note: false, since: nil, reading: true)

            case .done(let words, let seconds):
                Done(words: words, seconds: seconds)
            }
        }
        .id(face)
        .transition(.focus(reduceMotion))
    }

    private func voice(handsFree: Bool, note: Bool, since: Date?, reading: Bool) -> some View {
        HStack(spacing: Metrics.gap) {
            if handsFree {
                RoundButton(symbol: "xmark", label: "Cancel", filled: false, action: model.onCancel)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            if note {
                RecordDot().transition(.opacity)
            }
            VoiceBars(levels: model.levels, reading: reading, live: reading || model.live)
            if note, let since {
                Elapsed(since: since).transition(.opacity)
            }
            if handsFree {
                RoundButton(symbol: "checkmark", label: note ? "Save the note" : "Finish", filled: true, action: model.onFinish)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.horizontal, handsFree ? Metrics.inset : Metrics.openEnd)
    }
}

/// The open pill's measures. Every width is the sum of what it holds, so no space is left over to spread unevenly.
///
/// - `inset`: a round button's distance from the capsule's edge, the same on every side: (32 - 20) / 2, so the circle sits
///   concentric in the capsule's end.
/// - `openEnd`: where the bars begin and end with no button: at the capsule's radius, where its curve ends.
/// - `gap`: between any two things in the pill.
enum Metrics {
    static let height: CGFloat = 32
    static let button: CGFloat = 20
    static let inset: CGFloat = (height - button) / 2
    static let openEnd: CGFloat = height / 2
    static let gap: CGFloat = 10
    static let dot: CGFloat = 7
    static let elapsed: CGFloat = 32
    /// The bars' length: the same in every state, so the voice does not stretch when ✕ and ✓ come in.
    static let tone: CGFloat = 19 * 3 + 18 * 2  // Overlay.Model.bars bars, 3 wide, 2 apart

    static func voiceWidth(handsFree: Bool, note: Bool) -> CGFloat {
        var width = tone
        if handsFree { width += 2 * (inset + button + gap) } else { width += 2 * openEnd }
        if note { width += dot + gap + elapsed + gap }
        return width
    }
}

/// Undertone at rest: the small dark bar. While the model downloads, it fills from the left as far as the download has come.
private struct RestingBar: View {
    let progress: Double?

    var body: some View {
        GeometryReader { geometry in
            if let progress {
                Capsule()
                    .fill(.white.opacity(0.75))
                    .frame(width: max(geometry.size.height, geometry.size.width * min(max(progress, 0), 1)))
                    .animation(.easeOut(duration: 0.3), value: progress)
            }
        }
        .padding(2)
        .accessibilityElement()
        .accessibilityLabel(progress.map { "Preparing the speech model, \(Int($0 * 100)) percent" } ?? "Undertone, ready")
    }
}

/// The voice: one white bar for every 50 ms of the last second, tall where you are loud, the newest on the right.
/// While the model reads, the bars stop and dim, and a light runs over them. Before the microphone's first sound they are dots that
/// breathe out from the middle: the pill is open, the microphone is still coming up.
private struct VoiceBars: View {
    let levels: [Float]
    let reading: Bool
    let live: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: (live && !reading) || reduceMotion)) { context in
            HStack(alignment: .center, spacing: 2) {
                ForEach(levels.indices, id: \.self) { index in
                    Capsule()
                        .fill(.white)
                        .frame(width: 3, height: 3 + 15 * CGFloat(levels[index]))
                        .opacity(opacity(index, at: context.date))
                }
            }
        }
        .frame(width: Metrics.tone, height: 20)
        .animation(.easeOut(duration: 0.08), value: levels)
        .accessibilityHidden(true)
    }

    /// Waiting: a slow wave out from the middle. Listening: the oldest bars fainter. Reading: dim, with a light running left to
    /// right once every 0.8 s.
    private func opacity(_ index: Int, at date: Date) -> Double {
        let x = Double(index) / Double(max(levels.count - 1, 1))
        if !live {
            guard !reduceMotion else { return 0.35 }
            let phase = date.timeIntervalSinceReferenceDate / 1.1 - abs(x - 0.5) * 1.2
            return 0.2 + 0.45 * (0.5 + 0.5 * cos(phase * 2 * .pi))
        }
        guard reading else { return 0.45 + 0.55 * min(1, x * 2) }
        guard !reduceMotion else { return 0.4 }
        let light = -0.2 + 1.4 * date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8) / 0.8
        return 0.35 + 0.65 * max(0, 1 - abs(x - light) / 0.18)
    }
}

/// The note's red dot, breathing while it records.
private struct RecordDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Circle()
                .fill(Style.record)
                .frame(width: 7, height: 7)
                .opacity(reduceMotion ? 1 : 0.55 + 0.45 * (0.5 + 0.5 * cos(t * 2 * .pi / 1.6)))
        }
        .accessibilityLabel("Recording a note")
    }
}

/// How long the note has been recording, m:ss.
private struct Elapsed: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(since)))
            Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Style.dim)
                .frame(width: Metrics.elapsed, alignment: .trailing)
        }
    }
}

/// "✓ 23 words · 0.2 s": the text went in, and how fast the Mac read it.
private struct Done: View {
    let words: Int
    let seconds: Double

    static let spacing: CGFloat = 6
    static let check: CGFloat = 10

    static func count(_ words: Int) -> String { words == 1 ? "1 word" : "\(words) words" }
    static func time(_ seconds: Double) -> String { String(format: "%.1f s", max(seconds, 0.1)) }

    /// The pill's width for this text: its measured width, the check, the spacing, and the open ends.
    @MainActor static func width(words: Int, seconds: Double) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let text = [count(words), "·", time(seconds)]
            .map { ($0 as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }
            .reduce(0, +)
        return (text + check + 3 * spacing + 2 * Metrics.openEnd).rounded(.up)
    }

    var body: some View {
        HStack(spacing: Self.spacing) {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: Self.check)
            Text(Self.count(words))
                .foregroundStyle(.white)
            Text("·").foregroundStyle(Style.dim)
            Text(Self.time(seconds))
                .foregroundStyle(Style.dim)
        }
        .fixedSize()
        .font(.system(size: 12, weight: .medium))
        .monospacedDigit()
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// A line over the pill: its text, a key cap, an action with its time running out under it, a close button.
private struct BannerView: View {
    let banner: Overlay.Banner
    var onAction: () -> Void = {}
    var onClose: () -> Void = {}
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 7) {
                Text(banner.text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                if let key = banner.key {
                    Text(key)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(RoundedRectangle(cornerRadius: 4.5).fill(.white.opacity(0.14)))
                }
                if let action = banner.action {
                    Button(action: onAction) {
                        Text(action)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.15)))
                            .overlay(alignment: .bottom) {
                                if let deadline = banner.deadline, banner.duration > 0 {
                                    Countdown(deadline: deadline, duration: banner.duration)
                                        .padding(.horizontal, 3)
                                        .padding(.bottom, 1)
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(action)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, banner.action == nil ? 12 : 4)
            .padding(.vertical, banner.action == nil ? 6.5 : 4)
            .background(Capsule().fill(Style.fill))
            .overlay(Capsule().strokeBorder(Style.stroke, lineWidth: Style.hairline(displayScale)))

            if banner.closable {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 25, height: 25)
                        .background(Circle().fill(Style.fill))
                        .overlay(Circle().strokeBorder(Style.stroke, lineWidth: Style.hairline(displayScale)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
        }
        .lineLimit(1)
        // Never wider than the panel (540) less the room for the shadow: a long error or microphone name is cut at its end
        // instead of losing the capsule's rounded ends at the panel's edges.
        .frame(maxWidth: 540 - 2 * PillView.margin)
        .shadow(color: .black.opacity(0.32), radius: 7, y: 3)
    }
}

/// A hairline that runs out as the action's time does.
private struct Countdown: View {
    let deadline: Date
    let duration: TimeInterval

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                let left = max(0, min(1, deadline.timeIntervalSince(context.date) / duration))
                Capsule()
                    .fill(.white.opacity(0.42))
                    .frame(width: geometry.size.width * left, height: 1.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: 1.5)
    }
}

private struct IconButton: View {
    let symbol: String
    let label: String
    let highlighted: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white.opacity(highlighted ? 1 : 0.62))
                .frame(width: 42, height: 26)
                .background(Capsule().fill(.white.opacity(highlighted ? 0.13 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct RoundButton: View {
    let symbol: String
    let label: String
    let filled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(filled ? Color.black : Color.white.opacity(0.85))
                .frame(width: 20, height: 20)
                .background(Circle().fill(filled ? Color.white : Color.white.opacity(0.15)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
