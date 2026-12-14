import AppKit
import Observation
import SwiftUI
import UndertoneCore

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
        /// A call may have begun: the pill opens into the offer to take notes. `title` says what was seen ("Call on Zoom",
        /// "Mic on in Chrome").
        case offer(title: String)
    }

    /// A line above the pill. With `detail` it is an alert: what went wrong and why, with ✕.
    struct Banner: Equatable {
        let id = UUID()
        var text: String
        var key: String?
        var detail: String?
        var action: String?
        /// An alert's time, run out by the ring around its ✕.
        var ends: Date?
        var seconds: TimeInterval = 0
    }

    @Observable @MainActor
    final class Model {
        static let bars = 24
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
        /// The icon of the app in the call, while the pill offers to take notes.
        var offerIcon: NSImage?
        var onTakeNotes: () -> Void = {}
        var onDecline: () -> Void = {}
        /// When the offer closes by itself, and how long it lasts; while the pointer is on it, the share of time left, frozen.
        var offerDeadline: Date?
        var offerDuration: TimeInterval = 12
        var offerFrozen: Double?
        var offerLine = ""
        var levels = [Float](repeating: 0, count: bars)
        /// When the newest level came in, for the bars' glide.
        var pushedAt: TimeInterval = 0
        /// When the voice stopped and its reading began, for the bars' sinking.
        var readingSince = Date()
        /// When the microphone gave its first sound, for the bars lighting up.
        var liveSince = Date.distantPast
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
    static let canvas = CGSize(width: 600, height: 200)

    /// The capsule's size in each state. The panel follows it.
    static func pillSize(_ mode: Mode, hovering: Bool) -> CGSize {
        switch mode {
        case .idle: hovering ? CGSize(width: 92, height: 32) : CGSize(width: 40, height: 8)
        case .listening(let handsFree, let note, _):
            CGSize(width: Metrics.voiceWidth(handsFree: handsFree, note: note), height: Metrics.height)
        case .writing: CGSize(width: Metrics.voiceWidth(handsFree: false, note: false), height: Metrics.height)
        case .done(let words, let seconds): CGSize(width: Done.width(words: words, seconds: seconds), height: Metrics.height)
        // The offer is a card above the pill; the pill stays at rest under it.
        case .offer: CGSize(width: 40, height: 8)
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
            if case .offer = self.model.mode {
                return NSRect(
                    x: (hover.bounds.width - Offer.size.width) / 2, y: PillView.margin,
                    width: Offer.size.width, height: pill.height + PillView.gap + Offer.size.height
                ).insetBy(dx: -4, dy: -4)
            }
            return NSRect(
                x: (hover.bounds.width - pill.width) / 2, y: PillView.margin,
                width: pill.width, height: pill.height
            ).insetBy(dx: -4, dy: -4)
        }
        hover.onHover = { [weak self] inside in
            guard let self, self.model.hovering != inside else { return }
            self.model.hovering = inside
            if !inside { self.model.overNote = false }
            self.holdOffer(inside)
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
        if mode == .writing, model.mode != .writing { model.readingSince = Date() }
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
    /// The pill opens into the offer to take notes, for `seconds`, then closes again on its own. Its time runs out under
    /// the button, and stops while the pointer is on the pill. `decline` is ✕, not the time running out.
    func offer(
        _ title: String, line: String, icon: NSImage?, for seconds: TimeInterval = 12,
        take: @escaping () -> Void, decline: @escaping () -> Void
    ) {
        guard model.mode == .idle else { return }
        doneWork?.cancel()
        model.offerIcon = icon
        model.offerLine = line
        model.onTakeNotes = { [weak self] in
            self?.endOffer()
            take()
        }
        model.onDecline = { [weak self] in
            self?.endOffer()
            decline()
        }
        model.offerDuration = seconds
        model.offerFrozen = nil
        show(.offer(title: title))
        runOffer(for: seconds)
        // VoiceOver hears it: the pill never takes the focus, so nothing else would tell it.
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: "\(title). Take notes with Option M.", .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }

    private func runOffer(for seconds: TimeInterval) {
        doneWork?.cancel()
        model.offerDeadline = Date().addingTimeInterval(seconds)
        let work = DispatchWorkItem { [weak self] in self?.endOffer() }
        doneWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// The pointer on the offer stops its time; leaving gives back what was left, never less than three seconds.
    private func holdOffer(_ held: Bool) {
        guard case .offer = model.mode, let deadline = model.offerDeadline else { return }
        if held {
            doneWork?.cancel()
            model.offerFrozen = max(0, deadline.timeIntervalSinceNow) / model.offerDuration
        } else if let frozen = model.offerFrozen {
            model.offerFrozen = nil
            let left = max(3, frozen * model.offerDuration)
            model.offerDuration = left / max(frozen, 0.01)
            runOffer(for: left)
        }
    }

    /// The offer goes away (its call ended before an answer).
    func withdrawOffer() { endOffer() }

    private func endOffer() {
        guard case .offer = model.mode else { return }
        model.offerDeadline = nil
        model.offerFrozen = nil
        show(.idle)
    }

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
        _ text: String, detail: String? = nil, key: String? = nil,
        action: (title: String, run: () -> Void)? = nil, for seconds: TimeInterval = 3
    ) {
        bannerWork?.cancel()
        bannerAction = action?.run
        model.banner = Banner(
            text: text, key: key, detail: detail, action: action?.title,
            ends: Date().addingTimeInterval(seconds), seconds: seconds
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
        model.liveSince = Date()
    }

    func setProgress(_ progress: Double?) {
        model.progress = progress
    }

    /// A buffer's level. The trace takes one bar every 50 ms, the loudest of what came in meanwhile: 19 bars hold the last second.
    func push(level: Float) {
        guard case .listening = model.mode, model.live else { return }
        pendingLevel = max(pendingLevel, level)
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLevelAt >= VoiceBars.step else { return }
        lastLevelAt = now
        model.levels.removeFirst()
        model.levels.append(pendingLevel)
        model.pushedAt = now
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
        if case .offer = model.mode {
            size.width = max(size.width, Offer.size.width + 2 * PillView.margin)
            size.height += PillView.gap + Offer.size.height + 16
        } else if let banner = model.banner {
            size.width = max(size.width, 540)
            size.height += BannerView.height(banner) + PillView.gap + 12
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
    /// The cards' ground: darker than the pill, flat, with no rim.
    static let paper = Color(white: 0.02)
    /// The answer's fill in a card: a warm off-white, softer than paper white on near-black.
    static let light = Color(red: 0.93, green: 0.92, blue: 0.89)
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
    /// Between the line above the pill and the pill.
    static let gap: CGFloat = 8

    let model: Overlay.Model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(spacing: Self.gap) {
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
        if case .offer(let title) = model.mode {
            Offer(
                title: title, line: model.offerLine, icon: model.offerIcon, deadline: model.offerDeadline,
                duration: model.offerDuration, frozen: model.offerFrozen, take: model.onTakeNotes, decline: model.onDecline
            )
            .transition(reduceMotion ? .opacity : .scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
        } else if let banner = model.banner {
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
        case .offer: .bar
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

            case .offer:
                RestingBar(progress: nil)
            }
        }
        .id(face)
        .transition(.focus(reduceMotion))
    }

    @ViewBuilder
    private func voice(handsFree: Bool, note: Bool, since: Date?, reading: Bool) -> some View {
        if note, !reading {
            // A note: that it records, for how long, and how to end it. Its words are in the note window; the microphone's
            // bars would show only one side of a call.
            HStack(spacing: 0) {
                RecordDot()
                Elapsed(since: since ?? Date())
                    .padding(.leading, Metrics.noteGap)
                Spacer(minLength: Metrics.gap)
                RoundButton(symbol: "checkmark", label: "End the note", filled: true, action: model.onFinish)
            }
            .padding(.leading, Metrics.noteLead)
            .padding(.trailing, Metrics.inset)
        } else {
            dictation(handsFree: handsFree, reading: reading)
        }
    }

    private func dictation(handsFree: Bool, reading: Bool) -> some View {
        HStack(spacing: Metrics.gap) {
            if handsFree {
                RoundButton(symbol: "xmark", label: "Cancel", filled: false, action: model.onCancel)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            VoiceBars(
                levels: model.levels, pushedAt: model.pushedAt, readingSince: model.readingSince, liveSince: model.liveSince,
                reading: reading,
                live: reading || model.live
            )
            if handsFree {
                RoundButton(symbol: "checkmark", label: "Finish", filled: true, action: model.onFinish)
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
    static let elapsed: CGFloat = 40  // "1:02:05" at 11.5 pt: a meeting runs past an hour
    /// The bars' length: the same in every state, so the voice does not stretch when ✕ and ✓ come in.
    static let tone: CGFloat = 24 * 2 + 23 * 2  // Overlay.Model.bars bars, 2 wide, 2 apart

    /// The note's dot sits where the curve of the end centres it.
    static let noteLead: CGFloat = openEnd - dot / 2
    static let noteGap: CGFloat = 8

    static func voiceWidth(handsFree: Bool, note: Bool) -> CGFloat {
        if note { return (noteLead + dot + noteGap + elapsed + gap + button + inset).rounded(.up) }
        return tone + (handsFree ? 2 * (inset + button + gap) : 2 * openEnd)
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

/// The voice, drawn in one pass: a row of bars that slides left as the voice comes in at the right, the oldest fading out.
///
/// - Waiting (the microphone not yet live): flat, dim dots that only breathe in light. Height is the voice; until there is one,
///   nothing grows. When the microphone comes alive the dots light up from the middle out, in a quarter of a second: speak.
/// - Listening: each bar is a tenth of a second of voice; the row glides by a bar's width between two, at an even, unhurried
///   pace (40 pt a second), so it scrolls instead of jumping.
/// - Reading: the bars sink back to dots, and a light runs across them.
private struct VoiceBars: View {
    let levels: [Float]
    /// When the newest level came in (system uptime): the row's glide is measured from it.
    let pushedAt: TimeInterval
    let readingSince: Date
    let liveSince: Date
    let reading: Bool
    let live: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    /// How much voice each bar holds, in seconds.
    static let step: TimeInterval = 0.1
    private static let width: CGFloat = 2
    private static let pitch: CGFloat = 4
    private static let dot: CGFloat = 2
    private static let tallest: CGFloat = 18

    var body: some View {
        TimelineView(.animation(paused: reduceMotion && live)) { context in
            Canvas { canvas, size in
                draw(in: &canvas, size: size, at: context.date)
            }
        }
        .frame(width: Metrics.tone, height: 20)
        // The oldest voice fades out on the left; the newest slides in under a short fade on the right.
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.12), location: 0),
                    .init(color: .white, location: 0.45),
                    .init(color: .white, location: 0.93),
                    .init(color: .white.opacity(0), location: 1),
                ],
                startPoint: .leading, endPoint: .trailing
            )
        }
        .accessibilityHidden(true)
    }

    private func draw(in canvas: inout GraphicsContext, size: CGSize, at date: Date) {
        let count = levels.count
        let t = date.timeIntervalSinceReferenceDate
        // The glide: a new level enters one bar to the right and moves into place over one step, on the pixel grid.
        var glide: CGFloat = 0
        if live, !reading, !reduceMotion {
            let progress = min(1, (ProcessInfo.processInfo.systemUptime - pushedAt) / Self.step)
            glide = (Self.pitch * CGFloat(1 - progress) * displayScale).rounded() / displayScale
        }
        // Reading: the bars sink over 0.3 s, eased out.
        var sink: Double = 0
        if reading {
            let p = min(1, date.timeIntervalSince(readingSince) / 0.3)
            sink = reduceMotion ? 1 : 1 - pow(1 - p, 3)
        }
        for index in 0..<count {
            let x = Double(index) / Double(max(count - 1, 1))
            var height = Self.dot
            var opacity = 1.0
            // How far the lighting-up has come to this dot: from the middle out, over a quarter of a second.
            let lit = live && !reading
                ? (reduceMotion ? 1 : min(1, max(0, date.timeIntervalSince(liveSince) / 0.25 * 1.6 - abs(x - 0.5) * 1.6)))
                : 1
            if !live || lit < 1 {
                // Waiting: the row breathes, all of it nearly together, every 1.6 s; nothing moves up or down.
                let breath = reduceMotion ? 0.5 : 0.5 + 0.5 * sin((t / 1.6 - abs(x - 0.5) * 0.15) * 2 * .pi)
                let waiting = 0.16 + 0.2 * breath
                opacity = live ? waiting + (1 - waiting) * lit : waiting
            } else {
                let voice = Self.dot + (Self.tallest - Self.dot) * CGFloat(pow(Double(min(max(levels[index], 0), 1)), 0.8))
                height = voice + (Self.dot - voice) * CGFloat(sink)
                if reading, !reduceMotion {
                    // A light running left to right once every 0.9 s, after the bars have sunk.
                    let light = -0.25 + 1.5 * t.truncatingRemainder(dividingBy: 0.9) / 0.9
                    opacity = 1 - sink * (0.62 - 0.62 * max(0, 1 - abs(x - light) / 0.2))
                } else if reading {
                    opacity = 0.45
                }
            }
            let left = CGFloat(index) * Self.pitch + glide
            let rect = CGRect(x: left, y: (size.height - height) / 2, width: Self.width, height: height)
            canvas.fill(Path(roundedRect: rect, cornerRadius: Self.width / 2), with: .color(.white.opacity(opacity)))
        }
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
            Text(MeetingTranscript.clock(Double(seconds)))
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Style.dim)
                .frame(width: Metrics.elapsed, alignment: .leading)
        }
    }
}

/// "✓ 23 words · 0.2 s": the text went in, and how fast the Mac read it.
/// The card above the pill, flat as paper: near-black, no rim, a mark and a title with ✕ in a ring that runs out with the
/// card's time, the sentence under them, the answers on the right. The offer of a call and every alert use it.
struct Card<Mark: View, Actions: View>: View {
    let title: String
    let detail: String
    var deadline: Date?
    var duration: TimeInterval = 0
    /// The share of time left, held still while the pointer is on the card.
    var frozen: Double?
    /// Whether there is an answer beside ✕: without one the card ends under its sentence.
    var answered = true
    let close: () -> Void
    @ViewBuilder let mark: Mark
    @ViewBuilder let actions: Actions

    static var width: CGFloat { 340 }
    /// The most it takes: two lines of detail and a row of answers.
    static var height: CGFloat { 12 + 28 + 6 + 34 + 14 + 30 + 14 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                mark
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 12)
                CloseRing(deadline: deadline, duration: duration, frozen: frozen, action: close)
            }
            .frame(height: 28)
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .padding(.trailing, 24)
            if answered {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    actions
                }
                .padding(.top, 14)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .frame(width: Self.width)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Style.paper))
        .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
        .accessibilityElement(children: .contain)
    }
}

