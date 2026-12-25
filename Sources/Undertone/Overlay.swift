import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI
import UndertoneCore

/// The island at the top centre of the screen, and the line under it: black, hanging from the top edge.
///
/// On a screen with a camera notch the island is the notch: at rest it hides inside it, and when there is something to show it
/// grows out of it to both sides, one wing left of the camera and one right, at the menu bar's height. On a screen without a notch
/// (an external display) it is a small black tab at rest, and grows into the same island with its two sides together.
///
/// One shape that changes size, never a swap of views. What it says is true: the words written, the seconds the model took, how
/// long Undo lasts.
///
/// - Idle: hidden in the notch, or a small tab; while the model downloads, its progress. Under the pointer it opens into the
///   microphone and the Notetaker; under the half the pointer is on, a line says what it does and its key ("Dictate fn",
///   "Start Notetaker ⌥M"), and slides from half to half as the pointer does.
/// - Listening: the microphone on the left, the voice on the right as white bars that scroll to the left. Hands-free, ✕ on the
///   left and ✓ after the voice; a note is a breathing red dot on the left, its time and ✓ on the right.
/// - Writing: the bars stop and a light runs over them while the model reads it.
/// - Done: "✓ | 23 words · 0.2 s" for a moment, then rest.
/// - The line under it: a sentence for a few seconds, with an action (Undo, Copy) whose time runs out, and a close button.
///
/// - New voices: after a dictation with voices it does not know, a card with a field for the name of each.
///
/// It lives in a panel that never activates Undertone and becomes key only for a click in one of those fields, so any other click
/// on it leaves the focus in the field being dictated into. The panel is only a little bigger than what it shows, so it does not take clicks meant for the apps below.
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
        /// A dictation had voices with no name yet: a card asks for them, `count` fields.
        case naming(count: Int)

        /// A card that closes by itself when its time runs out.
        var isCard: Bool {
            switch self {
            case .offer, .naming: true
            default: false
            }
        }
    }

    /// A voice the card asks the name of: its number in the text, something it said, and what is typed so far.
    struct NewVoice: Identifiable, Equatable {
        let id: Int
        let words: String
        var name = ""
        /// The name it was proposed with, to confirm or correct; empty when there is none.
        var guess = ""
    }

    /// A line above the pill. With `detail` it is an alert: what went wrong and why, with ✕.
    struct Banner: Equatable {
        let id = UUID()
        var text: String
        var key: String?
        var detail: String?
        var action: String?
        /// A second answer, quiet, before the first: the "Never" of a question.
        var secondary: String?
        /// An alert's time, run out by the ring around its ✕.
        var ends: Date?
        var seconds: TimeInterval = 0
        /// The red dot of a note recording, before the text: a note started, or one that asks something.
        var recording = false
    }

    @Observable @MainActor
    final class Model {
        static let bars = 24
        var mode: Mode = .idle
        var hovering = false
        /// Under the pointer, on the open idle pill: the Notetaker's half rather than the microphone's.
        var overNote = false
        /// What the microphone's hint says: "Dictate", or why it cannot yet.
        var hint = String(localized: "Loading…")
        var hintKey: String?
        var banner: Banner?
        /// The model's download and preparation, 0...1, while it lasts.
        var progress: Double?
        /// The mark of the app in the call, by its name in `CallMarks`, while the pill offers to take notes.
        var offerMark: String?
        var onTakeNotes: () -> Void = {}
        var onDecline: () -> Void = {}
        /// When the offer closes by itself, and how long it lasts; while the pointer is on it, the share of time left, frozen.
        var offerDeadline: Date?
        var offerDuration: TimeInterval = 12
        var offerFrozen: Double?
        var offerLine = ""
        /// The offer's Slides switch: nil without one (no shared screens to keep), else whether it is on.
        var offerSlides: Bool?
        var onToggleSlides: () -> Void = {}
        /// The voices the naming card asks about.
        var newVoices: [NewVoice] = []
        /// The voice whose field has the keyboard; nil when the front app has it.
        var naming: Int? { didSet { if naming != oldValue { onNaming() } } }
        var onNaming: () -> Void = {}
        var named: Bool { newVoices.contains { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
        /// Someone is writing names: the card waits for them, with no time to run out.
        var writingNames: Bool { naming != nil || newVoices.contains { $0.name != $0.guess } }
        var onSaveNames: () -> Void = {}
        var namingTitle = ""
        /// How much voice each bar holds, in seconds.
        static let step: TimeInterval = 0.1
        /// The voice, one level per slot of `step`, the newest last.
        var levels = [Float](repeating: 0, count: bars + 3)
        /// The newest level's slot: system uptime over `step`.
        var lastSlot = 0
        /// When the voice stopped and its reading began, for the bars' sinking.
        var readingSince = Date()
        /// When the microphone gave its first sound, for the bars lighting up.
        var liveSince = Date.distantPast
        /// Whether the microphone has sent its first sound since the dictation opened. Until then the bars breathe as dots.
        var live = false
        /// The camera's notch on the screen the island is on, its width and height; nil on a screen without one.
        var notch: CGSize?

        var onMicrophone: () -> Void = {}
        var onNote: () -> Void = {}
        var onFinish: () -> Void = {}
        var onCancel: () -> Void = {}
        var onBannerAction: () -> Void = {}
        var onBannerClose: () -> Void = {}
        var onBannerSecondary: () -> Void = {}
    }

    /// The SwiftUI view's fixed size: room for the widest line and the open island with the line under it.
    static let canvas = CGSize(width: 640, height: 500)

    /// What the island holds on each side, and how wide each side is: `left` 0 is nothing on the left.
    struct Wings: Equatable {
        var left: CGFloat
        var right: CGFloat
        /// Between the two sides, on a screen without a notch.
        var spacing: CGFloat = Metrics.gap
        /// From the island's edge to what it holds.
        var inset: CGFloat = Metrics.inset
    }

    /// The island's outline: its size, the flare where it meets the top of the screen, the round of its lower corners.
    struct Outline: Equatable {
        var size: CGSize
        var flare: CGFloat
        var radius: CGFloat
    }

    /// What the island shows in each state; nil is at rest.
    static func wings(_ mode: Mode, hovering: Bool, progress: Double?, notch: CGSize?) -> Wings? {
        switch mode {
        case .idle:
            if hovering { return Wings(left: IconButton.width, right: IconButton.width, spacing: 2, inset: 3) }
            // In a notch the rest is hidden, so the download shows on the right; a tab shows it itself.
            if progress != nil, notch != nil { return Wings(left: 0, right: 48) }
            return nil
        case .listening(let handsFree, let note, _):
            if note { return Wings(left: Metrics.button, right: Metrics.elapsed + Metrics.gap + Metrics.button) }
            return Wings(left: Metrics.button, right: Metrics.tone + (handsFree ? Metrics.gap + Metrics.button : 0))
        case .writing: return Wings(left: Metrics.button, right: Metrics.tone)
        case .done(let words, let seconds): return Wings(left: Metrics.button, right: Done.width(words: words, seconds: seconds))
        // The offer is a card under the island; the island stays at rest over it.
        case .offer, .naming: return nil
        }
    }

    /// The island's outline for what it shows. In a notch the wings are the same width, so the island stays centred on the
    /// camera; without one the two sides sit together.
    static func outline(_ wings: Wings?, notch: CGSize?) -> Outline {
        guard let wings else {
            // At rest: just inside the notch, where it cannot be seen, or a small tab from the top edge.
            if let notch { return Outline(size: CGSize(width: notch.width - 8, height: notch.height - 2), flare: 0, radius: 8) }
            return Outline(size: CGSize(width: 44, height: 8), flare: 3, radius: 4)
        }
        if let notch {
            let side = wings.inset + max(wings.left, wings.right) + Metrics.clearance
            return Outline(
                size: CGSize(width: notch.width + 2 * side + 2 * Metrics.flare, height: notch.height),
                flare: Metrics.flare, radius: Metrics.radius
            )
        }
        let inner = wings.left > 0 ? wings.left + wings.spacing + wings.right : wings.right
        return Outline(
            size: CGSize(width: inner + 2 * wings.inset + 2 * Metrics.flare, height: Metrics.height),
            flare: Metrics.flare, radius: Metrics.radius
        )
    }

    private var currentOutline: Outline {
        Self.outline(
            Self.wings(model.mode, hovering: model.hovering, progress: model.progress, notch: model.notch), notch: model.notch
        )
    }

    let model = Model()
    private let panel = PillPanel()
    private var bannerWork: DispatchWorkItem?
    private var bannerAction: (() -> Void)?
    private var bannerSecondary: (() -> Void)?
    private var doneWork: DispatchWorkItem?
    private var shrinkWork: DispatchWorkItem?
    private var screen: NSScreen?
    /// ⌥N, while the naming card is up.
    private var nameShortcut: GlobalShortcut?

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
            // The view keeps one size, pinned to the panel's top centre; the panel only shows more or less of it. If it followed
            // the panel, every resize would lay the island out again, and it would jump into place instead of growing.
            host.centerXAnchor.constraint(equalTo: hover.centerXAnchor),
            host.topAnchor.constraint(equalTo: hover.topAnchor),
            host.widthAnchor.constraint(equalToConstant: Self.canvas.width),
            host.heightAnchor.constraint(equalToConstant: Self.canvas.height),
        ])
        // The island opens only once the pointer is on it (with a few points to spare; at rest, the whole notch or a generous tab),
        // not when it comes near the panel's margin; once open, it stays open until the pointer leaves the panel.
        hover.hotRect = { [weak self, weak hover] in
            guard let self, let hover else { return .zero }
            var island = self.currentOutline.size
            if let notch = self.model.notch {
                island.width = max(island.width, notch.width)
                island.height = max(island.height, notch.height)
            } else {
                island.width = max(island.width, 80)
                island.height = max(island.height, 14)
            }
            let top = hover.bounds.height
            if let card = PillView.cardSize(self.model.mode) {
                let height = island.height + PillView.gap + card.height
                return NSRect(
                    x: (hover.bounds.width - card.width) / 2, y: top - height,
                    width: card.width, height: height
                ).insetBy(dx: -4, dy: -4)
            }
            return NSRect(
                x: (hover.bounds.width - island.width) / 2, y: top - island.height,
                width: island.width, height: island.height
            ).insetBy(dx: -4, dy: -4)
        }
        hover.onHover = { [weak self] inside in
            guard let self, self.model.hovering != inside else { return }
            self.model.hovering = inside
            if !inside { self.model.overNote = false }
            self.holdCard()
            self.refresh()
        }
        hover.onMove = { [weak self] fraction in
            guard let self else { return }
            let overNote = fraction > 0.5
            guard self.model.overNote != overNote else { return }
            self.model.overNote = overNote
            // Crossing from one half to the other clicks under the finger, on a trackpad that can.
            if self.model.mode == .idle {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
        panel.contentView = hover
        model.onNaming = { [weak self] in self?.holdCard() }
        panel.onKey = { [weak self] key in self?.nameKey(key) ?? false }
        panel.onResign = { [weak self] in
            self?.model.naming = nil
        }

        model.onBannerAction = { [weak self] in
            let action = self?.bannerAction
            self?.dismissBanner()
            action?()
        }
        model.onBannerClose = { [weak self] in self?.dismissBanner() }
        model.onBannerSecondary = { [weak self] in
            let action = self?.bannerSecondary
            self?.dismissBanner()
            action?()
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func show(_ mode: Mode) {
        doneWork?.cancel()
        if case .naming = model.mode, model.mode != mode { closeNaming() }
        if mode == .writing, model.mode != .writing { model.readingSince = Date() }
        switch (model.mode, mode) {
        case (.listening, .listening), (.listening, .writing), (.writing, .writing):
            break  // the same trace goes on: from the voice to its reading
        case (_, .listening):
            model.live = false
            restartTrace()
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
        _ title: String, line: String, mark: String?, for seconds: TimeInterval = 12, slides: Bool? = nil,
        toggleSlides: @escaping () -> Bool = { false },
        take: @escaping () -> Void, decline: @escaping () -> Void
    ) {
        guard model.mode == .idle else { return }
        doneWork?.cancel()
        dismissBanner()
        model.offerMark = mark
        model.offerLine = line
        model.offerSlides = slides
        model.onToggleSlides = { [weak self] in
            guard let self else { return }
            self.model.offerSlides = toggleSlides()
            // A touch is the switch's answer, on a trackpad that can.
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
        model.onTakeNotes = { [weak self] in
            self?.endCard()
            take()
        }
        model.onDecline = { [weak self] in
            self?.endCard()
            decline()
        }
        model.offerDuration = seconds
        model.offerFrozen = nil
        show(.offer(title: title))
        runCard(for: seconds)
        // VoiceOver hears it: the pill never takes the focus, so nothing else would tell it.
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: String(localized: "\(title). Take notes with \(Shortcuts.shared.text(.note))."), .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }

    /// The card that asks the names of the voices of the dictation just written, one field each, for `seconds`. Its time stops
    /// while the pointer is on it, a field has the keyboard, or a name is typed and not saved. `save` gets the names typed, by
    /// voice; `decline` is ✕ or Esc, not the time running out.
    func askNames(_ voices: [NewVoice], for seconds: TimeInterval = 10, save: @escaping ([Int: String]) -> Void, decline: @escaping () -> Void) {
        guard model.mode == .idle else { return }
        guard !voices.isEmpty else { return }
        dismissBanner()
        model.namingTitle = NamingCard.title(voices.prefix(NamingCard.most))
        model.newVoices = Array(voices.prefix(NamingCard.most))
        model.naming = nil
        model.onSaveNames = { [weak self] in
            guard let self else { return }
            var names: [Int: String] = [:]
            for voice in self.model.newVoices {
                let name = voice.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { names[voice.id] = name }
            }
            guard !names.isEmpty else { return }
            self.endCard()
            save(names)
        }
        model.onDecline = { [weak self] in
            self?.endCard()
            decline()
        }
        model.offerDuration = seconds
        model.offerFrozen = nil
        panel.takesKeys = true
        nameShortcut = GlobalShortcut(Shortcuts.shared[.name]) { [weak self] in
            Shortcuts.shared.flash(.name)
            self?.startNaming()
        }
        show(.naming(count: model.newVoices.count))
        runCard(for: seconds)
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: model.namingTitle, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }

    /// Gives the keyboard back to the app in front: a panel that is key keeps it until it leaves the screen.
    private func closeNaming() {
        let key = panel.isKeyWindow
        panel.takesKeys = false
        nameShortcut?.remove()
        nameShortcut = nil
        // The voices stay until the next card: this one still shows them while it leaves.
        model.naming = nil
        if key { panel.orderOut(nil) }
    }

    /// For `--preview names-keys`: hands the card keystrokes directly, without taking the keyboard from the front app.
    func previewKeys(_ keys: [(code: Int, text: String)]) {
        for key in keys {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                characters: key.text, charactersIgnoringModifiers: key.text, isARepeat: false, keyCode: UInt16(key.code)
            ) else { continue }
            panel.sendEvent(event)
        }
    }

    /// ⌥N: the keyboard goes to the first field with no name.
    private func startNaming() {
        guard case .naming = model.mode, model.naming == nil else { return }
        panel.makeKey()
        model.naming = (model.newVoices.first { $0.name.isEmpty } ?? model.newVoices.first)?.id
    }

    /// The card's own keys, while it has the keyboard: Tab and Shift-Tab go round the fields, Return saves the names written,
    /// Esc is ✕. A floating panel has no key loop or default button to do it.
    private func nameKey(_ key: PillPanel.Key) -> Bool {
        guard case .naming = model.mode else { return false }
        switch key {
        case .next, .previous:
            let ids = model.newVoices.map(\.id)
            guard let at = ids.firstIndex(where: { $0 == model.naming }) else { model.naming = ids.first; return true }
            model.naming = ids[(at + (key == .next ? 1 : ids.count - 1)) % ids.count]
        case .confirm: model.onSaveNames()
        case .cancel: model.onDecline()
        }
        return true
    }

    private func runCard(for seconds: TimeInterval) {
        doneWork?.cancel()
        model.offerDeadline = Date().addingTimeInterval(seconds)
        let work = DispatchWorkItem { [weak self] in self?.endCard() }
        doneWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// The pointer on a card stops its time, and so does the keyboard in it; leaving gives back what was left, never less than
    /// three seconds.
    private func holdCard() {
        guard model.mode.isCard, let deadline = model.offerDeadline else { return }
        if model.hovering || model.writingNames {
            guard model.offerFrozen == nil else { return }
            doneWork?.cancel()
            model.offerFrozen = max(0, deadline.timeIntervalSinceNow) / model.offerDuration
        } else if let frozen = model.offerFrozen {
            model.offerFrozen = nil
            let left = max(3, frozen * model.offerDuration)
            model.offerDuration = left / max(frozen, 0.01)
            runCard(for: left)
        }
    }

    /// The offer goes away (its call ended before an answer).
    func withdrawOffer() { endCard() }

    private func endCard() {
        guard model.mode.isCard else { return }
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
        action: (title: String, run: () -> Void)? = nil, secondary: (title: String, run: () -> Void)? = nil,
        for seconds: TimeInterval = 3, recording: Bool = false
    ) {
        bannerWork?.cancel()
        bannerAction = action?.run
        bannerSecondary = secondary?.run
        model.banner = Banner(
            text: text, key: key, detail: detail, action: action?.title, secondary: secondary?.title,
            ends: Date().addingTimeInterval(seconds), seconds: seconds, recording: recording
        )
        refresh()
        let work = DispatchWorkItem { [weak self] in self?.dismissBanner() }
        bannerWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func dismissBanner() {
        bannerWork?.cancel()
        bannerAction = nil
        bannerSecondary = nil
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
        restartTrace()
    }

    private func restartTrace() {
        model.levels = [Float](repeating: 0, count: Model.bars + 3)
        model.lastSlot = Int(ProcessInfo.processInfo.systemUptime / Model.step)
    }

    func setProgress(_ progress: Double?) {
        model.progress = progress
    }

    /// A buffer's level, into the slot of the time it came in: each slot holds the loudest of its tenth of a second. The row
    /// scrolls on the clock, not on the buffers, which come at their own uneven pace.
    func push(level: Float) {
        guard case .listening = model.mode, model.live else { return }
        let slot = Int(ProcessInfo.processInfo.systemUptime / Model.step)
        var levels = model.levels
        if slot > model.lastSlot {
            // A slot no buffer fell in carries the voice over, if the gap is short; a longer one is silence.
            let missed = min(slot - model.lastSlot - 1, levels.count)
            levels.append(contentsOf: repeatElement(missed <= 1 ? levels.last ?? 0 : 0, count: missed))
            levels.append(level)
            levels.removeFirst(max(0, levels.count - (Model.bars + 3)))
            model.lastSlot = slot
        } else {
            levels[levels.count - 1] = max(levels[levels.count - 1], level)
        }
        model.levels = levels
    }

    /// The panel's size for what it shows, hanging from the top centre of the screen with the pointer. It grows at once and
    /// shrinks after the island's animation, so the island is never clipped.
    private func refresh() {
        let idle = model.mode == .idle
        if idle && model.banner == nil && !showsWhenIdle {
            shrinkWork?.cancel()
            panel.orderOut(nil)
            return
        }
        // While the pointer is on the island the screen does not change under it.
        if !model.hovering || !panel.isVisible { screen = Self.screenWithPointer() }
        guard let screen else { return }
        let notch = Self.notch(of: screen)
        if model.notch != notch { model.notch = notch }

        let island = currentOutline.size
        var size = NSSize(
            width: max(island.width + 2 * PillView.margin, 84), height: max(island.height, notch?.height ?? 14) + PillView.margin
        )
        if let card = PillView.cardSize(model.mode) {
            size.width = max(size.width, card.width + 2 * PillView.room)
            size.height += PillView.gap + card.height + PillView.room
        } else if let banner = model.banner {
            size.width = max(size.width, BannerView.widest + 2 * PillView.room)
            size.height += BannerView.height(banner) + PillView.gap + PillView.room
        } else if idle && model.hovering {
            // In a notch the card hangs flush with one end of the island and may run past the other; without one it is
            // centred under a button.
            let reach = notch == nil
                ? (IconButton.width + 2) / 2 + HoverHint.widest / 2
                : max(island.width / 2, HoverHint.widest - island.width / 2 + Metrics.flare)
            size.width = max(size.width, 2 * reach + 2 * PillView.room)
            size.height += HoverHint.tallest + PillView.gap + PillView.room
        }
        // An even width keeps the panel's centre, and so the island, on the same point whatever the width.
        size.width = (size.width / 2).rounded(.up) * 2

        // The notch is at the middle of the screen's whole frame, over the menu bar.
        let top = screen.frame.maxY
        let frame = NSRect(
            x: (screen.frame.midX - size.width / 2).rounded(), y: top - size.height,
            width: size.width, height: size.height
        )
        shrinkWork?.cancel()
        let current = panel.frame
        if panel.isVisible && (frame.width < current.width || frame.height < current.height) {
            let width = max(frame.width, current.width), height = max(frame.height, current.height)
            let grown = NSRect(x: (screen.frame.midX - width / 2).rounded(), y: top - height, width: width, height: height)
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

    /// The camera's notch: the width between the menu bar's two halves, and the height the system keeps clear under the top edge.
    private static func notch(of screen: NSScreen) -> CGSize? {
        guard screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea
        else { return nil }
        return CGSize(width: screen.frame.width - left.width - right.width, height: screen.safeAreaInsets.top)
    }
}

// MARK: The panel

/// A borderless panel that floats over every app and Space, takes clicks, and never activates the app. It takes the keyboard only
/// while a card has fields, and then only for a click in one or ⌥N.
private final class PillPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 84, height: 40),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        // Over the menu bar and its status items, which it grows across; under menus that open from them.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        appearance = NSAppearance(named: .darkAqua)
        isMovable = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    enum Key { case next, previous, confirm, cancel }

    var takesKeys = false
    /// Tab, Return and Esc before the field sees them; false leaves the key to it.
    var onKey: (Key) -> Bool = { _ in false }
    var onResign: () -> Void = {}
    override var canBecomeKey: Bool { takesKeys }

    override func resignKey() {
        super.resignKey()
        onResign()
    }

    override func sendEvent(_ event: NSEvent) {
        // While an input method composes (an accent, Japanese), these keys are its own.
        if event.type == .keyDown, (firstResponder as? NSTextView)?.hasMarkedText() != true, let key = Self.key(event), onKey(key) { return }
        super.sendEvent(event)
    }

    private static func key(_ event: NSEvent) -> Key? {
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return nil }
        switch Int(event.keyCode) {
        case kVK_Tab: return event.modifierFlags.contains(.shift) ? .previous : .next
        case kVK_Return, kVK_ANSI_KeypadEnter: return .confirm
        case kVK_Escape: return .cancel
        default: return nil
        }
    }
    override var canBecomeMain: Bool { false }
    /// It stays where it is put, over the menu bar, instead of being pushed under it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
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

///
/// The window of the notes and the settings can be light: there the same sheet is turned over, near-black ink on the warm off-white. The
/// island, its cards and the welcome are always dark, and say so on their windows.
enum Style {
    /// Text and symbols on paper.
    static let ink = tone(.white, NSColor(srgbRed: 0.09, green: 0.085, blue: 0.075, alpha: 1))
    /// What is written on `light`.
    static let inverse = tone(.black, .white)
    static let dim = tone(NSColor(white: 1, alpha: 0.56), NSColor(srgbRed: 0.09, green: 0.085, blue: 0.075, alpha: 0.64))
    /// The ground: near-black, flat, with no rim.
    static let paper = Color(nsColor: ground)
    static let ground = dynamic(NSColor(white: 0.02, alpha: 1), NSColor(srgbRed: 0.98, green: 0.975, blue: 0.96, alpha: 1))
    /// The answer's fill in a card: a warm off-white, softer than paper white on near-black. On light paper, the ink.
    static let light = tone(NSColor(srgbRed: 0.93, green: 0.92, blue: 0.89, alpha: 1), NSColor(srgbRed: 0.09, green: 0.085, blue: 0.075, alpha: 1))
    /// The light on the row that is chosen.
    static let chosen = tone(NSColor(srgbRed: 0.93, green: 0.92, blue: 0.89, alpha: 0.17), NSColor(srgbRed: 0.35, green: 0.29, blue: 0.12, alpha: 0.13))
    /// Over the page, solid: a row in the hand, a label at the pointer, an arrow on a picture.
    static let raised = tone(NSColor(white: 0.15, alpha: 1), .white)
    static let record = tone(NSColor(srgbRed: 1, green: 0.27, blue: 0.23, alpha: 1), NSColor(srgbRed: 0.86, green: 0.15, blue: 0.11, alpha: 1))
    /// A switch that is on, and only that: a fresh green, bright on paper.
    static let on = tone(NSColor(srgbRed: 0.24, green: 0.86, blue: 0.55, alpha: 1), NSColor(srgbRed: 0.04, green: 0.5, blue: 0.28, alpha: 1))

    static func tone(_ dark: NSColor, _ light: NSColor) -> Color { Color(nsColor: dynamic(dark, light)) }

    static func dynamic(_ dark: NSColor, _ light: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }

    /// The capsule's change of shape: quick, settling without a bounce.
    static let shape = Animation.spring(response: 0.3, dampingFraction: 0.86)
    static let fade = Animation.easeOut(duration: 0.15)
    /// From one half of the open island to the other: quicker than the shape, with a touch of give.
    static let slide = Animation.spring(response: 0.26, dampingFraction: 0.8)
}

/// Content comes in out of a slight blur, as if focused, and leaves the same way.
struct Focus: ViewModifier {
    let away: Bool
    func body(content: Content) -> some View {
        content
            .opacity(away ? 0 : 1)
            .blur(radius: away ? 5 : 0)
            .scaleEffect(away ? 0.94 : 1)
    }
}

extension AnyTransition {
    static func focus(_ reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .modifier(active: Focus(away: true), identity: Focus(away: false))
    }
}

// MARK: The views

private struct PillView: View {
    /// Room around the island in the panel, for its shadow.
    static let margin: CGFloat = 14
    /// Between the island and the line under it.
    static let gap: CGFloat = 8
    /// Room around a card or a line under the island, for its shadow to fade out in before the panel's edge.
    static let room: CGFloat = 40

    /// The most room the card of a mode takes; nil for a mode without one.
    static func cardSize(_ mode: Overlay.Mode) -> CGSize? {
        switch mode {
        case .offer: Offer.size
        case .naming(let count): NamingCard.size(count)
        default: nil
        }
    }

    let model: Overlay.Model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The light behind the button under the pointer: one, that slides from button to button.
    @Namespace private var lit

    var body: some View {
        VStack(spacing: Self.gap) {
            island
            line
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? Style.fade : Style.shape, value: model.mode)
        .animation(reduceMotion ? Style.fade : Style.shape, value: model.hovering)
        .animation(reduceMotion ? Style.fade : Style.shape, value: model.progress != nil)
        .animation(Style.fade, value: model.banner)
        .animation(reduceMotion ? Style.fade : Style.slide, value: model.overNote)
    }

    // The line under the island: a banner, or the hint of the open idle island.
    @ViewBuilder private var line: some View {
        if case .offer(let title) = model.mode {
            Offer(
                title: title, line: model.offerLine, mark: model.offerMark, deadline: model.offerDeadline,
                duration: model.offerDuration, frozen: model.offerFrozen, slides: model.offerSlides,
                toggleSlides: model.onToggleSlides, take: model.onTakeNotes, decline: model.onDecline
            )
            .transition(reduceMotion ? .opacity : .scale(scale: 0.94, anchor: .top).combined(with: .opacity))
        } else if case .naming = model.mode {
            NamingCard(model: model)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.94, anchor: .top).combined(with: .opacity))
        } else if let banner = model.banner {
            BannerView(banner: banner, onAction: model.onBannerAction, onSecondary: model.onBannerSecondary, onClose: model.onBannerClose)
                .id(banner.id)
                .transition(.focus(reduceMotion))
        } else if case .idle = model.mode, model.hovering {
            // In a notch, flush with the end of the island the pointer is on, hanging from its wing; on a small island without
            // one, centred under the button.
            let outline = Overlay.outline(wings, notch: model.notch)
            let side: CGFloat = model.overNote ? 1 : -1
            HoverHint(
                overNote: model.overNote, hint: model.hint, hintKey: model.hintKey
            )
            .id(reduceMotion ? model.overNote : false)
            .offset(x: model.notch == nil ? side * (IconButton.width + 2) / 2 : 0)
            .frame(
                width: outline.size.width - 2 * Metrics.flare,
                alignment: model.notch == nil ? .center : model.overNote ? .trailing : .leading
            )
            .transition(.focus(reduceMotion))
        }
    }

    private var wings: Overlay.Wings? {
        Overlay.wings(model.mode, hovering: model.hovering, progress: model.progress, notch: model.notch)
    }

    private var island: some View {
        let outline = Overlay.outline(wings, notch: model.notch)
        let shape = IslandShape(flare: outline.flare, radius: outline.radius)
        let open = wings != nil
        return ZStack {
            shape.fill(Color.black)
            content
        }
        .frame(width: outline.size.width, height: outline.size.height)
        .clipShape(shape)
        .shadow(color: .black.opacity(open ? 0.3 : 0), radius: 6, y: 2)
    }

    private enum Face: Hashable { case rest, buttons, progress, voice, done }

    private var face: Face {
        switch model.mode {
        case .idle: model.hovering ? .buttons : wings != nil ? .progress : .rest
        case .listening, .writing: .voice
        case .done: .done
        case .offer, .naming: .rest
        }
    }

    @ViewBuilder private var content: some View {
        Group {
            if let wings {
                Sides(wings: wings, notch: model.notch) {
                    left
                } right: {
                    right
                }
            } else if model.notch == nil {
                RestingBar(progress: model.progress)
            } else {
                Color.clear.accessibilityLabel(String(localized: "Undertone, ready"))
            }
        }
        .id(face)
        .transition(.focus(reduceMotion))
    }

    /// Left of the camera: what is happening, or the way out of it.
    @ViewBuilder private var left: some View {
        switch model.mode {
        case .idle:
            IconButton(
                symbol: "mic.fill", label: String(localized: "Start dictation"), hint: String(localized: "Hold \(Shortcuts.shared.text(.dictate)) to dictate, or click for hands-free"),
                highlighted: !model.overNote, tint: .white, lit: lit, action: model.onMicrophone
            )
        case .listening(let handsFree, let note, _):
            if note {
                RecordDot()
            } else if handsFree {
                RoundButton(symbol: "xmark", label: "Cancel", filled: false, action: model.onCancel)
            } else {
                Glyph(symbol: "mic.fill", dim: false)
            }
        case .writing:
            Glyph(symbol: "mic.fill", dim: true)
        case .done:
            Glyph(symbol: "checkmark", dim: false)
        case .offer, .naming:
            EmptyView()
        }
    }

    /// Right of the camera: the voice, the time, the answer.
    @ViewBuilder private var right: some View {
        switch model.mode {
        case .idle:
            if model.hovering {
                IconButton(
                    symbol: "record.circle", label: String(localized: "Start Notetaker"), hint: Shortcuts.shared.text(.note),
                    highlighted: model.overNote, round: true, tint: .white, lit: lit, action: model.onNote
                )
            } else {
                ProgressLine(progress: model.progress ?? 0)
            }
        case .listening(let handsFree, let note, let since):
            if note {
                // A note: for how long, and how to end it. Its words are in the note window; the microphone's bars would show
                // only one side of a call.
                HStack(spacing: Metrics.gap) {
                    Elapsed(since: since)
                    RoundButton(symbol: "checkmark", label: String(localized: "End the note"), filled: true, action: model.onFinish)
                }
            } else {
                HStack(spacing: Metrics.gap) {
                    bars(reading: false)
                    if handsFree {
                        RoundButton(symbol: "checkmark", label: "Finish", filled: true, action: model.onFinish)
                    }
                }
            }
        case .writing:
            bars(reading: true)
        case .done(let words, let seconds):
            Done(words: words, seconds: seconds)
        case .offer, .naming:
            EmptyView()
        }
    }

    private func bars(reading: Bool) -> some View {
        VoiceBars(
            levels: model.levels, lastSlot: model.lastSlot, readingSince: model.readingSince, liveSince: model.liveSince,
            reading: reading, live: reading || model.live
        )
    }
}

/// The island's two sides. In a notch, one at each outer end with the camera between; without one, side by side.
private struct Sides<Left: View, Right: View>: View {
    let wings: Overlay.Wings
    let notch: CGSize?
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right

    var body: some View {
        HStack(spacing: 0) {
            if wings.left > 0 {
                left.frame(width: wings.left)
            }
            if notch != nil {
                Spacer(minLength: 0)
            } else if wings.left > 0 {
                Spacer(minLength: wings.spacing)
            }
            right.frame(width: wings.right, alignment: .trailing)
        }
        .padding(.horizontal, wings.inset + Metrics.flare)
    }
}

/// The island: flat on top where it meets the screen's edge, flaring into it at the two top corners as the notch does, round
/// below.
private struct IslandShape: Shape {
    var flare: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(flare, radius) }
        set { (flare, radius) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        let flare = min(flare, rect.width / 4, rect.height / 2)
        let left = rect.minX + flare, right = rect.maxX - flare
        let radius = max(0, min(radius, (right - left) / 2, rect.height - flare))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        if flare > 0 {
            path.addArc(
                tangent1End: CGPoint(x: left, y: rect.minY), tangent2End: CGPoint(x: left, y: rect.minY + flare), radius: flare
            )
        }
        path.addArc(tangent1End: CGPoint(x: left, y: rect.maxY), tangent2End: CGPoint(x: right, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: right, y: rect.maxY), tangent2End: CGPoint(x: right, y: rect.minY), radius: radius)
        if flare > 0 {
            path.addArc(
                tangent1End: CGPoint(x: right, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: flare
            )
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// A small white symbol on the island's left: the microphone listening, the check of a dictation written.
private struct Glyph: View {
    let symbol: String
    let dim: Bool

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white.opacity(dim ? 0.4 : 0.9))
            .accessibilityHidden(true)
    }
}

/// The model's download, on the island's right while it lasts.
private struct ProgressLine: View {
    let progress: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18))
                Capsule()
                    .fill(.white.opacity(0.85))
                    .frame(width: max(geometry.size.height, geometry.size.width * min(max(progress, 0), 1)))
                    .animation(.easeOut(duration: 0.3), value: progress)
            }
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Preparing the speech model, \(Int(progress * 100)) percent"))
    }
}

