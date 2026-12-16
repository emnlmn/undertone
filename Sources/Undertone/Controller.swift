import AppKit
import Carbon.HIToolbox
import FluidAudio
import OSLog
import UndertoneCore

/// The app. fn (or the pill's microphone) opens a dictation: the microphone records, and its end reads the speech with the model
/// and types the text into the field in focus. ⌥M (or the pill's Notetaker) opens a note: the microphone and the Mac's sound, read
/// as they are spoken into a window and written to the Notes folder (see Notetaker). Every dictation is also kept in the history, so nothing said is lost when no field takes it.
@MainActor
final class Controller {
    enum ModelState: Equatable {
        case loading(String)
        case ready
        case failed(String)
    }

    /// An open dictation: when it began and the app in front.
    private struct Session {
        var at: Date
        var app: String?
        /// Not held with fn: double-tapped or clicked. The pill then shows ✕ and ✓.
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
    private lazy var notetaker = Notetaker(engine: engine)
    private let noteWindow = NoteWindow()
    /// What the welcome shows: the speech model's state, the two permissions, the last dictation.
    let setup = Setup()
    private lazy var welcome = Onboarding(setup: setup)
    /// The CallWatch, on macOS 14.2 and later.
    private var callWatch: AnyObject?
    /// The call the open note was taken from, by its app's bundle identifier: when its microphone goes off, the note ends.
    private var noteCall: String?
    /// ✕ on the offer, in a row, by app: at the second the pill asks whether to stop offering for that app.
    private var declines: [String: Int] = [:]
    /// The last cancelled recording, for Undo while its banner is up.
    private var cancelled: (samples: [Float], session: Session)?
    private var vocabularyModified: Date?
    /// The microphone of the open recording, for the line that says it heard nothing.
    private var microphone: String?
    private var writing = 0

    private(set) var history = History()
    private(set) var model: ModelState = .loading(String(localized: "Starting…")) {
        didSet { updateHint() }
    }

    /// What keeps Undertone from working, for the top of the menu; nil when nothing does.
    var problem: String? {
        switch model {
        case .loading(let what): what
        case .failed(let why): String(localized: "The speech model failed: \(why)")
        case .ready: nil
        }
    }

    var showsPillWhenIdle: Bool {
        get { overlay.showsWhenIdle }
        set { overlay.showsWhenIdle = newValue }
    }

    var isTakingNote: Bool { notetaker.isRunning }

    func start() {
        Paths.prepare()
        history = History.load(from: Paths.history)
        menu = StatusMenu(controller: self)
        Smart.warmUp()
        Updates.shared.start()

        overlay.model.onMicrophone = { [weak self] in self?.handle(.click) }
        overlay.model.onNote = { [weak self] in self?.toggleNote(from: "the pill") }
        overlay.model.onFinish = { [weak self] in
            guard let self else { return }
            if self.notetaker.isRunning { self.stopNote() } else { self.handle(.click) }
        }
        overlay.model.onCancel = { [weak self] in self?.handle(.escape) }
        notetaker.onLevel = { [weak self] level in self?.overlay.push(level: level) }
        notetaker.onLive = { [weak self] in self?.overlay.setLive() }
        if #available(macOS 14.2, *) {
            let watch = CallWatch()
            watch.onCall = { [weak self] app in self?.offerNote(for: app) }
            watch.onEnd = { [weak self] app in self?.callEnded(app) }
            watch.start()
            callWatch = watch
        }
        updateHint()

        let hotkey = Hotkey { [weak self] event in self?.handle(event) }
        Hotkey.silenceFnKey()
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

        setup.retry = { [weak self] in self?.loadModel() }
        // The first time, the welcome asks for the two permissions, one at a time and with a reason; afterwards, the launch does.
        if Onboarding.isDone {
            if Permissions.microphone == .notDetermined { askMicrophone() }
            if !Permissions.accessibility { Permissions.promptAccessibility() }
        } else {
            welcome.show()
        }
        if !Permissions.accessibility { waitForAccessibility() }
        loadModel()
    }

    /// The welcome again, from the menu; or, with `--onboarding`, at one of its steps for a screenshot.
    func showWelcome(at step: Onboarding.Step = .welcome) {
        welcome.show(at: step)
    }

    func tourWelcome() {
        welcome.tour()
    }

    func askMicrophone() {
        if Permissions.microphone == .denied || Permissions.microphone == .restricted {
            Permissions.openMicrophoneSettings()
            return
        }
        Task { _ = await Permissions.requestMicrophone() }
    }