/// ✕ in a ring; the ring is the card's time, running out.
private struct CloseRing: View {
    let deadline: Date?
    let duration: TimeInterval
    let frozen: Double?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1.5)
                if let deadline, duration > 0 {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: frozen != nil)) { context in
                        let left = frozen ?? max(0, min(1, deadline.timeIntervalSince(context.date) / duration))
                        Circle()
                            .inset(by: 0.75)
                            .trim(from: 0, to: left)
                            .stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                }
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 28, height: 28)
            .contentShape(Circle())
        }
        .buttonStyle(PillPress())
        .accessibilityLabel("Dismiss")
    }
}

/// An answer in a card: off-white, dark text.
private struct CardButton: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.black)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Style.light))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// The offer to take notes of a call: the app's icon and what was seen, the question, one answer. ✕ is "not now".
private struct Offer: View {
    let title: String
    let line: String
    let icon: NSImage?
    let deadline: Date?
    let duration: TimeInterval
    let frozen: Double?
    let take: () -> Void
    let decline: () -> Void

    static var size: CGSize { CGSize(width: Card<EmptyView, EmptyView>.width, height: Card<EmptyView, EmptyView>.height) }

    var body: some View {
        Card(title: title, detail: line, deadline: deadline, duration: duration, frozen: frozen, close: decline) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "video.fill").foregroundStyle(.white)
                }
            }
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
        } actions: {
            Button(action: take) {
                HStack(spacing: 6) {
                    Text("Take notes")
                    Text("⌥M").fontWeight(.heavy).foregroundStyle(.black.opacity(0.55))
                }
                .modifier(CardButton())
            }
            .buttonStyle(PillPress())
            .accessibilityLabel("Take notes, Option M")
        }
    }
}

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
/// What is said above the pill, in the form its content asks for:
///
/// - a tip, nothing to do: "Dictate **fn**", "Using AirPods";
/// - a toast, one thing to do: "Transcript cancelled  [Undo]";
/// - an alert, something went wrong: a card with a red mark, the reason, ✕, and the way out if there is one.
struct BannerView: View {
    let banner: Overlay.Banner
    var onAction: () -> Void = {}
    var onClose: () -> Void = {}