/// The island's measures. Every width is the sum of what it holds, so no space is left over to spread unevenly.
///
/// - `inset`: a round button's distance from the island's edge: (32 - 20) / 2, so it sits centred in the island's height.
/// - `gap`: between any two things in the island.
/// - `clearance`: between a wing and the camera, in a notch.
enum Metrics {
    static let height: CGFloat = 32
    static let button: CGFloat = 20
    static let inset: CGFloat = (height - button) / 2
    static let gap: CGFloat = 10
    static let clearance: CGFloat = 10
    static let flare: CGFloat = 6
    static let radius: CGFloat = 12
    static let elapsed: CGFloat = 40  // "1:02:05" at 11.5 pt: a meeting runs past an hour
    /// The bars' length: the same in every state, so the voice does not stretch when ✓ comes in.
    static let tone: CGFloat = 24 * 2 + 23 * 2  // Overlay.Model.bars bars, 2 wide, 2 apart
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
        .accessibilityLabel(progress.map { String(localized: "Preparing the speech model, \(Int($0 * 100)) percent") } ?? String(localized: "Undertone, ready"))
    }
}

/// The voice, drawn in one pass: a row of bars that slides left as the voice comes in at the right, the oldest fading out.
///
/// - Waiting (the microphone not yet live): flat, dim dots that only breathe in light. Height is the voice; until there is one,
///   nothing grows. When the microphone comes alive the dots light up from the middle out, in a quarter of a second: speak.
/// - Listening: each bar is a tenth of a second of voice. The row moves on the clock, at an even 40 pt a second, every frame:
///   a bar comes in at the right a moment after its tenth of a second is over, so it is whole when it shows.
/// - Reading: the row stops where it was, the bars sink back to dots, and a light runs across them.
private struct VoiceBars: View {
    let levels: [Float]
    /// The newest level's slot.
    let lastSlot: Int
    let readingSince: Date
    let liveSince: Date
    let reading: Bool
    let live: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let width: CGFloat = 2
    private static let pitch: CGFloat = 4
    private static let dot: CGFloat = 2
    private static let tallest: CGFloat = 18
    /// How far behind the clock the row runs, in slots: a buffer late by up to half a slot is still drawn before it shows.
    private static let delay = 1.5

