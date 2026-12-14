import AppKit
import Carbon.HIToolbox
import FluidAudio
import OSLog
import UndertoneCore

/// The app. fn (or the pill's microphone) opens a dictation: the microphone records, and its end reads the speech with the model
/// and types the text into the field in focus. ⌥M (or the pill's Notetaker) opens a note: the same, but the text is kept as a note
/// and not typed. Every dictation is also kept in the history, so nothing said is lost when no field takes it.
@MainActor
final class Controller {
    enum ModelState: Equatable {
        case loading(String)
        case ready
        case failed(String)
    }

    /// An open recording: when it began, the app in front, and whether it is a note.
    private struct Session {
        var at: Date
        var app: String?
        var note: Bool
        /// Not held with fn: double-tapped, clicked, or a note. The pill then shows ✕ and ✓.
        var handsFree: Bool
    }

    private let log = Logger(subsystem: "Undertone", category: "app")
    private let engine = Engine()
    private let recorder = Recorder()
    private let overlay = Overlay()
    private var menu: StatusMenu?
    private var hotkey: Hotkey?
    private var noteShortcut: GlobalShortcut?
    private var gesture = HoldGesture()
    private var tick: DispatchWorkItem?
    private var session: Session?
    /// The next start is a note (⌥M or the Notetaker button), not a dictation.
    private var noteRequested = false
    /// The last cancelled recording, for Undo while its banner is up.
    private var cancelled: (samples: [Float], session: Session)?
    private var vocabularyModified: Date?
    /// The microphone of the open recording, for the line that says it heard nothing.
    private var microphone: String?
    private var writing = 0

    private(set) var history = History()
    private(set) var model: ModelState = .loading("Starting…") {
        didSet { updateHint() }
    }

    var stateLine: String {
        switch model {
        case .loading(let what): what
        case .failed(let why): "Model failed: \(why)"
        case .ready:
            if !Permissions.accessibility { "Needs Accessibility to hear fn" }
            else if session != nil { session?.note == true ? "Taking a note…" : "Listening…" }
            else if writing > 0 { "Writing…" }
            else { "Ready · Parakeet v3 on this Mac" }
        }
    }

    var showsPillWhenIdle: Bool {
        get { overlay.showsWhenIdle }
        set { overlay.showsWhenIdle = newValue }
    }

    var isTakingNote: Bool { session?.note == true }

    func start() {
        Paths.prepare()
        history = History.load(from: Paths.history)
        menu = StatusMenu(controller: self)

        overlay.model.onMicrophone = { [weak self] in self?.handle(.click) }
        overlay.model.onNote = { [weak self] in self?.toggleNote() }
        overlay.model.onFinish = { [weak self] in self?.handle(.click) }
        overlay.model.onCancel = { [weak self] in self?.handle(.escape) }
        updateHint()

        let hotkey = Hotkey { [weak self] event in self?.handle(event) }
        hotkey.install()
        self.hotkey = hotkey
        noteShortcut = GlobalShortcut(keyCode: kVK_ANSI_M, modifiers: optionKey) { [weak self] in self?.toggleNote() }
        if noteShortcut == nil { log.error("Option-M is taken by another app") }

        recorder.onLevel = { [weak self] level in
            DispatchQueue.main.async { self?.overlay.push(level: level) }
        }
        recorder.onLive = { [weak self] in
            DispatchQueue.main.async { self?.overlay.setLive() }
        }

        if Permissions.microphone == .notDetermined { askMicrophone() }
        if !Permissions.accessibility {
            Permissions.promptAccessibility()
            waitForAccessibility()
        }
        loadModel()
    }

    func askMicrophone() {
        if Permissions.microphone == .denied || Permissions.microphone == .restricted {
            Permissions.openMicrophoneSettings()
            return
        }
        Task { _ = await Permissions.requestMicrophone() }
    }

    /// ⌥M and the Notetaker button: start a note, or save the one that is open. Nothing while a dictation is open.
    func toggleNote() {
        if isTakingNote {
            handle(.click)
        } else if !gesture.isOpen {
            noteRequested = true
            handle(.click)
            noteRequested = false
        }
    }