    /// The height it takes above the pill, for the panel.
    static func height(_ banner: Overlay.Banner) -> CGFloat {
        banner.detail != nil ? Card<EmptyView, EmptyView>.height : banner.action == nil ? 28 : 36
    }

    var body: some View {
        if let detail = banner.detail {
            Card(
                title: banner.text, detail: detail, deadline: banner.ends, duration: banner.seconds,
                answered: banner.action != nil, close: onClose
            ) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Style.record)
            } actions: {
                if let action = banner.action {
                    Button(action: onAction) { Text(action).modifier(CardButton()) }
                        .buttonStyle(PillPress())
                }
            }
        } else {
            line
        }
    }

    private var line: some View {
        let shape = RoundedRectangle(cornerRadius: banner.action == nil ? 9 : 12, style: .continuous)
        return HStack(spacing: 5) {
            Text(banner.text).font(.system(size: banner.action == nil ? 12 : 13, weight: .medium))
            if let key = banner.key {
                Text(key).font(.system(size: 12, weight: .heavy))
            }
            if let action = banner.action {
                Button(action: onAction) {
                    Text(action)
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.12)))
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(PillPress())
                .padding(.leading, 9)
            }
        }
        .foregroundStyle(.white)
        .lineLimit(1)
        .padding(.leading, banner.action == nil ? 10 : 14)
        .padding(.trailing, banner.action == nil ? 10 : 5)
        .frame(height: Self.height(banner))
        .background(shape.fill(Style.paper))
        .frame(maxWidth: 540 - 2 * PillView.margin)
        .shadow(color: .black.opacity(0.4), radius: 12, y: 5)
    }
}

/// A hairline that runs out as the action's time does.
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
        .buttonStyle(PillPress())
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
                // A 24 pt target in a 20 pt circle: easy to hit with a pointer in motion, same layout.
                .padding(2)
                .contentShape(Circle())
                .padding(-2)
        }
        .buttonStyle(PillPress())
        .accessibilityLabel(label)
    }
}

/// A press in the pill: the control dims and gives a little, and lifts a touch under the pointer.
private struct PillPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Pressable(configuration: configuration)
    }

    private struct Pressable: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .brightness(hovering && !configuration.isPressed ? 0.06 : 0)
                .opacity(configuration.isPressed ? 0.72 : 1)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .onHover { hovering = $0 }
        }
    }
}