    var body: some View {
        TimelineView(.animation(paused: reduceMotion && live && !reading)) { context in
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

    private func level(_ slot: Int) -> Float {
        let index = levels.count - 1 - (lastSlot - slot)
        return levels.indices.contains(index) ? levels[index] : 0
    }

    private func draw(in canvas: inout GraphicsContext, size: CGSize, at date: Date) {
        let count = Overlay.Model.bars
        let t = date.timeIntervalSinceReferenceDate
        let step = Overlay.Model.step
        // The slot at the row's right end: still while waiting, the clock while listening, held where it was while reading.
        let end: Double
        if !live {
            end = 0
        } else if reading {
            end = (ProcessInfo.processInfo.systemUptime - max(0, date.timeIntervalSince(readingSince))) / step - Self.delay
        } else if reduceMotion {
            end = Double(lastSlot)
        } else {
            end = ProcessInfo.processInfo.systemUptime / step - Self.delay
        }
        // Reading: the bars sink over 0.3 s, eased out.
        var sink: Double = 0
        if reading {
            let p = min(1, date.timeIntervalSince(readingSince) / 0.3)
            sink = reduceMotion ? 1 : 1 - pow(1 - p, 3)
        }
        let span = Double(size.width - Self.width)
        for slot in (Int(end.rounded(.down)) - count)...(Int(end.rounded(.up)) + 1) {
            let left = (Double(count - 1) - (end - Double(slot))) * Self.pitch
            guard left > -Self.width, left < size.width else { continue }
            let x = min(max(left / span, 0), 1)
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
                let voice = Self.dot + (Self.tallest - Self.dot) * CGFloat(pow(Double(min(max(level(slot), 0), 1)), 0.8))
                height = voice + (Self.dot - voice) * CGFloat(sink)
                if reading, !reduceMotion {
                    // A light running left to right once every 0.9 s, after the bars have sunk.
                    let light = -0.25 + 1.5 * t.truncatingRemainder(dividingBy: 0.9) / 0.9
                    opacity = 1 - sink * (0.62 - 0.62 * max(0, 1 - abs(x - light) / 0.2))
                } else if reading {
                    opacity = 0.45
                }
            }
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
        .accessibilityLabel(String(localized: "Recording a note"))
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
    /// The card waits for an answer, however long: ✕ has no ring.
    var waits = false
    /// Whether there is an answer beside ✕: without one the card ends under its sentence.
    var answered = true
    /// A control at the start of the answers' row, apart from them: the offer's Slides switch.
    var accessory: AnyView?
    /// Between the sentence and the answers: the fields of the naming card.
    var fields: AnyView?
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
                CloseRing(deadline: deadline, duration: duration, frozen: frozen, bare: waits, action: close)
            }
            .frame(height: 28)
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .padding(.trailing, 24)
            fields
            if answered {
                HStack(spacing: 8) {
                    accessory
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

/// ✕ in a ring; the ring is the time left before what it closes goes by itself. The one sign of time running out in Undertone:
/// 28 in a card, 22 in a line.
private struct CloseRing: View {
    let deadline: Date?
    let duration: TimeInterval
    let frozen: Double?
    var size: CGFloat = 28
    /// Without the ring: nothing runs out.
    var bare = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(.white.opacity(bare ? 0 : 0.22), lineWidth: 1.5)
                if let deadline, duration > 0, !bare {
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
                    .font(.system(size: size * 0.36, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .animation(Style.fade, value: bare)
        }
        .buttonStyle(PillPress())
        .accessibilityLabel(String(localized: "Dismiss"))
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

/// The voices a dictation had and Undertone does not know: what each said and a field for its name. Clicked into, or with ⌥N, it
/// is all keyboard: Tab goes round the fields, Return saves the names written, Esc is ✕. Names left empty are not saved.
private struct NamingCard: View {
    let model: Overlay.Model
    @FocusState private var field: Int?

    /// More voices than this are named from the menu.
    static let most = 4
    private static let row: CGFloat = 12 + 16 + 5 + 30

    static func size(_ count: Int) -> CGSize {
        CGSize(width: Card<EmptyView, EmptyView>.width, height: Card<EmptyView, EmptyView>.height + CGFloat(count) * row)
    }

    static func title(_ voices: ArraySlice<Overlay.NewVoice>) -> String {
        let count = voices.count
        // Every name proposed: only a yes is asked.
        if voices.allSatisfy({ !$0.guess.isEmpty }) {
            return count == 1 ? String(localized: "Is this \(voices.first?.guess ?? "")?") : String(localized: "Are these the right names?")
        }
        return count == 1 ? String(localized: "New voice. Who is it?") : String(localized: "\(count) new voices. Who are they?")
    }

    var body: some View {
        Card(
            title: model.namingTitle, detail: String(localized: "Only a voiceprint stays, on this Mac. Ask the person first."),
            deadline: model.offerDeadline, duration: model.offerDuration, frozen: model.offerFrozen,
            waits: model.writingNames, fields: AnyView(fields), close: model.onDecline
        ) {
            Image(systemName: "waveform").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 17, height: 17)
                .accessibilityHidden(true)
        } actions: {
            Button(action: model.onSaveNames) {
                HStack(spacing: 6) {
                    Text("Save")
                    Text(verbatim: "↩").fontWeight(.heavy).foregroundStyle(.black.opacity(0.55))
                }
                .modifier(CardButton())
            }
            .buttonStyle(PillPress())
            .opacity(model.named ? 1 : 0.4)
            .disabled(!model.named)
            .animation(Style.fade, value: model.named)
            .accessibilityLabel(String(localized: "Save"))
        }
        .onChange(of: field) { _, now in if model.naming != now { model.naming = now } }
        .onChange(of: model.naming) { _, now in if field != now { field = now } }
    }

    /// By the voice, not by its place in the list, so a field on its way out never reads past a shorter list.
    private func name(of id: Int) -> Binding<String> {
        Binding {
            model.newVoices.first { $0.id == id }?.name ?? ""
        } set: { name in
            if let index = model.newVoices.firstIndex(where: { $0.id == id }) { model.newVoices[index].name = name }
        }
    }

    private var fields: some View {
        ForEach(model.newVoices) { voice in
            VStack(alignment: .leading, spacing: 5) {
                (Text("Voice \(voice.id)").fontWeight(.semibold) + Text(verbatim: "  “\(voice.words)”"))
                    .font(.system(size: 12))
                    .foregroundStyle(Style.dim)
                    .lineLimit(1)
                    .frame(height: 16)
                NameField(
                    name: name(of: voice.id), active: model.naming == voice.id,
                    // The way in without the mouse, on the first field until the card has the keyboard.
                    key: model.writingNames || voice.id != model.newVoices.first?.id ? nil : Shortcuts.shared.text(.name)
                )
                .focused($field, equals: voice.id)
                .accessibilityLabel(String(localized: "Name of voice \(voice.id)"))
            }
            .padding(.top, 12)
            .padding(.trailing, 4)
        }
    }
}

/// A field in a card: `lit` at rest, a little brighter under the pointer, and off-white with dark text while it has the keyboard,
/// so where the typing goes is plain. The whole of it takes the click, not only the line of text.
struct NameField: View {
    @Binding var name: String
    let active: Bool
    let key: String?
    /// In Settings, beside controls 32 tall.
    var large = false
    /// Only the name, centred, until it is pointed at.
    var quiet = false
    @State private var hovering = false
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    /// While it has the keyboard the field is the other way round from the page: said in plain colours, since its own scheme is turned.
    private var dark: Bool { active == (scheme == .dark) }

    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: $name)
                .textFieldStyle(.plain)
                .multilineTextAlignment(quiet ? .center : .leading)
                // Its own placeholder: the system's is too dark to read on paper, whatever colour it is given.
                .background(alignment: .leading) {
                    if name.isEmpty {
                        Text("Name").foregroundStyle((dark ? Color.black : .white).opacity(0.6)).accessibilityHidden(true)
                    }
                }
                .foregroundStyle(dark ? .black : .white)
                .tint(dark ? .black : .white)
                .focused($focused)
                // The system's selection for dark text on light, or for the reverse.
                .environment(\.colorScheme, dark ? .light : .dark)
            if let key {
                Text(verbatim: key).fontWeight(.heavy).foregroundStyle(Style.dim).accessibilityHidden(true)
            }
        }
        .font(.system(size: large ? 14 : 13, weight: quiet ? .medium : .regular))
        .padding(.horizontal, large ? 12 : 10)
        .frame(height: quiet ? 28 : large ? 32 : 30)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(active ? Style.light : Style.ink.opacity(quiet ? (hovering ? 0.13 : 0) : hovering ? 0.2 : 0.13))
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture { focused = true }
        .onHover { hovering = $0 }
        .pointerStyleText()
        .animation(Style.fade, value: active)
        .animation(Style.fade, value: hovering)
        .onChange(of: active, initial: true) { _, now in if now { Self.markSelection(onLight: scheme == .dark) } }
    }

    /// The system's selection is nearly white, lost on the off-white of a field being edited: here it is a darker shade of the
    /// field, under words that stay black, since macOS puts its own grey there while the window is not in front. SwiftUI has no
    /// word for it, so it is told to the text view that does the editing.
    private static func markSelection(onLight: Bool) {
        DispatchQueue.main.async {
            for window in NSApp.windows {
                guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else { continue }
                editor.selectedTextAttributes = onLight
                    ? [.backgroundColor: NSColor(red: 0.66, green: 0.63, blue: 0.55, alpha: 1), .foregroundColor: NSColor.black]
                    : [.backgroundColor: NSColor(red: 0.45, green: 0.43, blue: 0.38, alpha: 1), .foregroundColor: NSColor.white]
            }
        }
    }
}

private extension View {
    /// The I-beam over the whole field, where the system can say it (macOS 15).
    @ViewBuilder func pointerStyleText() -> some View {
        if #available(macOS 15, *) { pointerStyle(.horizontalText) } else { self }
    }
}

/// The offer to take notes of a call: the app's icon and what was seen, the question, one answer. ✕ is "not now".
private struct Offer: View {
    let title: String
    let line: String
    let mark: String?
    let deadline: Date?
    let duration: TimeInterval
    let frozen: Double?
    let slides: Bool?
    let toggleSlides: () -> Void
    let take: () -> Void
    let decline: () -> Void

    static var size: CGSize { CGSize(width: Card<EmptyView, EmptyView>.width, height: Card<EmptyView, EmptyView>.height) }

    /// The Slides switch under the question, when the call has screens to keep.
    private var switches: AnyView? {
        slides.map { on in
            AnyView(CardSwitch(on: on, word: String(localized: "Slides"), help: String(localized: "Keep what is shared on screen in the note"),
                               hint: String(localized: "Keeps what is shared on screen in the note"), action: toggleSlides) { SlidesMark(on: $0) }
                // Flush with the card's text: the light reaches into the margin, the word does not.
                .padding(.leading, -8))
        }
    }

    var body: some View {
        Card(
            title: title, detail: line, deadline: deadline, duration: duration, frozen: frozen,
            accessory: switches, close: decline
        ) {
            Group {
                if let mark, let shape = CallMark(mark) {
                    shape.fill(.white)
                } else {
                    Image(systemName: "video.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                }
            }
            .frame(width: 17, height: 17)
            .accessibilityHidden(true)
        } actions: {
            Button(action: take) {
                HStack(spacing: 6) {
                    Text("Take notes")
                    Text(verbatim: Shortcuts.shared.text(.note)).fontWeight(.heavy).foregroundStyle(.black.opacity(0.55))
                }
                .modifier(CardButton())
            }
            .buttonStyle(PillPress())
            .accessibilityLabel(String(localized: "Take notes, \(Shortcuts.shared.text(.note))"))
        }
    }
}

private struct Done: View {
    let words: Int
    let seconds: Double

    static let spacing: CGFloat = 6

    static func count(_ words: Int) -> String { String(localized: "\(words) words") }
    static func time(_ seconds: Double) -> String { String(format: String(localized: "%.1f s"), max(seconds, 0.1)) }

    /// The text's width: its measured words and the spacing between them. The check is on the island's other side.
    @MainActor static func width(words: Int, seconds: Double) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let text = [count(words), "·", time(seconds)]
            .map { ($0 as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }
            .reduce(0, +)
        return (text + 2 * spacing).rounded(.up)
    }

    var body: some View {
        HStack(spacing: Self.spacing) {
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
    var onSecondary: () -> Void = {}
    var onClose: () -> Void = {}

    /// The widest a line gets.
    static let widest: CGFloat = 512

    /// The height it takes under the island, for the panel.
    static func height(_ banner: Overlay.Banner) -> CGFloat {
        banner.detail != nil ? Card<EmptyView, EmptyView>.height : banner.action == nil ? 28 : 36
    }

    var body: some View {
        if let detail = banner.detail {
            Card(
                title: banner.text, detail: detail, deadline: banner.ends, duration: banner.seconds,
                answered: banner.action != nil, close: onClose
            ) {
                if banner.recording {
                    RecordDot().frame(width: 14, height: 14)
                } else {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Style.record)
                }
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
            if banner.recording { RecordDot().padding(.trailing, 4) }
            Text(banner.text).font(.system(size: banner.action == nil ? 12 : 13, weight: .medium))
            if let key = banner.key {
                Text(key).font(.system(size: 12, weight: .heavy))
            }
            if let secondary = banner.secondary {
                QuietAnswer(title: secondary, action: onSecondary)
                    .padding(.leading, 6)
            }
            if let action = banner.action {
                Button(action: onAction) {
                    Text(action)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Style.light))
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(PillPress())
                .padding(.leading, banner.secondary == nil ? 9 : 2)
                // Its time, as on a card: the ring around ✕.
                CloseRing(deadline: banner.ends, duration: banner.seconds, frozen: nil, size: 22, action: onClose)
                    .padding(.leading, 6)
            }
        }
        .foregroundStyle(.white)
        .lineLimit(1)
        .padding(.leading, banner.action == nil ? 10 : 14)
        .padding(.trailing, banner.action == nil ? 10 : 7)
        .frame(height: Self.height(banner))
        .background(shape.fill(Style.paper))
        .frame(maxWidth: Self.widest)
        .shadow(color: .black.opacity(0.4), radius: 12, y: 5)
    }
}

/// The quiet answer of a line, before its light one: a dim word, no box, the light under the pointer. For the answer that
/// closes a question for good ("Never"), there to be found, not to be pressed by mistake.
private struct QuietAnswer: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hovering ? Color.white : Style.dim)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(hovering ? 0.13 : 0)))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .animation(Style.fade, value: hovering)
        }
        .buttonStyle(PillPress())
        .onHover { hovering = $0 }
    }
}

/// A hairline that runs out as the action's time does.
private struct IconButton: View {
    static let width: CGFloat = 42
    let symbol: String
    let label: String
    let hint: String
    let highlighted: Bool
    var round = false
    /// The symbol's colour under the pointer.
    let tint: Color
    let lit: Namespace.ID
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(highlighted ? tint : .white.opacity(0.62))
                .frame(width: Self.width, height: 26)
                // The light under the pointer, that slides from button to button: wide behind the microphone, round behind the
                // Notetaker.
                .background {
                    if highlighted {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(.white.opacity(0.13))
                            .frame(width: round ? 26 : Self.width, height: 26)
                            .matchedGeometryEffect(id: "lit", in: lit)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PillPress())
        .accessibilityLabel(label)
        .accessibilityHint(hint)
    }
}

/// The line under the open idle island, under the half the pointer is on: what it does and the key that does it without the
/// pointer. Until the model is ready, the microphone's line says why it cannot dictate yet instead.
private struct HoverHint: View {
    /// The most room it takes, for the panel.
    static let widest: CGFloat = 320
    static let tallest: CGFloat = 28