    /// Development: `--preview <state>` holds the pill in one state, to look at it: idle, loading, hover, notehover, hold,
    /// handsfree, note, writing, done, cancelled, saved.
    func preview(_ state: String) {
        overlay.model.hovering = state == "hover" || state == "notehover"
        overlay.model.overNote = state == "notehover"
        let voice = (0..<Overlay.Model.bars).map { i in Float(0.15 + 0.75 * abs(sin(Double(i) * 0.55) * cos(Double(i) * 0.21))) }
        switch state {
        case "loading": overlay.setProgress(0.42); overlay.show(.idle)
        case "hold", "handsfree", "note":
            overlay.show(.listening(handsFree: state != "hold", note: state == "note", since: Date().addingTimeInterval(-74)))
            overlay.model.levels = voice
            if state == "hold" { overlay.banner("Using MacBook Pro Microphone", for: 600) }
        case "writing":
            overlay.show(.listening(handsFree: false, note: false, since: Date()))
            overlay.model.levels = voice
            overlay.show(.writing)
        case let done where done.hasPrefix("done"):
            overlay.show(.done(words: Int(done.dropFirst(5)) ?? 23, seconds: 0.18))
        case "cancelled": overlay.banner("Transcript cancelled", action: ("Undo", {}), closable: true, for: 600)
        case "saved": overlay.banner("Note saved", action: ("Copy", {}), closable: true, for: 600)
        default: overlay.show(.idle)
        }
    }

    // MARK: The model

    private func loadModel() {
        let (terms, modified) = Paths.readVocabulary()
        vocabularyModified = modified
        model = .loading("Loading the speech model…")
        // The controller lives as long as the app: strong captures are fine here.
        Task {
            do {
                overlay.setProgress(0)
                try await engine.load(vocabulary: terms) { progress in
                    let line = Self.describe(progress)
                    let fraction = progress.fractionCompleted
                    Task { @MainActor in
                        self.model = .loading(line)
                        self.overlay.setProgress(fraction)
                    }
                }
                overlay.setProgress(nil)
                model = .ready
            } catch {
                log.error("Model failed: \(error.localizedDescription, privacy: .public)")
                overlay.setProgress(nil)
                model = .failed(error.localizedDescription)
            }
        }
    }

    nonisolated private static func describe(_ progress: DownloadProgress) -> String {
        let percent = Int((progress.fractionCompleted * 100).rounded())
        switch progress.phase {
        case .listing: return "Finding the speech model…"
        case .downloading: return "Downloading the speech model · \(percent)%"
        case .compiling: return "Preparing the model for the Neural Engine (once, about a minute)…"
        }
    }

    private func reloadVocabularyIfChanged() async {
        let (terms, modified) = Paths.readVocabulary()
        guard modified != vocabularyModified else { return }
        vocabularyModified = modified
        await engine.setVocabulary(terms)
        log.info("Vocabulary reloaded: \(terms.count) terms")
    }

    /// What the microphone's hint on the open idle pill says.
    private func updateHint() {
        switch model {
        case .ready: overlay.setHint("Dictate", key: "fn")
        case .loading(let what): overlay.setHint(what, key: nil)
        case .failed: overlay.setHint("The speech model failed: see the menu", key: nil)
        }
    }

    // MARK: Accessibility

    /// Until Accessibility is granted the monitor hears nothing: look every two seconds, and install it again once it is.
    private func waitForAccessibility() {
        Task { [weak self] in
            while !Permissions.accessibility {
                try? await Task.sleep(for: .seconds(2))
            }
            self?.hotkey?.install()
            self?.log.info("Accessibility granted")
        }
    }

    // MARK: The gesture

    private func handle(_ event: HoldGesture.Event) {
        for action in gesture.handle(event) { perform(action) }
        // A double tap turns a held dictation hands-free: ✕ and ✓ come in.
        if gesture.phase == .handsFree, let open = session, !open.handsFree {
            session?.handsFree = true
            overlay.show(.listening(handsFree: true, note: open.note, since: open.at))
        }
        if case .tapped = gesture.phase { scheduleTick() }
    }