    /// ⌥M and the Notetaker button: start a note, or end the one that is open. Nothing while a dictation is open.
    func toggleNote(from source: String = "⌥M or the menu") {
        if notetaker.isRunning {
            stopNote()
        } else if session == nil, !gesture.isOpen {
            startNote(from: source)
        }
    }

    /// Whether a call offers to take notes. Turning it on again also forgets the apps it was stopped for.
    var offersNotesForCalls: Bool {
        get { UserDefaults.standard.object(forKey: "offersNotesForCalls") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "offersNotesForCalls")
            if newValue { UserDefaults.standard.removeObject(forKey: "callAppsNotOffered") }
        }
    }

    private var notOffered: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "callAppsNotOffered") ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: "callAppsNotOffered") }
    }

    /// The open note's window, in front.
    func showNote() {
        noteWindow.focus()
    }

    // MARK: The Notetaker

    private func startNote(from source: String, call: CallApps.App? = nil) {
        guard canListen() else { return }
        log.info("Note started from \(source, privacy: .public)")
        noteCall = call?.bundleID
        let microphone = Microphones.current()
        let note = notetaker.start(microphone: microphone)
        note.call = call?.name
        overlay.show(.listening(handsFree: true, note: true, since: note.started))
        Sounds.playStart()
        overlay.banner(String(localized: "Notetaker · \(microphone?.name ?? String(localized: "no microphone"))"), for: 2)
        showWindow(note)
    }

    private func showWindow(_ note: NoteModel) {
        noteWindow.show(note, actions: .init(
            stop: { [weak self] in self?.stopNote() },
            copy: { Inserter.copy(note.markdown) },
            reveal: { if let file = note.file { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
        ))
    }

    /// A call has begun in `app`: the pill opens into the offer to take notes, once. Nothing starts by itself.
    private func offerNote(for app: CallApps.App) {
        guard model == .ready, !notetaker.isRunning, session == nil,
              offersNotesForCalls, !notOffered.contains(app.bundleID)
        else { return }
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        overlay.offer(CallApps.offerTitle(app), line: CallApps.offerLine(app), icon: icon, take: { [weak self] in
            guard let self, !self.notetaker.isRunning, self.session == nil else { return }
            self.declines[app.bundleID] = 0
            self.startNote(from: "the offer for \(app.name)", call: app)
        }, decline: { [weak self] in
            self?.declined(app)
        })
    }

    /// The second ✕ in a row for an app: ask once whether to stop offering for it.
    private func declined(_ app: CallApps.App) {
        let count = (declines[app.bundleID] ?? 0) + 1
        declines[app.bundleID] = count
        guard count >= 2 else { return }
        declines[app.bundleID] = 0
        overlay.banner(
            String(localized: "Stop offering notes for \(app.name)?"),
            action: (String(localized: "Stop Offering"), { [weak self] in self?.notOffered.insert(app.bundleID) }),
            for: 6
        )
    }

    /// The call's microphone went off: its offer goes, and a note taken from it ends and is saved.
    private func callEnded(_ app: CallApps.App) {
        if case .offer = overlay.model.mode { overlay.withdrawOffer() }
        guard notetaker.isRunning, noteCall == app.bundleID else { return }
        log.info("Call on \(app.name, privacy: .public) ended: the note ends")
        stopNote(callEnded: true)
    }

    /// Reads the last sentences, writes the note and says where it is.
    private func stopNote(callEnded: Bool = false) {
        guard notetaker.isRunning else { return }
        Sounds.playStop()
        noteCall = nil
        overlay.show(.writing)
        Task {
            let note = await notetaker.stop()
            if overlay.model.mode == .writing { overlay.hide() }
            guard let note else { return }
            if note.file == nil {
                overlay.banner(String(localized: "Nothing heard."), for: 2)
            } else {
                let words = note.transcript.lines.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
                overlay.banner(
                    (callEnded ? String(localized: "Call ended · ") : "") + String(localized: "Note saved · \(words) words"),
                    action: ("Open", { [weak self] in self?.noteWindow.focus() }), for: 6
                )
            }
        }
    }

    /// Development: `--preview <state>` holds the pill in one state, to look at it: idle, loading, hover, notehover, hold,
    /// handsfree, note, writing, done, cancelled, saved.
    func preview(_ state: String) {
        overlay.model.hovering = state == "hover" || state == "notehover"
        overlay.model.overNote = state == "notehover"
        if overlay.model.hovering { overlay.setHint(String(localized: "Dictate"), key: "fn") }
        let voice = (0..<Overlay.Model.bars).map { i in Float(0.15 + 0.75 * abs(sin(Double(i) * 0.55) * cos(Double(i) * 0.21))) }
        switch state {
        case "loading": overlay.setProgress(0.42); overlay.show(.idle)
        case "connecting":
            overlay.show(.listening(handsFree: false, note: false, since: Date()))
        case "hold", "handsfree", "note":
            overlay.show(.listening(handsFree: state != "hold", note: state == "note", since: Date().addingTimeInterval(-74)))
            overlay.setLive()
            // A voice that comes and goes, as speech does.
            Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] _ in
                let t = Date().timeIntervalSinceReferenceDate
                let level = Float(max(0, sin(t * 2.1)) * (0.35 + 0.65 * abs(sin(t * 7.3) * cos(t * 3.1))))
                MainActor.assumeIsolated { self?.overlay.push(level: level) }
            }
            if state == "hold" { overlay.banner(String(localized: "Using MacBook Pro Microphone"), for: 600) }
        case "writing":
            overlay.show(.listening(handsFree: false, note: false, since: Date()))
            overlay.model.levels = voice
            overlay.model.lastSlot = Int(ProcessInfo.processInfo.systemUptime / Overlay.Model.step) + 1
            overlay.show(.writing)
        case let done where done.hasPrefix("done"):
            overlay.show(.done(words: Int(done.dropFirst(5)) ?? 23, seconds: 0.18))
        case "cancelled": overlay.banner(String(localized: "Transcript cancelled"), action: (String(localized: "Undo"), {}), for: 600)
        case "saved": overlay.banner(String(localized: "Note saved · 412 words"), action: (String(localized: "Open"), {}), for: 600)
        case "silent":
            overlay.banner(String(localized: "Is your microphone muted?"), detail: String(localized: "Nothing came from MacBook Pro Microphone."),
                           action: (String(localized: "Change Microphone"), {}), for: 20)
        case "failed":
            overlay.banner(String(localized: "Couldn't write it down"), detail: String(localized: "The speech model stopped answering."), for: 20)
        case "offer":
            let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome").map { NSWorkspace.shared.icon(forFile: $0.path) }
            overlay.offer(String(localized: "Mic on in Chrome"), line: String(localized: "In a call? Take notes on this Mac."), icon: icon, for: 600, take: {}, decline: {})
        default: overlay.show(.idle)
        }
    }

    // MARK: The model

    private func loadModel() {
        let (terms, modified) = Paths.readVocabulary()
        vocabularyModified = modified
        model = .loading(String(localized: "Loading the speech model…"))
        setup.update(.finding)
        // The controller lives as long as the app: strong captures are fine here.
        Task {
            do {
                overlay.setProgress(0)
                try await engine.load(vocabulary: terms) { progress in
                    let line = Self.describe(progress)
                    let fraction = progress.fractionCompleted
                    let state = Self.setupState(progress)
                    Task { @MainActor in
                        self.model = .loading(line)
                        self.overlay.setProgress(fraction)
                        self.setup.update(state)
                    }
                }
                overlay.setProgress(nil)
                model = .ready
                setup.update(.ready)
            } catch {
                log.error("Model failed: \(error.localizedDescription, privacy: .public)")
                overlay.setProgress(nil)
                model = .failed(error.localizedDescription)
                setup.update(.failed(error.localizedDescription))
            }
        }
    }

    nonisolated private static func describe(_ progress: DownloadProgress) -> String {
        let percent = Int((progress.fractionCompleted * 100).rounded())
        switch progress.phase {
        case .listing: return String(localized: "Finding the speech model…")
        case .downloading: return String(localized: "Downloading the speech model · \(percent)%")
        case .compiling: return String(localized: "Preparing the model for the Neural Engine (once, about a minute)…")
        }
    }

    nonisolated private static func setupState(_ progress: DownloadProgress) -> Setup.Model {
        switch progress.phase {
        case .listing: .finding
        case .downloading: .downloading(progress.fractionCompleted)
        case .compiling: .preparing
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
        case .ready: overlay.setHint(String(localized: "Dictate"), key: "fn")
        case .loading(let what): overlay.setHint(what, key: nil)
        case .failed: overlay.setHint(String(localized: "The speech model failed: see the menu"), key: nil)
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
        // While a note is taken fn does not dictate (the note would hear it, and Escape in a call must not end the note).
        if notetaker.isRunning {
            if case .fnDown = event { overlay.banner(String(localized: "The Notetaker is listening · ⌥M ends it"), for: 2) }
            return
        }
        for action in gesture.handle(event) { perform(action) }
        // A double tap turns a held dictation hands-free: ✕ and ✓ come in.
        if gesture.phase == .handsFree, let open = session, !open.handsFree {
            session?.handsFree = true
            overlay.show(.listening(handsFree: true, note: false, since: open.at))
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

    /// Whether the model is loaded and the microphone allowed; if not, says why.
    private func canListen() -> Bool {
        switch model {
        case .loading(let what):
            overlay.banner(what)
            return false
        case .failed(let why):
            overlay.banner(String(localized: "The speech model failed"), detail: why, for: 8)
            return false
        case .ready:
            break
        }
        guard Permissions.microphone == .authorized else {
            overlay.banner(
                String(localized: "Undertone needs the microphone"), action: (String(localized: "Allow"), { [weak self] in self?.askMicrophone() }), for: 8
            )
            return false
        }
        return true
    }

    private func open() {
        guard canListen() else {
            gesture.reset()
            return
        }
        // The pill opens on the press itself; the microphone comes up behind it (an iPhone can take a second), and the pill's bars
        // come alive with its first sound.
        let microphone = Microphones.current()
        let handsFree = gesture.phase == .handsFree
        let now = Date()
        session = Session(at: now, app: NSWorkspace.shared.frontmostApplication?.localizedName, handsFree: handsFree)
        overlay.show(.listening(handsFree: handsFree, note: false, since: now))
        Sounds.playStart()
        Smart.prepare()
        recorder.start(device: microphone?.id) { [weak self] error in
            guard let self, self.session?.at == now else { return }
            self.session = nil
            self.gesture.reset()
            self.overlay.hide()
            self.overlay.banner(String(localized: "The microphone didn't start"), detail: error.localizedDescription, for: 8)
        }
        self.microphone = microphone?.name
        if let microphone {
            overlay.banner(String(localized: "Using \(microphone.name)"), for: 2)
        } else {
            overlay.dismissBanner()
        }
    }

    /// Esc, ✕, a lone tap, fn with another key. A recording worth keeping can be brought back with Undo while its banner is up.
    private func drop() {
        if session != nil { Sounds.playCancel() }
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
            String(localized: "Transcript cancelled"),
            action: (String(localized: "Undo"), { [weak self] in self?.undoCancel() }),
            for: 5
        )
    }

    private func undoCancel() {
        guard let cancelled else { return }
        self.cancelled = nil
        write(cancelled.samples, cancelled.session)
    }

    private func finish() {
        if session != nil { Sounds.playStop() }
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
            overlay.banner(
                String(localized: "Is your microphone muted?"), detail: String(localized: "Nothing came from \(microphone ?? String(localized: "the microphone"))."),
                action: (String(localized: "Change Microphone"), { [weak self] in self?.menu?.open() }), for: 8
            )
            return
        }
        write(samples, session)
    }

    private static func worthReading(_ samples: [Float]) -> Bool {
        Insertion.isLongEnough(sampleCount: samples.count, sampleRate: Engine.sampleRate) && !Level.isSilent(samples)
    }

    /// Reads the recording and types the text.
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
                guard let voiced = await engine.voiced(samples) else {
                    overlay.banner(String(localized: "Nothing heard."), for: 1.5)
                    return
                }
                let (transcript, took) = try await engine.transcribe(voiced)
                let polished = await Smart.polish(Cleanup.clean(transcript), enabled: Smart.inDictation)
                guard let text = Insertion.text(from: polished) else {
                    overlay.banner(String(localized: "Nothing heard."), for: 1.5)
                    return
                }
                let words = text.split(whereSeparator: \.isWhitespace).count
                Inserter.insert(text)
                setup.written = .init(words: words, seconds: took)
                if self.session == nil, !notetaker.isRunning { overlay.showDone(words: words, seconds: took) }
                history.add(Dictation(date: session.at, text: text, seconds: seconds, app: session.app))
                do { try history.save(to: Paths.history) } catch {
                    log.error("History not saved: \(error.localizedDescription, privacy: .public)")
                }
            } catch {
                overlay.banner(
                    String(localized: "Couldn't write it down"), detail: error.localizedDescription, for: 8
                )
            }
        }
    }
}

/// The Notetaker's notes: one Markdown file each, in ~/Library/Application Support/Undertone/Notes.
enum Notes {
    /// The notes saved, newest first: each file with the moment it was begun, read from its name.
    static func recent(_ limit: Int) -> [(url: URL, date: Date)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let dated = files.filter { $0.pathExtension == "md" }.compactMap { url -> (url: URL, date: Date)? in
            fileName.date(from: url.deletingPathExtension().lastPathComponent).map { (url: url, date: $0) }
        }
        return Array(dated.sorted { $0.date > $1.date }.prefix(limit))
    }

    static let folder = Paths.folder.appendingPathComponent("Notes", isDirectory: true)

    private static let fileName: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f
    }()

    /// The file of the note begun at `date`.
    static func url(for date: Date) -> URL {
        folder.appendingPathComponent("\(fileName.string(from: date)).md")
    }
}