    let overNote: Bool
    let hint: String
    let hintKey: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if overNote {
                line(String(localized: "Start Notetaker"), key: Shortcuts.shared.text(.note))
            } else {
                line(hintKey == nil ? hint : String(localized: "Dictate"), key: hintKey)
            }
        }
        .id(overNote)
        .transition(.focus(reduceMotion))
        .lineLimit(1)
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: Self.tallest)
        .frame(maxWidth: Self.widest)
        .fixedSize()
        .background(Capsule().fill(Style.paper))
        .shadow(color: .black.opacity(0.4), radius: 12, y: 5)
        .accessibilityHidden(true)
    }

    /// The action in the text's weight, its key in bold after it: a line to read, not a keyboard to look at.
    private func line(_ title: String, key: String?) -> some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 12))
            if let key { Text(key).font(.system(size: 12, weight: .bold)) }
        }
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

/// A row or a word to click, that stays as it is while the mouse is down: macOS's plain style fades it.
struct Steady: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// A button with a ground: a little lighter under the pointer, and nothing more while it is held down. It acts when it is let go.
struct PillPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Pressable(configuration: configuration)
    }

    private struct Pressable: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .brightness(hovering ? 0.06 : 0)
                .onHover { hovering = $0 }
        }
    }
}

/// A switch in a card, drawn like the island's own buttons: no box, the mark and the word dim when off and white when on, the
/// light under the pointer. The mark says the state too, and moves with it.
private struct CardSwitch<Mark: View>: View {
    let on: Bool
    let word: String
    let help: String
    let hint: String
    let action: () -> Void
    @ViewBuilder let mark: (Bool) -> Mark
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                mark(on)
                    .frame(width: 17, height: 13)
                    // On, the mark glows a little in its own green, as a lit indicator does.
                    .shadow(color: Style.on.opacity(on ? 0.7 : 0), radius: 5)
                Text(word)
                    .font(.system(size: 13, weight: .medium))
                    .fixedSize()
            }
            .foregroundStyle(on ? Style.on : Style.dim)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.white.opacity(hovering ? 0.13 : 0))
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .animation(reduceMotion ? Style.fade : Style.slide, value: on)
            .animation(Style.fade, value: hovering)
        }
        .buttonStyle(PillPress())
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(word)
        .accessibilityValue(on ? String(localized: "On") : String(localized: "Off"))
        .accessibilityHint(hint)
        .accessibilityAddTraits(.isToggle)
    }
}