    private func scheduleTick() {
        tick?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.handle(.tick(ProcessInfo.processInfo.systemUptime))
        }
        tick = work
        DispatchQueue.main.asyncAfter(deadline: .now() + gesture.doubleTapWindow + 0.05, execute: work)
    }

    private func perform(_ action: HoldGesture.Action) {
        switch action {
        case .start: open()
        case .cancel: drop()
        case .finish: finish()
        }
    }

    private func open() {
        switch model {
        case .loading(let what):
            gesture.reset()
            overlay.banner(what)
            return
        case .failed(let why):
            gesture.reset()
            overlay.banner("The speech model failed: \(why)")
            return
        case .ready:
            break
        }
        guard Permissions.microphone == .authorized else {
            gesture.reset()
            overlay.banner("Undertone needs the Microphone: allow it from the menu bar.")
            askMicrophone()
            return
        }
        // The pill opens on the press itself; the microphone comes up behind it (an iPhone can take a second), and the pill's bars
        // come alive with its first sound.
        let microphone = Microphones.current()
        let note = noteRequested
        let handsFree = note || gesture.phase == .handsFree
        let now = Date()
        session = Session(at: now, app: NSWorkspace.shared.frontmostApplication?.localizedName, note: note, handsFree: handsFree)
        overlay.show(.listening(handsFree: handsFree, note: note, since: now))
        recorder.start(device: microphone?.id) { [weak self] error in
            guard let self, self.session?.at == now else { return }
            self.session = nil
            self.gesture.reset()
            self.menu?.setIcon(recording: false)
            self.overlay.hide()
            self.overlay.banner(error.localizedDescription)
        }
        self.microphone = microphone?.name
        if let microphone {
            overlay.banner(note ? "Notetaker · \(microphone.name)" : "Using \(microphone.name)", for: 2)
        } else {
            overlay.dismissBanner()
        }
        menu?.setIcon(recording: true)
    }

    /// Esc, ✕, a lone tap, fn with another key. A recording worth keeping can be brought back with Undo while its banner is up.
    private func drop() {
        menu?.setIcon(recording: false)
        overlay.hide()
        let session = self.session
        self.session = nil
        recorder.stop { [weak self] samples in
            guard let self, let session else { return }
            self.dropped(samples, session)
        }
    }

    private func dropped(_ samples: [Float], _ session: Session) {
        guard Self.worthReading(samples) else {
            overlay.dismissBanner()
            return
        }
        cancelled = (samples, session)
        overlay.banner(
            session.note ? "Note cancelled" : "Transcript cancelled",
            action: ("Undo", { [weak self] in self?.undoCancel() }),
            closable: true,
            for: 5
        )
    }

    private func undoCancel() {
        guard let cancelled else { return }
        self.cancelled = nil
        write(cancelled.samples, cancelled.session)
    }

    private func finish() {
        menu?.setIcon(recording: false)
        let session = self.session
        self.session = nil
        recorder.stop { [weak self] samples in
            guard let self else { return }
            guard let session else { self.overlay.hide(); return }
            self.finished(samples, session)
        }
    }

    private func finished(_ samples: [Float], _ session: Session) {
        guard Insertion.isLongEnough(sampleCount: samples.count, sampleRate: Engine.sampleRate) else {
            overlay.hide()
            overlay.dismissBanner()
            return
        }
        guard !Level.isSilent(samples) else {
            // A recording of nothing but silence: the microphone is off or the wrong one (a closed lid, a muted headset).
            overlay.hide()
            overlay.banner("No sound from \(microphone ?? "the microphone"): choose another in the menu bar.", for: 5)
            return
        }
        write(samples, session)
    }

    private static func worthReading(_ samples: [Float]) -> Bool {
        Insertion.isLongEnough(sampleCount: samples.count, sampleRate: Engine.sampleRate) && !Level.isSilent(samples)
    }

    /// Reads the recording and types the text, or keeps it as a note.
    private func write(_ samples: [Float], _ session: Session) {
        overlay.dismissBanner()
        overlay.show(.writing)
        writing += 1
        let seconds = Double(samples.count) / Engine.sampleRate
        Task {
            defer {
                writing -= 1
                if self.session == nil, writing == 0, overlay.model.mode == .writing { overlay.hide() }
            }
            do {
                await reloadVocabularyIfChanged()
                let (transcript, took) = try await engine.transcribe(samples)
                guard let text = Insertion.text(from: transcript) else {
                    overlay.banner("Nothing heard.", for: 1.5)
                    return
                }
                let words = text.split(whereSeparator: \.isWhitespace).count
                if session.note {
                    if Notes.save(text, at: session.at) == nil { log.error("Note not written to the Notes folder") }
                    overlay.showDone(words: words, seconds: took)
                    overlay.banner("Note saved", action: ("Copy", { Inserter.copy(text) }), closable: true, for: 4)
                } else {
                    Inserter.insert(text)
                    if self.session == nil { overlay.showDone(words: words, seconds: took) }
                }
                history.add(Dictation(
                    date: session.at, text: text, seconds: seconds, app: session.app, isNote: session.note ? true : nil
                ))
                do { try history.save(to: Paths.history) } catch {
                    log.error("History not saved: \(error.localizedDescription, privacy: .public)")
                }
            } catch {
                overlay.banner("Could not write it down: \(error.localizedDescription)")
            }
        }
    }
}

/// The Notetaker's notes: one Markdown file each, in ~/Library/Application Support/Undertone/Notes.
enum Notes {
    static let folder = Paths.folder.appendingPathComponent("Notes", isDirectory: true)

    private static let fileName: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f
    }()

    /// Writes the note and returns its file, or nil when it cannot be written.
    static func save(_ text: String, at date: Date) -> URL? {
        let url = folder.appendingPathComponent("\(fileName.string(from: date)).md")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try (text + "\n").write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
