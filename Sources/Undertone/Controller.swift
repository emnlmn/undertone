import AppKit
import Carbon.HIToolbox
import FluidAudio
import OSLog
import SwiftUI
import UndertoneCore

/// The app. The dictation key, fn unless another is chosen (or the pill's microphone) opens a dictation: the microphone records, and its end reads the speech with the model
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
        /// Tried in the welcome, which shows it itself.
        var quiet = false
    }

    private let log = Logger(subsystem: "Undertone", category: "app")
    private let engine = Engine()
    private let recorder = Recorder()
    private let overlay = Overlay()
    /// The words of the open dictation at the caret, while they are spoken.
    private let caretLine = CaretLine()
    private lazy var liveText = LiveText(engine: engine)
    private var menu: StatusMenu?
    private var hotkey: Hotkey?
    private var noteShortcut: GlobalShortcut?
    private var pasteShortcut: GlobalShortcut?
    private var gesture = HoldGesture()
    /// A window opened to be looked at, beside the app in use: the keys and the calls stay that one's, or both would dictate.
    private static let isPreview = CommandLine.arguments.contains("--preview") || CommandLine.arguments.contains("--onboarding")
    private var tick: DispatchWorkItem?
    private var session: Session?
    private lazy var notetaker = Notetaker(engine: engine)
    private(set) lazy var window = MainWindow(controller: self, actions: .init(
        start: { [weak self] in self?.toggleNote(from: "the notes window") },
        stop: { [weak self] in self?.stopNote() },
        resume: { [weak self] note in self?.resumeNote(note) },
        slides: { [weak self] on in
            // The same choice as the offer's switch: it stays for the next calls.
            self?.capturesSharedScreens = on
            self?.notetaker.capturesScreen(on)
        },
        name: { [weak self] voice, name, note in self?.notetaker.name(voice, name, in: note) },
        save: { [weak self] note in self?.notetaker.save(note) },
        dictations: { [weak self] in self?.history.entries ?? [] },
        importAudio: { [weak self] in self?.importAudio($0, into: $1) },
        cancelImport: { [weak self] in self?.importing?.cancel() }
    ))
    /// The recording being read from a file, one at a time.
    private var importing: Task<Void, Never>?
    /// The Notetaker of the last one: it writes the names given to its voices after.
    private var importer: Notetaker?
    /// What the welcome shows: the speech model's state, the two permissions, the last dictation.
    let setup = Setup()
    private lazy var welcome = Onboarding(setup: setup)
    /// The CallWatch, on macOS 14.2 and later.
    private var callWatch: AnyObject?
    private var agentDoor: AgentServer?
    /// The recording an agent began, by the handle it was given: only that one can it stop.
    private var agentRecording: (handle: String, note: NoteModel)?
    /// When agents started notes, in the last minute.
    private var agentStarts: [Date] = []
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

    /// A dictation being said or written, a note, or a call, that a restart for an update would cut.
    private var isBusy: Bool {
        if session != nil || gesture.isOpen || writing > 0 || notetaker.isRunning || importing != nil { return true }
        if #available(macOS 14.2, *), let watch = callWatch as? CallWatch { return !watch.current.isEmpty }
        return false
    }

    func start() {
        Paths.prepare()
        history = History.load(from: Paths.history)
        menu = StatusMenu(controller: self)
        Smart.warmUp()
        Voices.apply()
        // From the start, so a microphone plugged in at any time is in the list.
        MicrophoneOrder.shared.refresh()
        VoiceNames.shared.onProblem = { [weak self] why in
            self?.overlay.banner(String(localized: "The voices could not be saved"), detail: why, for: 8)
        }
        if !Self.isPreview {
            Updates.shared.start { [weak self] in self?.isBusy ?? false }
            NoteDoor.find = { ids in await Task.detached { NoteIndex.entities(ids) }.value }
            NoteDoor.recent = { await Task.detached { NoteIndex.recent() }.value }
            NoteDoor.open = { [weak self] id in self?.window.open(note: id) }
            NoteIndex.shared.start { [weak self] in
                guard let self, notetaker.isRunning else { return nil }
                return notetaker.model?.file
            }
            openAgentDoor()
        }

        overlay.model.onMicrophone = { [weak self] in self?.handle(.click) }
        overlay.model.onNote = { [weak self] in self?.toggleNote(from: "the pill") }
        overlay.model.onFinish = { [weak self] in
            guard let self else { return }
            if self.notetaker.isRunning { self.stopNote() } else { self.handle(.click) }
        }
        overlay.model.onCancel = { [weak self] in self?.handle(.escape) }
        notetaker.onLevel = { [weak self] level in
            self?.overlay.push(level: level)
            self?.window.hear(mine: level)
        }
        notetaker.onVoices = { [weak self] all, latest in self?.window.voices(all, latest: latest) }
        notetaker.onTheirLevel = { [weak self] level in self?.window.hear(theirs: level) }
        notetaker.onLive = { [weak self] in self?.overlay.setLive() }
        if !Self.isPreview, #available(macOS 14.2, *) {
            let watch = CallWatch()
            watch.onCall = { [weak self] app, sure in self?.callBegan(app, sure: sure) }
            watch.onEnd = { [weak self] app in self?.callEnded(app) }
            watch.start()
            callWatch = watch
        }
        updateHint()

        if !Self.isPreview {
            let hotkey = Hotkey(Shortcuts.shared[.dictate]) { [weak self] event in self?.handle(event) }
            hotkey.install()
            self.hotkey = hotkey
        }
        takeShortcuts()
        Shortcuts.shared.onRelease = { [weak self] release in
            if release { self?.releaseShortcuts() } else { self?.takeShortcuts() }
        }

        recorder.onLevel = { [weak self] level in
            DispatchQueue.main.async {
                self?.overlay.push(level: level)
                // The figure in the welcome moves with the dictation tried there.
                self?.setup.voice.figure.level = Double(level)
            }
        }
        recorder.onLive = { [weak self] in
            DispatchQueue.main.async { self?.overlay.setLive() }
        }
        let live = liveText
        recorder.onChunk = { chunk in live.push(chunk) }
        live.onText = { [weak self] settled, open in self?.caretLine.setText(settled: settled, open: open) }

        setup.retry = { [weak self] in self?.loadModel() }
        setup.voice.isReady = { [weak self] in if case .ready = self?.model { true } else { false } }
        setup.voice.read = { [weak self] samples in
            guard let engine = self?.engine, let voiced = await engine.voiced(samples) else { return nil }
            return (try? await engine.transcribe(voiced)).map { Cleanup.clean($0.text) }
        }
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

    /// The shortcuts as they are chosen now.
    private func takeShortcuts() {
        guard !Self.isPreview else { return }
        releaseShortcuts()
        let shortcuts = Shortcuts.shared
        if hotkey?.shortcut != shortcuts[.dictate] { hotkey?.shortcut = shortcuts[.dictate] }
        Hotkey.claimFnKey(shortcuts[.dictate] == .fn)
        noteShortcut = GlobalShortcut(shortcuts[.note]) { [weak self] in
            Shortcuts.shared.flash(.note)
            self?.toggleNote()
        }
        pasteShortcut = GlobalShortcut(shortcuts[.paste]) { [weak self] in
            Shortcuts.shared.flash(.paste)
            self?.pasteLastDictation()
        }
        var blocked: Set<Shortcuts.Action> = []
        if noteShortcut == nil { blocked.insert(.note) }
        if pasteShortcut == nil { blocked.insert(.paste) }
        if !blocked.isEmpty { log.error("Shortcuts taken by another app: \(blocked.map(\.rawValue), privacy: .public)") }
        shortcuts.blocked = blocked
        updateHint()
    }

    private func releaseShortcuts() {
        noteShortcut?.remove()
        noteShortcut = nil
        pasteShortcut?.remove()
        pasteShortcut = nil
    }

    func showSettings(_ page: SettingsPage? = nil) { window.settings(page) }

    /// The welcome again, from Settings; or, with `--onboarding`, at one of its steps for a screenshot.
    func showWelcome(at step: Onboarding.Step = .voice) {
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
    func toggleNote(from source: String = "the shortcut or the menu") {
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

    /// The call apps whose calls start a note by themselves, by bundle identifier.
    var autoNotes: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "callAppsAutoNotes") ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: "callAppsAutoNotes") }
    }

    private var notOffered: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "callAppsNotOffered") ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: "callAppsNotOffered") }
    }

    /// The call going on, when a note is started with ⌥M rather than from the offer: for the shared screen.
    private var currentCall: CallApps.App? {
        guard #available(macOS 14.2, *), let watch = callWatch as? CallWatch else { return nil }
        return watch.current.first { !$0.isBrowser } ?? watch.current.first
    }

    private func isCalling(_ app: CallApps.App) -> Bool {
        guard #available(macOS 14.2, *), let watch = callWatch as? CallWatch else { return false }
        return watch.current.contains { $0.bundleID == app.bundleID }
    }

    /// Whether a call's shared screen is kept in its note. Turning it on asks for Screen Recording.
    var capturesSharedScreens: Bool {
        get { SharedScreen.isOn }
        set {
            SharedScreen.isOn = newValue
            guard newValue else { return }
            if !SharedScreen.permitted { SharedScreen.requestPermission() }
        }
    }

    /// The notes' window, in front, on the note it had.
    func showNote() { window.focus() }

    /// The notes' window from the menu: every note, and the one being taken if there is one.
    func showNotes() { window.browse() }

    // MARK: The Notetaker

    /// `quietly`: started by itself, so no banner of its own: the line about the automatic start says it.
    private func startNote(from source: String, call: CallApps.App? = nil, quietly: Bool = false) {
        guard canListen() else { return }
        log.info("Note started from \(source, privacy: .public)")
        // The vocabulary as it is now, for the note too: it was read again only before a dictation.
        Task { await reloadVocabularyIfChanged() }
        noteCall = call?.bundleID
        let microphone = Microphones.current()
        agentRecording = nil
        let note = notetaker.start(microphone: microphone, call: call ?? currentCall)
        note.call = call?.name
        overlay.show(.listening(handsFree: true, note: true, since: note.started))
        Sounds.playStart()
        if !quietly {
            overlay.banner(String(localized: "Notetaker · \(microphone?.name ?? String(localized: "no microphone"))"), for: 2)
        }
        // In front even when it started by itself, without taking the focus from the call: the note is seen being taken.
        window.show(note)
    }

    /// A call has begun in `app`. In an app whose calls start a note by themselves, and surely a call, the note starts, with a
    /// few seconds to stop it; otherwise the pill opens into the offer to take notes, once.
    private func callBegan(_ app: CallApps.App, sure: Bool) {
        // A browser seen on a Meet call is named for the call, Meet, from here on: in the offer, the question, the note.
        let app = CallApps.App(name: CallApps.callName(app, sure: sure), bundleID: app.bundleID, isBrowser: app.isBrowser)
        if notetaker.isRunning { joinNote(app, sure: sure); return }
        guard model == .ready, session == nil else { return }
        if sure, autoNotes.contains(app.bundleID) {
            autoStart(app)
        } else if offersNotesForCalls, !notOffered.contains(app.bundleID) {
            offerNote(for: app, sure: sure)
        }
    }

    /// The note was there before the call: the call goes into it, and nothing is asked but the slides, when they are not kept. The note does
    /// not end with the call: it did not begin with it.
    private func joinNote(_ app: CallApps.App, sure: Bool) {
        guard let note = notetaker.model, noteCall == nil else { return }
        // The call the note has already keeps it while it goes on, and gives way only to what is surely another.
        if let now = notetaker.screenCall, now.bundleID != app.bundleID, !sure || isCalling(now) { return }
        notetaker.join(app)
        // A browser's microphone that only stayed on may be no call: nothing is said of it.
        guard sure else { return }
        log.info("Call on \(app.name, privacy: .public) joined the note")
        note.call = app.name
        note.callSince = Date()
        if note.slides == true {
            overlay.banner(String(localized: "\(app.name) is in the note, with its slides"), for: 3, recording: true)
        } else {
            overlay.banner(String(localized: "\(app.name) is in the note. Slides too?"), action: (String(localized: "Keep Slides"), { [weak self] in
                self?.capturesSharedScreens = true
                self?.notetaker.capturesScreen(true)
            }), for: 8, recording: true)
        }
    }

    private func offerNote(for app: CallApps.App, sure: Bool) {
        overlay.offer(
            // In the interface's language: the same words as CallApps.offerTitle and offerLine.
            app.isBrowser && !sure ? String(localized: "Mic on in \(app.name)") : String(localized: "Call on \(app.name)"),
            line: app.isBrowser && !sure ? String(localized: "In a call? Take notes on this Mac.") : String(localized: "Take notes of it on this Mac?"),
            mark: app.name,
            slides: capturesSharedScreens,
            toggleSlides: { [weak self] in
                guard let self else { return false }
                self.capturesSharedScreens.toggle()
                return self.capturesSharedScreens
            },
            take: { [weak self] in
                guard let self, !self.notetaker.isRunning, self.session == nil else { return }
                self.declines[app.bundleID] = 0
                self.startNote(from: "the offer for \(app.name)", call: app)
                if sure { self.askAuto(app) }
            },
            decline: { [weak self] in
                self?.declined(app)
            }
        )
    }

    /// After notes are taken from an app's call: should the next calls start them by themselves? Yes turns it on, Never keeps
    /// it off; either is the answer and it is not asked again. ✕, or the time running out, is "not now": asked again the next
    /// time, three times at most. Settings › Start Notes Automatically changes it later.
    private func askAuto(_ app: CallApps.App) {
        let apps = app.isBrowser ? CallApps.browsers : [app.bundleID]
        let key = apps.sorted().joined(separator: ",")
        guard autoNotes.isDisjoint(with: apps), autoAsked.isDisjoint(with: apps), autoShown[key, default: 0] < 3 else { return }
        autoShown[key, default: 0] += 1
        overlay.banner(
            String(localized: "Auto-start in \(app.name) calls?"),
            action: (String(localized: "Yes"), { [weak self] in
                guard let self else { return }
                self.autoAsked.formUnion(apps)
                self.autoNotes.formUnion(apps)
                self.overlay.banner(String(localized: "Always on in \(app.name)"), for: 2, recording: true)
            }),
            secondary: (String(localized: "Never"), { [weak self] in self?.autoAsked.formUnion(apps) }),
            for: 8, recording: true
        )
    }

    /// The apps that answered whether their calls start notes by themselves, by bundle identifier: never asked again.
    private var autoAsked: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "callAppsAutoAsked") ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: "callAppsAutoAsked") }
    }

    /// How many times the question was shown and left unanswered, by the apps it was asked for.
    private var autoShown: [String: Int] {
        get { UserDefaults.standard.dictionary(forKey: "callAppsAutoShown") as? [String: Int] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "callAppsAutoShown") }
    }

    /// How long a note started by itself can be stopped and forgotten.
    static let autoGrace: TimeInterval = 5

    /// The note starts by itself; the line under the island says so and offers Stop while its time burns down.
    private func autoStart(_ app: CallApps.App) {
        startNote(from: "a \(app.name) call, by itself", call: app, quietly: true)
        guard notetaker.isRunning else { return }
        announceStart(String(localized: "\(app.name) notes started automatically"),
                      spoken: String(localized: "\(app.name) notes started automatically. Stop within 5 seconds to keep nothing."),
                      from: "a \(app.name) call")
    }

    /// For a note the owner did not start by hand: the line under the island with Stop, for `autoGrace`, and the same said by VoiceOver.
    private func announceStart(_ line: String, spoken: String, from source: String) {
        let note = notetaker.model
        overlay.banner(
            line,
            action: (String(localized: "Stop"), { [weak self] in self?.discardNote(note, from: source) }),
            for: Self.autoGrace, recording: true
        )
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: spoken, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }

    /// Stop on a note that started without the owner's hand: nothing of it is kept. An automatic start stays; Settings turns it off.
    private func discardNote(_ note: NoteModel?, from source: String) {
        guard notetaker.isRunning, notetaker.model === note else { return }
        log.info("Note started from \(source, privacy: .public) discarded")
        Sounds.playStop()
        noteCall = nil
        agentRecording = nil
        window.close()
        overlay.hide()
        Task {
            await notetaker.discard()
            overlay.banner(String(localized: "Nothing kept"), for: 2)
        }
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
    /// Takes up again the note just stopped, from its window: recording on in the same note, nothing asked.
    private func resumeNote(_ note: NoteModel) {
        guard !notetaker.isRunning, session == nil, canListen() else { return }
        let microphone = Microphones.current()
        guard notetaker.resume(note, microphone: microphone, call: currentCall) else { return }
        agentRecording = nil
        log.info("Note resumed")
        noteCall = currentCall?.bundleID
        overlay.show(.listening(handsFree: true, note: true, since: note.started))
        Sounds.playStart()
    }

    /// Returns the ending of the note, for who waits until it is saved.
    @discardableResult
    private func stopNote(callEnded: Bool = false) -> Task<NoteModel?, Never>? {
        guard notetaker.isRunning else { return nil }
        Sounds.playStop()
        noteCall = nil
        agentRecording = nil
        overlay.show(.writing)
        return Task {
            let note = await notetaker.stop()
            if overlay.model.mode == .writing { overlay.hide() }
            guard let note else { return nil }
            if note.file == nil {
                overlay.banner(String(localized: "Nothing heard."), for: 2)
            } else {
                let words = note.transcript.lines.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
                overlay.banner(
                    (callEnded ? String(localized: "Call ended · ") : "") + String(localized: "Note saved · \(words) words"),
                    action: ("Open", { [weak self] in self?.window.focus() }), for: 6
                )
                // Who the new voices are is asked once the line about the note has gone.
                let heard = notetaker.heardVoices()
                if !heard.isEmpty {
                    VoiceNames.shared.heard(heard)
                    askNames(after: 6.5)
                }
            }
            return note
        }
    }

    // MARK: A recording from a file

    /// Reads each group of recordings into a note of its own, one after the other, behind whatever else goes on: a call can be taken
    /// meanwhile. One that cannot be read does not stop the others.
    private func importAudio(_ groups: [[Recording]], into target: NoteModel?) {
        guard importing == nil, !groups.isEmpty, modelIsReady() else { return }
        let desk = window.desk
        log.info("Import started: \(groups.count) notes")
        func show(_ index: Int) {
            guard let first = groups[index].first else { return }
            withAnimation(Style.fade) { desk.importing = .init(name: AudioImport.title(of: first.url), place: index + 1, count: groups.count, into: target?.file) }
        }
        show(0)
        importing = Task {
            defer {
                importing = nil
                withAnimation(Style.fade) { desk.importing = nil }
            }
            await reloadVocabularyIfChanged()
            var notes: [(note: NoteModel, file: URL)] = [], failures: [String] = [], voicesToldApart = true
            for (index, group) in groups.enumerated() {
                show(index)
                let taker = Notetaker(engine: engine)
                importer = taker
                do {
                    let (note, voices) = try await AudioImport.read(group, into: target?.file, with: taker) { part in
                        let part = (part * 100).rounded(.down) / 100
                        if desk.importing?.part != part { desk.importing?.part = part }
                    }
                    voicesToldApart = voicesToldApart && voices
                    guard let file = note.file else { continue }
                    notes.append((note, file))
                    desk.library.refresh()
                    // On the page now; the Notetaker's own last note is from here on one read from its file.
                    if let target, let text = try? String(contentsOf: file, encoding: .utf8) { target.read(SavedNote(markdown: text)) }
                } catch is CancellationError {
                    // The notes already written stay.
                    log.info("Import cancelled")
                    return
                } catch {
                    log.error("Import failed: \(error.localizedDescription, privacy: .public)")
                    failures.append(error.localizedDescription)
                }
            }
            imported(notes, failures: failures, voices: voicesToldApart, alone: groups.count == 1 && target == nil, added: target != nil)
        }
    }

    /// Says how an import ended.
    private func imported(_ notes: [(note: NoteModel, file: URL)], failures: [String], voices: Bool, alone: Bool, added: Bool) {
        guard let first = notes.first else {
            if failures.isEmpty { overlay.banner(String(localized: "Nothing heard."), for: 4) } else {
                overlay.banner(String(localized: "The audio could not be imported"), detail: failures.joined(separator: " "), for: 8)
            }
            return
        }
        let words = first.note.transcript.lines.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
        overlay.banner(
            added ? String(localized: "Added to the note · \(words) words")
                : notes.count == 1 ? String(localized: "Note saved · \(words) words") : String(localized: "\(notes.count) notes saved"),
            detail: !failures.isEmpty ? failures.joined(separator: " ")
                : voices ? nil : String(localized: "The voices could not be told apart: their model did not load."),
            action: (String(localized: "Open"), { [weak self] in self?.window.open(note: NoteFiles.id(of: first.file)) }), for: 8
        )
        // A voice is asked about only by who has Tell Voices Apart on, and after one note: of many, whose voice it was would not be clear.
        let heard = alone && Voices.enabled ? importer?.heardVoices() ?? [] : []
        if !heard.isEmpty {
            VoiceNames.shared.heard(heard)
            askNames(after: 8.5)
        }
    }

    // MARK: Agents

    /// What `Undertone --mcp` asks of the app (see `AgentSocket`): one writer of the notes, here, and the only one who records.
    private func openAgentDoor() {
        let elsewhere = ProcessInfo.processInfo.environment["UNDERTONE_NOTES"] != nil
        let path = AgentSocket.path(support: Paths.folder, otherNotes: elsewhere ? Notes.folder : nil)
        do {
            agentDoor = try AgentServer(path: path) { [weak self] request in
                await self?.answer(request) ?? .refused("Undertone is closing.")
            }
        } catch {
            log.error("Agents cannot reach the app: \(String(describing: error), privacy: .public)")
        }
    }

    func quit() {
        agentDoor?.stop()
        agentDoor = nil
    }

    private func answer(_ request: AgentRequest) async -> AgentReply {
        switch request {
        case .status:
            guard notetaker.isRunning, let note = notetaker.model else { return .done([:]) }
            return .done(["id": .string(NoteFiles.id(for: note.started)), "title": .string(note.title),
                          "started": .string(ISO8601DateFormatter().string(from: note.started))])
        case .open(let id):
            // The note being taken may have no file yet.
            if notetaker.isRunning, let note = notetaker.model, NoteFiles.id(for: note.started) == id {
                window.show(note)
                window.focus()
            } else {
                NoteDoor.enter(id)
            }
            return .done([:])
        case .start(let title, let client):
            return agentStart(title: title, client: client)
        case .stop(let recording):
            return await agentStop(recording)
        case .edit(let id, let edit):
            return agentWrite(edit, in: id)
        }
    }

    /// A note an agent asks for starts as one that starts by itself: seen, said, and to be stopped for a moment.
    private func agentStart(title: String?, client: String?) -> AgentReply {
        if notetaker.isRunning, let note = notetaker.model {
            return .refused("A note is already being taken: its id is \(NoteFiles.id(for: note.started)).")
        }
        guard session == nil, !gesture.isOpen else { return .refused("A dictation is open: try again when it has ended.", later: true) }
        switch model {
        case .loading: return .refused("Undertone is still loading the speech model: try again in a moment.", later: true)
        case .failed: return .refused("Undertone's speech model failed to load: the owner has to look at it.")
        case .ready: break
        }
        // Not asked for here: the system's question would come from nowhere.
        guard Permissions.microphone == .authorized else { return .refused("Undertone may not use the microphone: the owner has to allow it.") }
        agentStarts.removeAll { Date().timeIntervalSince($0) > 60 }
        guard agentStarts.count < 3 else { return .refused("Three notes were started in the last minute: wait before starting another.") }

        let named: String?
        do { named = try title.map(NoteEdits.title) } catch { return .refused((error as? NoteEdits.Refused)?.why ?? "That title cannot be used.") }
        let name = client.map { Cleaned.line($0, limit: 30) }.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "An agent")
        startNote(from: "an agent", quietly: true)
        guard notetaker.isRunning, let note = notetaker.model else { return .refused("The note did not start.") }
        agentStarts.append(Date())
        if let named { note.title = named }
        let recording = UUID().uuidString
        agentRecording = (recording, note)
        announceStart(String(localized: "\(name) started a note"),
                      spoken: String(localized: "\(name) started a note. Stop within 5 seconds to keep nothing."), from: "an agent")
        return .done(["id": .string(NoteFiles.id(for: note.started)), "started": .string(ISO8601DateFormatter().string(from: note.started)),
                      "recording": .string(recording)])
    }

    /// Only the recording an agent began, by its handle.
    private func agentStop(_ recording: String) async -> AgentReply {
        guard let mine = agentRecording, mine.handle == recording, mine.note === notetaker.model, mine.note.recording,
              let ending = stopNote() else {
            return .refused("There is no recording with that handle going on: it has ended, or it was never yours.")
        }
        guard let note = await ending.value, note.file != nil else {
            return .done(["saved": false, "words": 0, "message": "Nothing was heard, so no note was saved."])
        }
        return .done(["saved": true, "id": .string(NoteFiles.id(for: note.started)), "words": .int(note.transcript.words)])
    }

    private func agentWrite(_ edit: NoteEdits.Edit, in id: String) -> AgentReply {
        let own = notetaker.model.flatMap { NoteFiles.id(for: $0.started) == id && !$0.removed ? $0 : nil }
        // Before its first words the note being taken has no file yet.
        if let own, own.recording, own.file == nil { notetaker.save(own, empty: true) }
        guard let url = own?.file ?? Notes.all(in: Notes.folder).first(where: { NoteFiles.id(of: $0.url) == id })?.url else {
            return .refused("There is no note with that id.")
        }
        do {
            // What the model has that the file has not yet, first.
            if let own, own.recording { notetaker.save(own) }
            let after = try NoteEdits.write(edit, to: url)
            own?.absorb(after)
            return .done([:])
        } catch let refused as NoteEdits.Refused {
            return .refused(refused.why)
        } catch {
            return .refused("The note could not be written: \(error.localizedDescription)")
        }
    }

    /// Development: `--preview <state>` holds the pill in one state, to look at it: idle, loading, hover, notehover, hold,
    /// handsfree, note, writing, done, cancelled, saved.
    func preview(_ state: String) {
        overlay.model.hovering = state == "hover" || state == "notehover"
        overlay.model.overNote = state == "notehover"
        if overlay.model.hovering { overlay.setHint(String(localized: "Dictate"), key: Shortcuts.shared.text(.dictate)) }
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
            overlay.offer(String(localized: "Mic on in Chrome"), line: String(localized: "In a call? Take notes on this Mac."), mark: "Chrome", for: 600, take: {}, decline: {})
        case "offer-zoom", "offer-zoom-off", "offer-meet", "offer-teams":
            let name = state == "offer-meet" ? "Meet" : state == "offer-teams" ? "Teams" : "Zoom"
            var on = state != "offer-zoom-off"
            overlay.offer(String(localized: "Call on \(name)"), line: String(localized: "Take notes of it on this Mac?"), mark: name, for: 600,
                          slides: on, toggleSlides: { on.toggle(); return on }, take: {}, decline: {})
        case "names", "names3", "names-keys":
            let said = ["Allora, cominciamo dalla riunione di ieri, avete visto i numeri?", "Sì, li ho guardati stamattina.", "Io ho qualche dubbio."]
            overlay.askNames(said.prefix(state == "names" ? 1 : 3).enumerated().map { .init(id: $0 + 1, words: $1) }, for: 60,
                             save: { print("saved", $0.sorted { $0.key < $1.key }) }, decline: { print("declined") })
            if state == "names-keys" {
                // Tab into the first field, a name, Tab, another; then Return after 6 s.
                let steps: [[(code: Int, text: String)]] = [
                    [(kVK_Tab, "\t")], "Anna".map { (0, String($0)) }, [(kVK_Tab, "\t")], "Bruno".map { (0, String($0)) },
                ]
                for (i, keys) in steps.enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6 * Double(i + 1)) { [overlay] in overlay.previewKeys(keys) }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [overlay] in overlay.previewKeys([(kVK_Return, "\r")]) }
            }
        case "guess":
            overlay.askNames([.init(id: 1, words: "Allora, la pagina iniziale di un fascicolo", name: "Emanuele", guess: "Emanuele"),
                              .init(id: 2, words: "Sì, giovedì va bene anche per me", name: "Sara", guess: "Sara")],
                             for: 60, save: { print("saved", $0) }, decline: {})
        case "settings", "settings-general", "settings-microphones", "settings-dictation", "settings-voices", "settings-mcp":
            window.settings(SettingsPage(rawValue: String(state.dropFirst("settings-".count))) ?? .general, front: false)
            window.preview(CommandLine.arguments)
            // `settings-mcp connect` and `disconnect`: as a click on the button for all, in the made-up home beside UNDERTONE_NOTES.
            if ProcessInfo.processInfo.environment["UNDERTONE_NOTES"] != nil, let word = ["connect", "disconnect"].first(where: CommandLine.arguments.contains) {
                let list = AgentList.shared
                Task { await list.refresh(); word == "connect" ? list.connect(list.waiting) : list.disconnect(list.connected) }
            }
        case "settings-shortcuts", "settings-shortcuts-listening", "settings-shortcuts-held", "settings-shortcuts-refused", "settings-shortcuts-pressed":
            window.settings(.shortcuts, front: false)
            window.preview(CommandLine.arguments)
            switch state.split(separator: "-").last {
            case "listening": Shortcuts.shared.pretend(.dictate)
            case "held": Shortcuts.shared.pretend(.note, held: ["⌃", "⌥"])
            case "refused": Shortcuts.shared.pretend(.paste, held: ["⌥", "M"], refusal: .used(.note))
            case "pressed": Shortcuts.shared.pretend(nil, pressed: .dictate)
            default: break
            }
        case "settings-loading", "settings-preparing", "settings-failed":
            Voices.status.freeze(state == "settings-loading" ? .downloading(0.62) : state == "settings-preparing" ? .preparing : .failed)
            window.settings(.voices, front: false)
        case "always":
            overlay.show(.listening(handsFree: true, note: true, since: Date().addingTimeInterval(-4)))
            overlay.banner(String(localized: "Auto-start in Zoom calls?"),
                           action: (String(localized: "Yes"), {}), secondary: (String(localized: "Never"), {}), for: 600, recording: true)
        case "auto":
            overlay.show(.listening(handsFree: true, note: true, since: Date().addingTimeInterval(-2)))
            overlay.banner(String(localized: "Zoom notes started automatically"), action: (String(localized: "Stop"), {}), for: 12, recording: true)
        case "notes":
            // `--preview notes [light|dark] [narrow|least] [list] [scrolled] [deleted] [open <n>] [details] [sheet] [slide] [seek <words> [<n>]] [person <name>] [tag <tag>]`.
            window.browse()
            window.preview(CommandLine.arguments)
        case "notewindow":
            // The newest note folder with pictures, read again as a call still recording, to look at the window's layout.
            // `young`: in its first minute.
            let young = CommandLine.arguments.contains("young")
            let note = NoteModel(started: Date().addingTimeInterval(young ? -6 : -530))
            // `alone`: no call yet.
            note.linked = !CommandLine.arguments.contains("alone")
            note.call = note.linked ? "Meet" : nil
            note.slides = !CommandLine.arguments.contains("off")
            note.macSound = .heard
            let folders = (try? FileManager.default.contentsOfDirectory(atPath: Notes.folder.path)) ?? []
            if let folder = folders.filter({ !$0.hasSuffix(".md") }).sorted().last,
               let pictures = try? FileManager.default.contentsOfDirectory(atPath: Notes.folder.appendingPathComponent(folder).path) {
                // `--preview notewindow many`: forty pictures, the same few again under paths of their own.
                let names = pictures.sorted().filter { name in [".png", ".avif", ".jpg"].contains { name.hasSuffix($0) } }
                let count = CommandLine.arguments.contains("fresh") ? 0 : CommandLine.arguments.contains("many") ? 40 : names.count
                for i in 0..<count where !names.isEmpty {
                    let name = names[i % names.count]
                    let parts = name.dropLast(4).split(separator: "-").compactMap { Double($0) }
                    guard parts.count == 2 else { continue }
                    let start = count == names.count ? parts[0] * 60 + parts[1] : Double(i) * 50 + 5
                    let path = folder + "/" + String(repeating: "./", count: i / names.count) + name
                    note.transcript.add(.init(start: start, path: path,
                                              text: ["Undertone", "Speak instead of typing. Keep every meeting in writing.",
                                                     "All of it on your Mac, none of it in the cloud.", "Dictation, in every app"]))
                }
            }
            let said = ["Ok, I'm sharing the page now, can you see it?", "Yes, I see the README.",
                        "So the first part is about dictation, hold fn and speak.", "And the languages, how many are there?",
                        "Twenty-five, all European ones.", "Let's scroll down to the notes.",
                        "Here the transcript is kept as Markdown, beside the pictures.", "That's neat. And nothing leaves the Mac?",
                        "Nothing, it all runs on the Neural Engine.", "Ok. Let's move on to the next point."]
            let turns = CommandLine.arguments.contains("fresh") || CommandLine.arguments.contains("wordless") ? 0 : CommandLine.arguments.contains("many") ? 40 : said.count
            for i in 0..<turns {
                note.transcript.final(i % 2 == 0 ? .them : .me, segment: i, start: Double(i) * 55 + 10, text: said[i % said.count])
            }
            // `--preview notewindow voices`: the others told apart, one of them known.
            if CommandLine.arguments.contains("voices") {
                for i in stride(from: 0, to: turns, by: 2) {
                    note.transcript.place(segment: i, [.init(voice: i / 2 % 3, start: Double(i) * 55 + 10, text: said[i % said.count])])
                }
                note.transcript.names[1] = "Anna"
            }
            if CommandLine.arguments.contains("ended") {
                note.ended = Date()
                note.slides = nil
            }
            window.show(note)
            window.preview(CommandLine.arguments)
            // `known`: a voice that takes shape as it speaks, and at 4 s is the first of the known ones; two others were heard before.
            if CommandLine.arguments.contains("known") {
                let people = VoiceNames.shared.book.people
                func made(_ seed: Int) -> [[Float]] { [(0..<192).map { Float(sin(Double($0 * seed) * 1.7 + Double(seed))) }] }
                let others = [HeardVoice(id: 1, name: String(localized: "Voice \(1)"), prints: made(3), known: false),
                              HeardVoice(id: 2, name: people.last?.name ?? "Sara", prints: people.last?.prints ?? made(5), known: true)]
                let start = Date()
                Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                    MainActor.assumeIsolated {
                        let t = Date().timeIntervalSince(start), known = t > 4
                        let me = HeardVoice(id: 10_000, name: known ? people.first?.name : String(localized: "You"), prints: people.first?.prints ?? made(7), known: known,
                                            part: known ? 1 : min(1, t / 6))
                        self.window.voices(others + [me], latest: [.me: me])
                    }
                }
            }
            // `voice`: somebody is heard, in words and pauses.
            if CommandLine.arguments.contains("voice") {
                let start = Date()
                Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
                    MainActor.assumeIsolated {
                        let t = Date().timeIntervalSince(start)
                        self.window.hear(mine: Float(max(0, sin(t * 2.1)) * (0.55 + 0.4 * abs(sin(t * 9)))))
                    }
                }
            }
            var next = turns
            Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard note.recording else { return }
                    note.transcript.final(next % 2 == 0 ? .them : .me, segment: next, start: young ? note.duration() - 1.5 : Double(next) * 55 + 10,
                                          text: "Sentence number \(next), said while the window is open.")
                    next += 1
                }
            }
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
        case .ready: overlay.setHint(String(localized: "Dictate"), key: Shortcuts.shared.text(.dictate))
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

    /// ⌥V and the menu: the last dictation again, in the field in focus; the pasteboard keeps what it held.
    func pasteLastDictation() {
        guard let text = history.entries.first?.text else { return log.info("Paste last: the history is empty") }
        pasteOnceReleased(text, tries: 100)
    }

    /// The modifiers that would turn a posted ⌘V into something else.
    private var modifiersHeld: Bool { !NSEvent.modifierFlags.isDisjoint(with: [.option, .control, .shift]) }

    /// The same for a dictation: its key may have ⌥ in it, or be ⌥, and already be held for the next one.
    private func modifiersReleased() async {
        var tries = 100
        while modifiersHeld, tries > 0 || hotkey?.isDown == true {
            tries -= 1
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// ⌘V posted while ⌥ is still held can reach the app as ⌥⌘V: it waits for the release, two seconds at most.
    private func pasteOnceReleased(_ text: String, tries: Int) {
        if modifiersHeld, tries > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.pasteOnceReleased(text, tries: tries - 1) }
            return
        }
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        log.info("Paste last: into \(app, privacy: .public), Accessibility \(Permissions.accessibility), modifiers released \(tries > 0)")
        Inserter.insert(text)
    }

    // MARK: The gesture

    private func handle(_ event: HoldGesture.Event) {
        // The welcome and Settings draw a voice while fn is held: that is not a dictation.
        if KeyHold.shared.takes(event) { return }
        // While a note is taken the key does not dictate (the note would hear it, and Escape in a call must not end the note).
        if notetaker.isRunning {
            if case .press = event { overlay.banner(String(localized: "The Notetaker is listening · \(Shortcuts.shared.text(.note)) ends it"), for: 2) }
            return
        }
        for action in gesture.handle(event) { perform(action) }
        // A double tap turns a held dictation hands-free: ✕ and ✓ come in.
        if gesture.phase == .handsFree, let open = session, !open.handsFree {
            session?.handsFree = true
            if !open.quiet { overlay.show(.listening(handsFree: true, note: false, since: open.at)) }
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
    private func modelIsReady() -> Bool {
        switch model {
        case .loading(let what):
            overlay.banner(what)
            return false
        case .failed(let why):
            overlay.banner(String(localized: "The speech model failed"), detail: why, for: 8)
            return false
        case .ready:
            return true
        }
    }

    private func canListen() -> Bool {
        guard modelIsReady() else { return false }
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
        let quiet = welcome.isTrying
        session?.quiet = quiet
        if !quiet { overlay.show(.listening(handsFree: handsFree, note: false, since: now)) }
        Sounds.playStart()
        Smart.prepare()
        if CaretLine.enabled, !quiet {
            liveText.start()
            caretLine.begin()
        }
        recorder.start(device: microphone?.id) { [weak self] error in
            guard let self, self.session?.at == now else { return }
            self.session = nil
            self.gesture.reset()
            self.overlay.hide()
            self.liveText.stop()
            self.caretLine.dismiss()
            self.overlay.banner(String(localized: "The microphone didn't start"), detail: error.localizedDescription, for: 8)
        }
        self.microphone = microphone?.name
        if let microphone, !quiet {
            overlay.banner(String(localized: "Using \(microphone.name)"), for: 2)
        } else {
            overlay.dismissBanner()
        }
    }

    /// Esc, ✕, a lone tap, fn with another key. A recording worth keeping can be brought back with Undo while its banner is up.
    private func drop() {
        if session != nil { Sounds.playCancel() }
        overlay.hide()
        liveText.stop()
        caretLine.dismiss()
        let session = self.session
        self.session = nil
        recorder.stop { [weak self] samples in
            self?.setup.voice.figure.level = 0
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
        // The words at the caret stay as they are while the whole recording is read; the reading as it went stops here.
        liveText.stop()
        let session = self.session
        self.session = nil
        recorder.stop { [weak self] samples in
            guard let self else { return }
            self.setup.voice.figure.level = 0
            guard let session else { self.overlay.hide(); self.caretLine.dismiss(); return }
            self.finished(samples, session)
        }
    }

    private func finished(_ samples: [Float], _ session: Session) {
        guard Insertion.isLongEnough(sampleCount: samples.count, sampleRate: Engine.sampleRate) else {
            caretLine.dismiss()
            overlay.hide()
            overlay.dismissBanner()
            return
        }
        guard !Level.isSilent(samples) else {
            // A recording of nothing but silence: the microphone is off or the wrong one (a closed lid, a muted headset).
            caretLine.dismiss()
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

    /// Once "✓ 23 words" has had its moment, asks the names of the voices the dictation had and Undertone does not know. Not over
    /// a dictation or a note that began meanwhile: the menu has them until the next one.
    private func askNames(after seconds: Double = 1.5) {
        let unknown = VoiceNames.shared.unknown
        guard !unknown.isEmpty else { return }
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard session == nil, writing == 0, !notetaker.isRunning else { return }
            overlay.askNames(unknown.map { .init(id: $0.number, words: $0.words, name: $0.guess ?? "", guess: $0.guess ?? "") }) { names in
                for heard in unknown { if let name = names[heard.number] { VoiceNames.shared.teach(heard, name) } }
            } decline: {
                VoiceNames.shared.decline(unknown)
            }
        }
    }

    /// Reads the recording and types the text.
    private func write(_ samples: [Float], _ session: Session) {
        overlay.dismissBanner()
        if !session.quiet { overlay.show(.writing) }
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
                    caretLine.dismiss()
                    overlay.banner(String(localized: "Nothing heard."), for: 1.5)
                    return
                }
                // The voices are told apart while the words are read. With two or more, each turn is a line with its voice, and
                // Smart Cleanup, made for one person's sentences, leaves it as it is.
                async let spans = Voices.inDictation ? Voices.shared.spans(voiced) : []
                let (transcript, took, timed) = try await engine.transcribe(voiced)
                let voices = await spans
                let split = Turns.split(timed, voices)
                let names = await VoiceNames.shared.recognise(split, spans: voices, samples: voiced)
                let written: String
                if let labelled = Voices.labelled(split.turns, names: names) {
                    written = labelled
                } else {
                    written = await Smart.polish(Cleanup.clean(transcript), enabled: Smart.inDictation)
                }
                guard let text = Insertion.text(from: written) else {
                    caretLine.dismiss()
                    overlay.banner(String(localized: "Nothing heard."), for: 1.5)
                    return
                }
                let words = text.split(whereSeparator: \.isWhitespace).count
                await modifiersReleased()
                caretLine.land(text)
                Inserter.insert(text)
                setup.written = .init(words: words, seconds: took)
                if self.session == nil, !notetaker.isRunning, !session.quiet { overlay.showDone(words: words, seconds: took) }
                if split.voices.count > 1 { askNames() }
                history.add(Dictation(date: session.at, text: text, seconds: seconds, app: session.app))
                do { try history.save(to: Paths.history) } catch {
                    log.error("History not saved: \(error.localizedDescription, privacy: .public)")
                }
            } catch {
                caretLine.dismiss()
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
    static func all(in folder: URL) -> [(url: URL, date: Date)] { NoteFiles.all(in: folder) }

    /// `UNDERTONE_NOTES`: another folder, to try the window without touching the owner's notes.
    static let folder = ProcessInfo.processInfo.environment["UNDERTONE_NOTES"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? Paths.folder.appendingPathComponent("Notes", isDirectory: true)
    /// The notes deleted in the last `keptDays` days, each with its pictures, as they were.
    static let deleted = folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent == "Notes" ? "Deleted Notes" : folder.lastPathComponent + "-deleted", isDirectory: true)
    static let keptDays = 30

    /// The file of the note begun at `date`.
    static func url(for date: Date) -> URL {
        folder.appendingPathComponent("\(NoteFiles.id(for: date)).md")
    }
}