/// A slide in four viewfinder corners, in the colour around it. Drawn, so it moves: off, the corners stand back and the slide
/// is faint; on, they close on it.
struct SlidesMark: View {
    let on: Bool

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                    .opacity(on ? 1 : 0.45)
                    .frame(width: size.width * 0.5, height: size.height * 0.42)
                Corners()
                    .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .scaleEffect(on ? 1 : 1.14)
            }
            .frame(width: size.width, height: size.height)
        }
        .accessibilityHidden(true)
    }

    private struct Corners: Shape {
        func path(in rect: CGRect) -> Path {
            let arm = min(rect.width, rect.height) * 0.3
            var path = Path()
            for (x, y, dx, dy) in [(rect.minX, rect.minY, 1.0, 1.0), (rect.maxX, rect.minY, -1.0, 1.0),
                                   (rect.minX, rect.maxY, 1.0, -1.0), (rect.maxX, rect.maxY, -1.0, -1.0)] {
                path.move(to: CGPoint(x: x, y: y + dy * arm))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x + dx * arm, y: y))
            }
            return path
        }
    }
}

/// The mark of the app a call is in, from `CallMarks`, scaled to the frame it is given: a vector, sharp on every screen.
struct CallMark: Shape {
    private let segments: [SVGPath.Segment]

    init?(_ name: String) {
        guard let segments = Self.parsed[name] else { return nil }
        self.segments = segments
    }

    private init(path: String) { segments = SVGPath.parse(path) ?? [] }

    /// Model Context Protocol's own mark, on the same grid and from the same place as the apps'.
    static let mcp = CallMark(path: CallMarks.mcp)

    /// Every mark read once, the first time one is drawn.
    private static let parsed: [String: [SVGPath.Segment]] = CallMarks.names.reduce(into: [:]) { marks, name in
        marks[name] = CallMarks.path(for: name).flatMap(SVGPath.parse)
    }

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / CallMarks.size
        let dx = rect.midX - CallMarks.size * scale / 2, dy = rect.midY - CallMarks.size * scale / 2
        func point(_ p: SVGPath.Point) -> CGPoint { CGPoint(x: dx + p.x * scale, y: dy + p.y * scale) }
        var path = Path()
        for segment in segments {
            switch segment {
            case .move(let p): path.move(to: point(p))
            case .line(let p): path.addLine(to: point(p))
            case .curve(let c1, let c2, let p): path.addCurve(to: point(p), control1: point(c1), control2: point(c2))
            case .close: path.closeSubpath()
            }
        }
        return path
    }
}
